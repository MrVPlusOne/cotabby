"""The completion-log reader must print records for analysis, build corpora phrase_eval accepts that
score exactly the words the user typed next, and write a judge sheet with the live suggestion."""
import json
import pathlib
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]


def record(record_id, typed, typed_next, shown=" office", saved=True):
    return dict(
        id=record_id, dedupeKey=record_id, createdAt="2026-12-02T01:00:00Z", lastSeenAt="2026-12-02T01:00:00Z",
        seenCount=1, applicationName="Mail", bundleIdentifier="com.apple.mail", windowTitle="Re: offsite",
        prompt="Format: email\n\n" + typed,
        inputs=dict(typedText=typed, textAfterCaret="", screenText="Inbox · Re: offsite plans · Ana: shall we meet at the station?"),
        settings=dict(model="m.gguf", temperature=0.1, topK=20, topP=0.7, minP=0.08, repetitionPenalty=1, maxTokens=10),
        output=dict(raw=shown, shown=shown, latencyMilliseconds=80,
                    trace=dict(tokens=[dict(text=shown, probability=0.4)], stopReason="low_certainty", promptTokens=40,
                               reusedPromptTokens=30, certaintyFloor=0.2, keepsFirstWord=True)),
        outcome=dict(acceptedText="", typedNext=typed_next), saved=saved, comment="wrong place", replays=[])


class CompletionLogTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        log = pathlib.Path(self.temp.name) / "log"
        (log / "saved").mkdir(parents=True)
        (log / "recent").mkdir()
        (log / "kept").mkdir()
        (log / "saved" / "a.json").write_text(json.dumps(record("aaaa1111", "See you at the", " station tomorrow morning. Then")))
        # Kept automatically (not saved): corpora use it like a saved record.
        (log / "kept" / "b.json").write_text(json.dumps(record("bbbb2222", "我们明天", "上午十点在会议室见面吧。", shown="下午", saved=False)))
        (log / "recent" / "c.json").write_text(json.dumps(record("cccc3333", "Thanks for", None, saved=False)))
        self.log = str(log)

    def tearDown(self):
        self.temp.cleanup()

    def run_script(self, *args):
        return subprocess.run([sys.executable, str(ROOT / "scripts/completion_log.py"), "--log", self.log, *args],
                              check=True, capture_output=True, text=True).stdout

    def test_last_prints_markdown_with_prompt_and_tokens(self):
        out = self.run_script("last", "1")
        self.assertIn("## Completion", out)
        self.assertIn("````", out)
        self.assertIn("40%", out)

    def test_stats_reports_latency_and_rebuilds(self):
        out = self.run_script("stats")
        self.assertIn("Latency ms: median", out)
        self.assertIn("Prompt rebuilt from scratch", out)

    def test_corpus_scores_the_typed_continuation_and_passes_phrase_eval_validation(self):
        self.run_script("corpus", "--out", self.temp.name)
        english = json.loads((pathlib.Path(self.temp.name) / "completions-en.json").read_text())
        self.assertEqual(english["phrases"][0]["text"], "the station tomorrow morning.")
        self.assertEqual(english["phrases"][0]["scenario"]["documentPrefix"], "See you at ")
        self.assertTrue((pathlib.Path(self.temp.name) / "completions-zh.json").exists())
        plan = subprocess.run([sys.executable, str(ROOT / "scripts/phrase_eval.py"), "plan", "--corpus",
                               str(pathlib.Path(self.temp.name) / "completions-en.json")], capture_output=True, text=True)
        self.assertEqual(plan.returncode, 0, plan.stderr)

    def test_judge_sheet_carries_the_live_suggestion_and_comment(self):
        self.run_script("judge", "--out", self.temp.name)
        rows = {json.loads(l)["id"]: json.loads(l) for l in (pathlib.Path(self.temp.name) / "judge.jsonl").read_text().splitlines()}
        self.assertEqual(len(rows), 2)
        self.assertEqual(rows["completion-aaaa1111"]["suggestions"]["live"], " office")
        self.assertEqual(rows["completion-aaaa1111"]["comment"], "wrong place")


if __name__ == "__main__":
    unittest.main()
