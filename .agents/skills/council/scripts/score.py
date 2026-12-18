"""Print seven-dimension Council results using exact arithmetic."""
import argparse
import json
from decimal import Decimal
from fractions import Fraction
from pathlib import Path

JUDGES = ["Astra", "Gemini", "Kimi"]
DIMENSIONS = ("Typography", "Hierarchy", "Spacing & density", "Color & contrast",
              "Iconography", "Consistency & polish", "Clarity")


def mean(values):
    return sum(values, Fraction()) / len(values)


def score_ballot(ballot):
    if not isinstance(ballot, list) or not ballot:
        raise ValueError("expected seven scores or a nonempty matrix")
    per_frame = isinstance(ballot[0], list)
    rows = ballot if per_frame else [ballot]
    scores = []
    for row in rows:
        if not isinstance(row, list) or len(row) != len(DIMENSIONS):
            raise ValueError("each ballot row must contain seven scores")
        if any(type(v) not in (int, Decimal) or not 0 <= v <= 10 for v in row):
            raise ValueError("scores must be numbers from 0 to 10")
        values = [Fraction(v) for v in row]
        if any((10 * v).denominator != 1 for v in values):
            raise ValueError("scores must be in tenths")
        scores.append(values)
    dimensions = [mean(column) for column in zip(*scores)]
    return (per_frame, len(rows)), dimensions + [mean(dimensions)]


def summarize(rounds, threshold, judges):
    if not isinstance(rounds, list) or not rounds:
        raise ValueError("expected a nonempty rounds list")
    if (not isinstance(judges, list) or not judges
            or any(not isinstance(j, str) or not j.strip() for j in judges)
            or len(set(judges)) != len(judges)):
        raise ValueError("expected a list of distinct judge names")

    ranked = []
    first_pass = None
    print("| Round | Judge | " + " | ".join(DIMENSIONS) + " | Overall |")
    print("|---:|---|" + "---:|" * (len(DIMENSIONS) + 1))
    for number, votes in enumerate(rounds, 1):
        if not isinstance(votes, dict) or votes.keys() != set(judges):
            raise ValueError(f"round {number} must include exactly {judges}, with null for pending")
        results = []
        shape = None
        for judge in judges:
            if votes[judge] is None:
                print(f"| {number} | {judge} |" + " — |" * len(DIMENSIONS) + " pending |")
                continue
            current, scores = score_ballot(votes[judge])
            if shape is not None and current != shape:
                raise ValueError(f"round {number} has inconsistent ballot formats or frame counts")
            shape = current
            results.append(scores[-1])
            print(f"| {number} | {judge} | " + " | ".join(f"{float(v):.4f}" for v in scores) + " |")
        if len(results) != len(judges):
            continue
        minimum = min(results)
        ranked.append((minimum, mean(results), number))
        if threshold is not None and minimum >= threshold and first_pass is None:
            first_pass = number
    return first_pass, max(ranked)[2] if ranked else None


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scores", type=Path)
    parser.add_argument("threshold", type=Fraction, nargs="?")
    args = parser.parse_args()
    if args.threshold is not None and not 0 <= args.threshold <= 10:
        parser.error("threshold must be between 0 and 10")
    try:
        data = json.loads(args.scores.read_text(encoding="utf-8"), parse_float=Decimal)
        if not isinstance(data, dict):
            raise ValueError("expected an object with a rounds list")
        passed, best = summarize(data.get("rounds"), args.threshold, data.get("judges", JUDGES))
    except (OSError, ValueError) as error:
        parser.error(str(error))
    if args.threshold is not None:
        print(f"First passing round: {passed}.")
    print(f"Best fully scored candidate: {best}.")
