#!/usr/bin/env python3
"""Measures recall on a frozen copy of the memories, so that only a change of the search moves the score.

quality.py init   copies the database and starts questions.json, in $BCELL_HOME/quality
quality.py        asks every question and compares with the accepted result
quality.py accept makes this result the one to compare with

A question: {"ask": "...", "want": "text of the memory it must find", "project": "aurora"}
Without "project" it searches every project. Without "want" it is off topic and must find nothing.
The questions hold private text: they stay out of the repository.
"""
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

HOME = Path(os.environ.get("BCELL_HOME") or Path.home() / ".local/share/bcell")
LAB = HOME / "quality"
BCELL = Path(__file__).resolve().parent.parent / "bcell"
LIMIT = 5


def bcell(*args):
    env = {**os.environ, "BCELL_HOME": str(LAB)}
    return json.loads(subprocess.run([BCELL, *args], stdout=subprocess.PIPE, text=True, check=True, env=env).stdout)


def ask(q):
    scope = ["--project", q["project"]] if q.get("project") else ["--all"]
    # As the first prompt of a session is searched.
    hits = bcell("recall", *scope, "--limit", str(LIMIT), "--min-words", "3", q["ask"]) or []
    if "want" not in q:
        return len(hits)
    return next((place for place, hit in enumerate(hits, 1) if q["want"] in hit["text"]), 0)


def summary(questions, results):
    found = [results[q["ask"]] for q in questions if "want" in q]
    noise = [results[q["ask"]] for q in questions if "want" not in q]
    return {
        "found": f"{sum(place > 0 for place in found)} of {len(found)}",
        "found first": f"{sum(place == 1 for place in found)} of {len(found)}",
        "off topic, memories shown": f"{sum(noise)} in {len(noise)} questions",
    }


def main():
    if sys.argv[1:] == ["init"]:
        LAB.mkdir(exist_ok=True)
        shutil.copy(HOME / "bcell.db", LAB / "bcell.db")
        if not (LAB / "models").exists():
            (LAB / "models").symlink_to(HOME / "models")
        if not (LAB / "questions.json").exists():
            (LAB / "questions.json").write_text("[]\n")
        return print(f"write the questions in {LAB / 'questions.json'}")

    questions = json.loads((LAB / "questions.json").read_text())
    texts = [m["text"] for kind in ("fact", "turn") for m in bcell("list", "--kind", kind, "--limit", "1000000")]
    if lost := [q["want"] for q in questions if "want" in q and not any(q["want"] in text for text in texts)]:
        sys.exit(f"no memory holds: {lost}")

    results = {q["ask"]: ask(q) for q in questions}
    accepted_path = LAB / "accepted.json"
    accepted = json.loads(accepted_path.read_text()) if accepted_path.exists() else {}
    before = summary([q for q in questions if q["ask"] in accepted], accepted) if accepted else {}
    for name, value in summary(questions, results).items():
        print(f"{name:27}{value}" + (f"   (accepted: {before[name]})" if before else ""))

    worse = 0
    for q in questions:
        now, then = results[q["ask"]], accepted.get(q["ask"])
        if then is None or now == then:
            continue
        # A place: 0 is not found, then lower is better. Off topic: fewer is better.
        bad = now > then if "want" not in q or (now and then) else now == 0
        worse += bad
        print(f"{'worse ' if bad else 'better'} {then} -> {now}  {q['ask']}")
    if sys.argv[1:] == ["accept"]:
        accepted_path.write_text(json.dumps(results, ensure_ascii=False, indent=1) + "\n")
        return print("accepted")
    if not accepted:
        for q in questions:
            if "want" in q and not results[q["ask"]]:
                print("not found ", q["ask"])
    sys.exit(1 if worse else 0)


if __name__ == "__main__":
    main()
