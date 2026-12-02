#!/usr/bin/env python3
"""Read Cotabby's completion log: print recent completions for analysis, and turn recorded or saved
completions into benchmark corpora and an AI-judge sheet.

The app records each completion (exact prompt, inputs, token probabilities, what was shown, what
the user typed next) under ~/Library/Application Support/Cotabby Dev/CompletionLog: `recent/`
holds the last 100, `saved/` the ones marked in the Recent Completions window or with ctrl-opt-B.

  last [N]        Markdown of the N most recent completions (default 3), for pasting to an AI.
  show ID         Markdown of one completion (an id prefix is enough).
  corpus          phrase_eval corpora (one per language) whose reference is what the user typed
                  next, from saved completions (or every completion with --all):
                      python3 scripts/completion_log.py corpus --out build/completions
                      python3 scripts/phrase_eval.py run --corpus build/completions/completions-en.json --model ...
  judge           A JSONL sheet and rubric for an AI judge: context, screen text, the suggestion
                  shown, suggestions from phrase_eval reports at the same points, and what the user
                  typed next.

Everything stays local; the files contain the user's own writing and screen text.
"""
import argparse
import collections
import json
import pathlib
import re

DEFAULT_LOG = pathlib.Path.home() / "Library/Application Support/Cotabby Dev/CompletionLog"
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
correct suggestion beats a longer one that goes wrong. An empty suggestion scores 1 when nothing
useful could be predicted, else 0. Return JSON lines:
{"id": ..., "scores": {"<suggestion label>": {"score": 0|1|2, "reason": "..."}}}
"""


def load(log_dir, saved_only=False):
    folders = ["saved"] if saved_only else ["recent", "saved"]
    records = []
    for folder in folders:
        for path in sorted((pathlib.Path(log_dir) / folder).glob("*.json")):
            records.append(json.loads(path.read_text()))
    return sorted(records, key=lambda r: r["lastSeenAt"], reverse=True)


def markdown(record):
    trace = record["output"].get("trace") or {}
    tokens = " · ".join(f"`{t['text']}` {t['probability']:.0%}" for t in trace.get("tokens", []))
    rejected = trace.get("rejected")
    lines = [
        f"## Completion {record['id'][:8]}: {record['applicationName']}" + (f" · {record['windowTitle']}" if record.get("windowTitle") else ""),
        "",
        f"- Time: {record['createdAt']} (seen {record['seenCount']}x); model {record['settings'].get('model')}; "
        f"{record['output']['latencyMilliseconds']} ms; prompt {trace.get('promptTokens', 0)} tokens, {trace.get('reusedPromptTokens', 0)} reused",
        f"- Shown: {json.dumps(record['output'].get('shown'), ensure_ascii=False)}"
        + (f" (hidden: {record['output'].get('hiddenReason')})" if record["output"].get("shown") is None else ""),
        f"- Stop: {trace.get('stopReason', 'n/a')}, certainty floor {trace.get('certaintyFloor', 0):.0%}, "
        f"first word kept {trace.get('keepsFirstWord', False)}",
        f"- Tokens: {tokens}" + (f" · stopped before `{rejected['text']}` {rejected['probability']:.0%}" if rejected else ""),
        f"- Accepted: {json.dumps(record['outcome'].get('acceptedText', ''), ensure_ascii=False)}; "
        f"typed next: {json.dumps(record['outcome'].get('typedNext'), ensure_ascii=False)}",
    ]
    if record.get("comment"):
        lines.append(f"- Comment: {record['comment']}")
    lines += ["", "### Prompt", "", "````", record["prompt"], "````"]
    return "\n".join(lines)


def language(record):
    typed = record["outcome"].get("typedNext") or ""
    return "zh" if HAN.search(typed) or HAN.search(record["inputs"]["typedText"][-40:]) else "en"


def reference(record, lang):
    """The user's next words: up to the first sentence end, at most 12 words (40 Han characters)."""
    typed = record["outcome"]["typedNext"]
    end = re.search(r"[.!?。！？\n]", typed)
    text = typed[: end.end()] if end else typed
    if lang == "zh":
        return text[:40]
    words = list(re.finditer(r"\S+", text))
    return text[: words[11].end()] if len(words) > 12 else text


def corpus(args):
    records = [r for r in load(args.log, saved_only=not args.all) if r["outcome"].get("typedNext")]
    out = pathlib.Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    phrases = collections.defaultdict(list)
    for index, record in enumerate(records):
        lang = language(record)
        before = record["inputs"]["typedText"]
        # The phrase benchmark never scores a phrase's first word, so the word the user was in
        # (or had just finished) leads the phrase and every word they typed next is scored.
        split = before.rstrip().rfind(" ") + 1 if lang == "en" else max(0, len(before.rstrip()) - 2)
        text = (before[split:] + reference(record, lang)).strip()
        prefix = before[:split]
        if len(WORD.findall(text)) < (1 if lang == "zh" else 3):
            continue
        title = record.get("windowTitle") or record["applicationName"]
        screen = (record["inputs"].get("screenText") or "").strip()
        screen = f"{screen}\n[{title} · completion {record['id'][:8]}]" if screen else f"{record['applicationName']} · {title} · completion {record['id'][:8]}"
        if text.lower() in (screen + " " + prefix).lower():
            continue
        phrases[lang].append(dict(
            id=f"completion-{record['id'][:8]}", category=CATEGORIES[index % len(CATEGORIES)], text=text,
            scenario=dict(kind="completion-log", applicationName=record["applicationName"],
                          bundleIdentifier=record["bundleIdentifier"], windowTitle=title, fieldPlaceholder="",
                          documentPrefix=prefix, screenText=screen[:4000].ljust(40, "."))))
    for lang, items in phrases.items():
        path = out / f"completions-{lang}.json"
        path.write_text(json.dumps(dict(version=2, language=lang, phrases=items,
            provenance="The user's own writing from Cotabby's local completion log."), ensure_ascii=False, indent=1))
        print(f"{path}: {len(items)} phrases")


def judge(args):
    records = [r for r in load(args.log, saved_only=not args.all) if r["outcome"].get("typedNext")]
    extra = collections.defaultdict(dict)
    for report_path in args.report or []:
        label, _, path = report_path.partition("=")
        report = json.loads(pathlib.Path(path).read_text())
        for phrase in report["phrases"]:
            if phrase["observations"]:
                extra[phrase["phrase"]["id"]][label] = phrase["observations"][0].get("shown") or ""
    out = pathlib.Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    with (out / "judge.jsonl").open("w") as sheet:
        for record in records:
            row_id = f"completion-{record['id'][:8]}"
            suggestions = {"live": record["output"].get("shown") or ""}
            suggestions.update(extra.get(row_id, {}))
            sheet.write(json.dumps(dict(
                id=row_id, app=record["applicationName"], comment=record.get("comment", ""),
                context=record["inputs"]["typedText"][-600:], screen=(record["inputs"].get("screenText") or "")[:800],
                typed_next=reference(record, language(record)), suggestions=suggestions,
                model=record["settings"].get("model")), ensure_ascii=False) + "\n")
    (out / "judge-rubric.md").write_text(RUBRIC)
    print(f"{out / 'judge.jsonl'}: {len(records)} rows; rubric in {out / 'judge-rubric.md'}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--log", default=str(DEFAULT_LOG))
    commands = parser.add_subparsers(dest="command", required=True)
    last = commands.add_parser("last")
    last.add_argument("count", nargs="?", type=int, default=3)
    show = commands.add_parser("show")
    show.add_argument("id")
    for name in ("corpus", "judge"):
        command = commands.add_parser(name)
        command.add_argument("--out", default="build/completions")
        command.add_argument("--all", action="store_true", help="Use every recorded completion, not only saved ones")
        if name == "judge":
            command.add_argument("--report", action="append", help="label=path/to/report.json from phrase_eval on the corpus")
    args = parser.parse_args()
    if args.command == "last":
        print("\n\n".join(markdown(r) for r in load(args.log)[: args.count]))
    elif args.command == "show":
        matches = [r for r in load(args.log) if r["id"].startswith(args.id)]
        print(markdown(matches[0]) if matches else f"No completion with id {args.id}")
    else:
        {"corpus": corpus, "judge": judge}[args.command](args)


if __name__ == "__main__":
    main()
