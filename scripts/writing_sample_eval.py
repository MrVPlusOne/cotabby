#!/usr/bin/env python3
"""Turn collected writing samples into benchmark corpora and an AI-judge sheet.

Samples come from "Collect writing samples" in the menu: each holds what the model saw (typed
text, text after the caret, screen excerpt), the suggestion the app showed, and what the user
actually typed next. Two uses:

  corpus  Write phrase_eval corpora (one per language) whose reference is the user's own next
          words, so any model or setting can be replayed on real writing:
              python3 scripts/writing_sample_eval.py corpus --out build/writing
              python3 scripts/phrase_eval.py run --corpus build/writing/writing-en.json --model ...
  judge   Write a JSONL sheet for an AI judge: context, the app's live suggestion, optional
          suggestions from phrase_eval reports at the same points, and the user's real text,
          plus the rubric the judge should apply (judge-rubric.md).

Everything stays local; the files contain the user's own writing.
"""
import argparse
import collections
import json
import pathlib
import re

DEFAULT_SAMPLES = pathlib.Path.home() / "Library/Application Support/Cotabby Dev/WritingSamples/samples.jsonl"
CATEGORIES = ("conversation", "science", "entertainment", "work", "technology", "everyday", "travel")
HAN = re.compile(r"[㐀-鿿]")
WORD = re.compile(r"[^\W_]+(?:['’\-][^\W_]+)*", re.UNICODE)
RUBRIC = """# Judging autocomplete suggestions

Each row is one moment while the user was writing: the text before the caret (`context`), what
was on screen nearby (`screen`), what the user really typed next (`typed_next`), and one or more
suggestions. For each suggestion give a score and a few words of reason:

- 2: the user would accept it as is: it matches what they typed, or says the same thing naturally.
- 1: plausible and harmless, but not what they meant; they would ignore it.
- 0: wrong, odd or distracting (wrong facts, wrong language or tone, repeats, gibberish).

Judge the whole suggestion: a right first word followed by wrong words is at most 1. A shorter
correct suggestion beats a longer one that goes wrong. Return JSON lines:
{"id": ..., "scores": {"<suggestion label>": {"score": 0|1|2, "reason": "..."}}}
"""


def load(path):
    rows = [json.loads(line) for line in pathlib.Path(path).read_text().splitlines() if line.strip()]
    return [r for r in rows if r.get("typedNext")]


def language(sample):
    return "zh" if HAN.search(sample["typedNext"]) or HAN.search(sample["precedingText"][-40:]) else "en"


def reference(sample, lang):
    """The user's next words: up to the first sentence end, at most 12 words (40 Han characters)."""
    typed = sample["typedNext"]
    end = re.search(r"[.!?。！？\n]", typed)
    text = typed[: end.end()] if end else typed
    if lang == "zh":
        return text[:40]
    words = list(re.finditer(r"\S+", text))
    return text[: words[11].end()] if len(words) > 12 else text


def corpus(args):
    samples = load(args.samples)
    out = pathlib.Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    phrases = collections.defaultdict(list)
    for index, sample in enumerate(samples):
        lang = language(sample)
        before = sample["precedingText"]
        # The phrase benchmark never scores a phrase's first word, so the word the user was in
        # (or had just finished) leads the phrase and every word they typed next is scored.
        split = before.rstrip().rfind(" ") + 1 if lang == "en" else max(0, len(before.rstrip()) - 2)
        text = (before[split:] + reference(sample, lang)).strip()
        prefix = before[:split]
        if len(WORD.findall(text)) < (1 if lang == "zh" else 3):
            continue
        screen = (sample.get("screenText") or "").strip()
        title = sample.get("windowTitle") or sample["applicationName"]
        screen = f"{screen}\n[{title} · sample {index}]" if screen else f"{sample['applicationName']} — {title} · writing sample {index}"
        if text.lower() in (screen + " " + prefix).lower():
            continue
        phrases[lang].append(dict(
            id=f"writing-{lang}-{index:04d}", category=CATEGORIES[index % len(CATEGORIES)], text=text,
            scenario=dict(kind="writing-sample", applicationName=sample["applicationName"],
                          bundleIdentifier=sample["bundleIdentifier"], windowTitle=title, fieldPlaceholder="",
                          documentPrefix=prefix, screenText=screen[:4000].ljust(40, "."))))
    for lang, items in phrases.items():
        path = out / f"writing-{lang}.json"
        path.write_text(json.dumps(dict(version=2, language=lang, phrases=items,
            provenance="The user's own writing collected locally by Cotabby's writing sample collector."),
            ensure_ascii=False, indent=1))
        print(f"{path}: {len(items)} phrases")


def judge(args):
    samples = load(args.samples)
    extra = collections.defaultdict(dict)
    for report_path in args.report or []:
        label, _, path = report_path.partition("=")
        report = json.loads(pathlib.Path(path).read_text())
        for phrase in report["phrases"]:
            if phrase["condition"] != "screen" or not phrase["observations"]:
                continue
            first = phrase["observations"][0]
            extra[phrase["phrase"]["id"]][label] = first.get("shown") or ""
    out = pathlib.Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    with (out / "judge.jsonl").open("w") as sheet:
        for index, sample in enumerate(samples):
            lang = language(sample)
            suggestions = {"live": sample.get("shownSuggestion") or ""}
            suggestions.update(extra.get(f"writing-{lang}-{index:04d}", {}))
            sheet.write(json.dumps(dict(
                id=f"writing-{lang}-{index:04d}", app=sample["applicationName"],
                context=sample["precedingText"][-600:], screen=(sample.get("screenText") or "")[:800],
                typed_next=reference(sample, lang), suggestions=suggestions,
                model=sample.get("modelName")), ensure_ascii=False) + "\n")
    (out / "judge-rubric.md").write_text(RUBRIC)
    print(f"{out / 'judge.jsonl'}: {len(samples)} rows; rubric in {out / 'judge-rubric.md'}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("corpus", "judge"):
        command = commands.add_parser(name)
        command.add_argument("--samples", default=str(DEFAULT_SAMPLES))
        command.add_argument("--out", default="build/writing")
        if name == "judge":
            command.add_argument("--report", action="append",
                                 help="label=path/to/report.json from a phrase_eval run on the writing corpus")
    args = parser.parse_args()
    {"corpus": corpus, "judge": judge}[args.command](args)


if __name__ == "__main__":
    main()
