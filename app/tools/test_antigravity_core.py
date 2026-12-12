import contextlib
import io
import json
import os
import pathlib
import sqlite3
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent / 'Resources'))
import antigravity_export_core as core

A = '11111111-2222-3333-4444-555555555555'
B = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
C = '99999999-8888-7777-6666-555555555555'


# Minimal protobuf writer for fixtures
def varint(n):
    out = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        out.append(b | (0x80 if n else 0))
        if not n:
            return bytes(out)


def fld(num, value):
    if isinstance(value, int):
        return varint(num << 3) + varint(value)
    if isinstance(value, str):
        value = value.encode('utf-8')
    return varint((num << 3) | 2) + varint(len(value)) + value


def user_step(text, secs=1765500000):
    stamp = fld(1, secs)
    return fld(1, core.USER_STEP) + fld(5, fld(1, stamp)) + fld(19, fld(2, text))


def reply_step(text):
    return fld(1, core.REPLY_STEP) + fld(20, fld(1, text))


def tool_step():
    return fld(1, 7) + fld(9, 'tool output')


def write_jsonl(path, rows):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(''.join(json.dumps(r, ensure_ascii=False) + '\n' for r in rows), encoding='utf-8')


def write_db(path, steps):
    path.parent.mkdir(parents=True, exist_ok=True)
    con = sqlite3.connect(str(path))
    con.execute('CREATE TABLE steps (idx INTEGER PRIMARY KEY, step_type INTEGER, step_payload BLOB)')
    for i, s in enumerate(steps):
        kind = next(v for n, w, v in core.fields(s) if n == 1 and w == 0)
        con.execute('INSERT INTO steps VALUES (?, ?, ?)', (i, kind, s))
    con.commit()
    con.close()


class AntigravityCoreTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = pathlib.Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def run_core(self, *args):
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            code = core.main(list(args) + ['--json'], home=str(self.home))
        return code, json.loads(buf.getvalue().strip().splitlines()[-1])

    def transcript(self, root, sid, name='transcript_full.jsonl'):
        return self.home / '.gemini' / root / 'brain' / sid / '.system_generated' / 'logs' / name

    def test_jsonl_turns_skip_system_tools_and_unwrap_request(self):
        write_jsonl(self.transcript('antigravity-cli', A), [
            {'step_index': 0, 'source': 'SYSTEM', 'type': 'SYSTEM_MESSAGE', 'content': 'ready'},
            {'step_index': 1, 'source': 'USER_EXPLICIT', 'type': 'USER_INPUT',
             'content': '<USER_REQUEST>fix the build</USER_REQUEST>\n<ADDITIONAL_METADATA>x</ADDITIONAL_METADATA>'},
            {'step_index': 2, 'source': 'MODEL', 'type': 'PLANNER_RESPONSE', 'content': 'Looking.',
             'thinking': 'secret thoughts', 'tool_calls': [{'name': 'read_file'}]},
            {'step_index': 3, 'source': 'TOOL', 'type': 'GENERIC', 'content': 'file body'},
            {'step_index': 4, 'source': 'MODEL', 'type': 'PLANNER_RESPONSE', 'tool_calls': [{'name': 'x'}]},
            {'step_index': 5, 'source': 'MODEL', 'type': 'PLANNER_RESPONSE', 'content': {'text': 'Fixed.'}},
            'not a dict',
        ])
        turns = core.turns_from_jsonl(str(self.transcript('antigravity-cli', A)))
        self.assertEqual(turns, [{'user': 'fix the build', 'replies': ['Looking.', 'Fixed.'], 'time': None}])

    def test_db_steps_in_order(self):
        db = self.home / '.gemini' / 'antigravity' / 'conversations' / (A + '.db')
        write_db(db, [user_step('first'), tool_step(), reply_step('one'), user_step('second'), reply_step('two')])
        turns = core.turns_from_db(str(db))
        self.assertEqual([(t['user'], t['replies']) for t in turns], [('first', ['one']), ('second', ['two'])])
        self.assertTrue(turns[0]['time'])

    def test_encrypted_pb(self):
        plain = fld(1, 'trajectory') + b''.join(fld(2, s) for s in (user_step('hi'), reply_step('hello')))
        nonce = bytes(range(12))
        try:
            from cryptography.hazmat.primitives.ciphers.aead import AESGCM
            blob = nonce + AESGCM(core.PB_KEY).encrypt(nonce, plain, None)
        except ImportError:   # GCM is counter mode, so running the decryptor over plain text encrypts it
            blob = nonce + core.aes_gcm_decrypt(core.PB_KEY, nonce + plain + bytes(16)) + bytes(16)
        pb = self.home / '.gemini' / 'antigravity' / 'conversations' / (A + '.pb')
        pb.parent.mkdir(parents=True)
        pb.write_bytes(blob)
        self.assertEqual([(t['user'], t['replies']) for t in core.turns_from_pb(str(pb))], [('hi', ['hello'])])

    def test_annotation_title_with_octal_utf8(self):
        root = self.home / '.gemini' / 'antigravity'
        (root / 'annotations').mkdir(parents=True)
        (root / 'annotations' / (A + '.pbtxt')).write_text('title: "Plan \\346\\226\\207"\n', encoding='utf-8')
        self.assertEqual(core.annotation_title(str(root), A), 'Plan \u6587')

    def test_prefers_transcript_then_falls_back(self):
        write_jsonl(self.transcript('antigravity', A), [{'type': 'SYSTEM_MESSAGE', 'content': 'x'}])
        db = self.home / '.gemini' / 'antigravity' / 'conversations' / (A + '.db')
        write_db(db, [user_step('from db'), reply_step('ok')])
        conv = core.find_all(str(self.home))[A]
        self.assertEqual([k for k, _ in conv['sources']], ['jsonl', 'db'])
        self.assertEqual(core.read_turns(conv)[0]['user'], 'from db')

    def test_list_and_newest_copy_wins(self):
        write_jsonl(self.transcript('antigravity', A), [
            {'type': 'USER_INPUT', 'source': 'USER_EXPLICIT', 'content': 'old copy'},
            {'type': 'PLANNER_RESPONSE', 'content': 'a'}])
        write_jsonl(self.transcript('antigravity-cli', A), [
            {'type': 'USER_INPUT', 'source': 'USER_EXPLICIT', 'content': 'new copy'},
            {'type': 'PLANNER_RESPONSE', 'content': 'b'}])
        write_jsonl(self.transcript('antigravity-ide', B), [
            {'type': 'USER_INPUT', 'source': 'USER_EXPLICIT', 'content': 'other'}])   # no reply yet
        os.utime(self.transcript('antigravity', A), (1000, 1000))
        os.utime(self.transcript('antigravity-cli', A), (2000, 2000))
        os.utime(self.transcript('antigravity-ide', B), (3000, 3000))
        code, out = self.run_core('list')
        self.assertEqual(code, 0)
        self.assertEqual([(s['id'], s['surface'], s['turns']) for s in out['sessions']], [(A, 'cli', 1)])
        self.assertEqual(out['sessions'][0]['title'], 'new copy')

    def test_list_skips_past_many_empty_sessions(self):
        write_jsonl(self.transcript('antigravity', A), [
            {'type': 'USER_INPUT', 'source': 'USER_EXPLICIT', 'content': 'real talk'},
            {'type': 'PLANNER_RESPONSE', 'content': 'ok'}])
        os.utime(self.transcript('antigravity', A), (1000, 1000))
        for i in range(20):         # newer, but no complete turn
            sid = '%08d-0000-0000-0000-000000000000' % i
            write_jsonl(self.transcript('antigravity', sid), [{'type': 'SYSTEM_MESSAGE', 'content': 'x'}])
            os.utime(self.transcript('antigravity', sid), (2000 + i, 2000 + i))
        code, out = self.run_core('list')
        self.assertEqual(code, 0)
        self.assertEqual([s['id'] for s in out['sessions']], [A])

    def test_export_last_n_and_all(self):
        rows = []
        for i in range(1, 5):
            rows += [{'type': 'USER_INPUT', 'source': 'USER_EXPLICIT', 'content': 'q%d' % i},
                     {'type': 'PLANNER_RESPONSE', 'content': 'a%d' % i}]
        rows.append({'type': 'USER_INPUT', 'source': 'USER_EXPLICIT', 'content': 'still running'})
        write_jsonl(self.transcript('antigravity', C), rows)
        folder = self.home / 'out'
        code, out = self.run_core('2', '--folder', str(folder))
        self.assertEqual(code, 0)
        self.assertEqual(out['rounds'], 2)
        md = pathlib.Path(out['file']).read_text(encoding='utf-8')
        self.assertIn('q3', md)
        self.assertIn('a4', md)
        self.assertNotIn('q2', md)
        self.assertNotIn('still running', md)
        self.assertTrue(out['file'].endswith('_Antigravity.md'))
        code, out2 = self.run_core('all', '--folder', str(folder), '--session', C)
        self.assertEqual(out2['rounds'], 4)
        self.assertNotEqual(out['file'], out2['file'])
        code, out3 = self.run_core('9', '--folder', str(folder))
        self.assertEqual(out3['rounds'], 4)
        self.assertNotEqual(out3['file'], out['file'])

    def test_errors(self):
        code, out = self.run_core('2')
        self.assertEqual((code, out['status']), (1, 'no_session'))
        write_jsonl(self.transcript('antigravity', C), [
            {'type': 'USER_INPUT', 'source': 'USER_EXPLICIT', 'content': 'waiting'}])
        self.assertEqual(self.run_core('2')[1]['status'], 'generating')
        self.assertEqual(self.run_core('0')[1]['status'], 'bad_args')
        self.assertEqual(self.run_core('2', '--session', B)[1]['status'], 'not_found')


if __name__ == '__main__':
    unittest.main()
