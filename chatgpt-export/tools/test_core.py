import contextlib
import datetime
import io
import pathlib
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent / 'Resources'))
import chatgpt_export_core as core


class ChatGPTExportCoreTests(unittest.TestCase):
    def test_rounds_label(self):
        self.assertEqual(core.rounds_label(1), '1 turn')
        self.assertEqual(core.rounds_label(10), '10 turns')
        self.assertEqual(core.rounds_label(23), '23 turns')
        with self.assertRaises(ValueError):
            core.rounds_label(0)

    def test_identity_and_diagnostic(self):
        res = {
            'context': {'url': 'https://chatgpt.com/c/1', 'title': 'Test Chat', 'threadCount': 2},
            'summary': {'userBubbles': 2, 'outerGroups': 2, 'totalToolbars': 2,
                        'reversed': False, 'nearEnd': True, 'lastVisible': True,
                        'incomplete': False, 'scrollTop': 100, 'maxScroll': 100},
            'turns': [{'index': 1, 'userChars': 5, 'assistantChars': 10,
                       'assistantCandidateRoots': 1, 'check': {'user': True, 'reply': True}}],
            'status': 'export-ready',
        }
        self.assertEqual(core.identity(res), ('https://chatgpt.com/c/1', 'Test Chat', 2))
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            core.diagnostic(res)
        self.assertIn('all passed', buf.getvalue())

    def test_save_markdown_and_conflict_suffix(self):
        res = {
            'status': 'export-ready',
            'entries': [
                {'user': 'First question', 'assistant': 'First reply', 'stopped': False},
                {'user': 'Second question', 'assistant': '', 'stopped': True},
            ],
        }
        now = datetime.datetime(2026, 12, 4, 9, 5)
        with tempfile.TemporaryDirectory() as tmp:
            p1 = core.save_markdown(res, None, out_dir=tmp, now=now)
            p2 = core.save_markdown(res, 1, out_dir=tmp, now=now)
            p3 = core.save_markdown(res, None, out_dir=tmp, now=now)
            self.assertEqual(p1.name, '12.4_9.05_All2_ChatGPT.md')
            self.assertEqual(p2.name, '12.4_9.05_Last1_ChatGPT.md')
            self.assertEqual(p3.name, '12.4_9.05_All2_ChatGPT_2.md')
            text = p1.read_text(encoding='utf-8')
            self.assertIn('## User\n\nFirst question', text)
            self.assertIn(core.STOPPED_NOTE, text)

    def test_window_choices_and_select_window(self):
        matches = [
            ({'id': 't1'}, {'context': {'title': 'Window A', 'visible': True, 'focused': False}, 'turns': [1]}),
            ({'id': 't2'}, {'context': {'title': 'Window B', 'visible': True, 'focused': True}, 'turns': [1, 2]}),
        ]
        choices = core.window_choices(matches)
        self.assertEqual([c['id'] for c in choices], ['t1', 't2'])
        self.assertEqual(core.select_window(matches)[0]['id'], 't2')
        self.assertEqual(core.select_window(matches, target_id='t1')[0]['id'], 't1')
        with self.assertRaises(core.CdpError):
            core.select_window(matches, target_id='missing')

    def test_error_data_for_window_choice(self):
        err = core.WindowChoiceRequired([{'id': 't1', 'title': 'A'}])
        data = core.error_data(err)
        self.assertEqual(data['status'], 'error')
        self.assertEqual(data['code'], 'choose_window')
        self.assertEqual(len(data['choices']), 1)


if __name__ == '__main__':
    unittest.main()
