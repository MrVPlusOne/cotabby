"""The writing-sample converter must produce corpora phrase_eval accepts, scoring exactly the words
the user typed next, and a judge sheet carrying the app's live suggestion."""
import json
import pathlib
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]


def sample(preceding, typed, shown=" office", screen="Inbox · Re: offsite plans · Ana: shall we meet at the station?"):
    return dict(capturedAt="2026-12-02T01:00:00Z", fieldKey="f#1", applicationName="Mail", bundleIdentifier="com.apple.mail",
                windowTitle="Re: offsite", precedingText=preceding, trailingText="", screenText=screen,
                shownSuggestion=shown, modelName="m.gguf", typedNext=typed)


class WritingSampleEvalTests(unittest.TestCase):
    def run_script(self, *args):
        subprocess.run([sys.executable, str(ROOT / "scripts/writing_sample_eval.py"), *args], check=True,
                       capture_output=True, text=True)

    def test_corpus_scores_the_typed_continuation_and_passes_phrase_eval_validation(self):
        with tempfile.TemporaryDirectory() as temp:
            samples = pathlib.Path(temp) / "samples.jsonl"
            samples.write_text("\n".join(json.dumps(s, ensure_ascii=False) for s in [
                sample("See you at the", " station tomorrow morning. Then lunch"),
                sample("我们明天", "上午十点在会议室见面吧。", shown="下午"),
                sample("Unfinished", None),
            ]))
            self.run_script("corpus", "--samples", str(samples), "--out", temp)
            english = json.loads((pathlib.Path(temp) / "writing-en.json").read_text())
            self.assertEqual(english["phrases"][0]["text"], "the station tomorrow morning.")
            self.assertEqual(english["phrases"][0]["scenario"]["documentPrefix"], "See you at ")
            self.assertTrue((pathlib.Path(temp) / "writing-zh.json").exists())
            plan = subprocess.run([sys.executable, str(ROOT / "scripts/phrase_eval.py"), "plan", "--corpus",
                                   str(pathlib.Path(temp) / "writing-en.json")], capture_output=True, text=True)
            self.assertEqual(plan.returncode, 0, plan.stderr)

    def test_judge_sheet_carries_the_live_suggestion_and_the_rubric(self):
        with tempfile.TemporaryDirectory() as temp:
            samples = pathlib.Path(temp) / "samples.jsonl"
            samples.write_text(json.dumps(sample("See you at the", " station tomorrow.")))
            self.run_script("judge", "--samples", str(samples), "--out", temp)
            row = json.loads((pathlib.Path(temp) / "judge.jsonl").read_text().splitlines()[0])
            self.assertEqual(row["suggestions"], {"live": " office"})
            self.assertEqual(row["typed_next"], " station tomorrow.")
            self.assertTrue((pathlib.Path(temp) / "judge-rubric.md").exists())


if __name__ == "__main__":
    unittest.main()
