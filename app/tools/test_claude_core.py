import pathlib
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent / 'Resources'))
import claude_export_core as core


class ClaudeExportCoreTests(unittest.TestCase):
    def test_rounds_name(self):
        self.assertEqual(core.rounds_name(1), '1 turn')
        self.assertEqual(core.rounds_name(12), '12 turns')

    def test_load_skips_malformed_lines(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = pathlib.Path(tmp) / 'sess.jsonl'
            p.write_text('{"type":"summary","summary":"Test Session"}\nnot-json\n{"type":"user"}\n', encoding='utf-8')
            rows = core.load(str(p))
            self.assertEqual(len(rows), 2)
            self.assertEqual(core.session_title(rows), 'Test Session')

    def test_session_title_prefers_custom_title(self):
        rows = [
            {'type': 'summary', 'summary': 'Auto Summary'},
            {'type': 'custom-title', 'customTitle': 'Custom Title'},
        ]
        self.assertEqual(core.session_title(rows), 'Custom Title')

    def test_active_chain_and_turns_of_branch_filtering(self):
        rows = [
            {'uuid': 'u1', 'type': 'user', 'message': {'content': 'Hello<system-reminder>hid</system-reminder>'}},
            {'uuid': 'a_old', 'parentUuid': 'u1', 'type': 'assistant', 'message': {'content': 'Old branch reply'}},
            {'uuid': 'u2', 'parentUuid': 'u1', 'type': 'user', 'message': {'content': [{'type': 'text', 'text': 'Check image'}, {'type': 'image'}]}},
            {'uuid': 'a2', 'parentUuid': 'u2', 'type': 'assistant', 'message': {'content': [{'type': 'text', 'text': 'Main branch reply'}]}},
            {'uuid': 'u_cmd', 'parentUuid': 'a2', 'type': 'user', 'message': {'content': '<command-name>/compact</command-name>'}},
        ]
        chain = core.active_chain(rows)
        self.assertEqual([d['uuid'] for d in chain], ['u1', 'u2', 'a2', 'u_cmd'])
        turns = core.turns_of(rows)
        self.assertEqual(len(turns), 2)
        self.assertEqual(turns[0]['user'], 'Hello')
        self.assertEqual(turns[0]['replies'], [])
        self.assertEqual(turns[1]['user'], 'Check image\n\n[Image]')
        self.assertEqual(turns[1]['replies'], ['Main branch reply'])

    def test_user_text_skips_tool_result_and_meta(self):
        self.assertIsNone(core.user_text({'isMeta': True, 'message': {'content': 'meta'}}))
        self.assertIsNone(core.user_text({'message': {'content': [{'type': 'tool_result', 'content': 'ok'}]}}))
        self.assertEqual(core.assistant_text({'isSidechain': True, 'message': {'content': 'side'}}), '')

    def test_to_markdown(self):
        md = core.to_markdown([{'user': 'Question', 'replies': ['Answer 1', 'Answer 2']}], 'Session Title')
        self.assertIn('# Session Title', md)
        self.assertIn('## Turn 1', md)
        self.assertIn('Answer 1\n\nAnswer 2', md)


if __name__ == '__main__':
    unittest.main()
