"""Human labels for real feedback, and how well the model's answers agree with them.

label-export writes a blind CSV for one run: the feedback text and empty label columns, never the model's
answer, so the labeler is not anchored by it. label-score reads the filled CSV, joins each row to the stored
answer by assessment_id and reports agreement. It then writes a second CSV listing the model's extracted
observations for the labeled items, to be judged only after the blind labels are done.
"""

import csv
import random
from collections import Counter
from pathlib import Path

from steam_analyzer import steam_sources as steam
from steam_analyzer.extraction import RELEVANCE, SENTIMENTS

LABEL_DIR = Path(__file__).resolve().parent.parent / "data" / "labels"
ABOUT_UPDATE = {"explicit_update", "plausibly_related"}
EXPORT_COLUMNS = ["sample_id", "assessment_id", "source_type", "update", "patch_notes", "feedback_link", "text",
                  "human_sentiment", "human_relevance", "notes"]
REVIEW_COLUMNS = ["sample_id", "text", "feature", "sentiment", "relevance", "change", "evidence", "correct"]


class LabelError(Exception):
    pass


def stratified_sample(items: list[dict], size: int, seed: int) -> list[dict]:
    """Take items in turn from each (source, model sentiment) group, so rare answers such as mixed or unclear
    are represented. The model's answer only spreads the sample; it is never written to the file."""
    rng = random.Random(seed)
    groups: dict[tuple, list[dict]] = {}
    for item in sorted(items, key=lambda i: i["assessment_id"]):
        groups.setdefault((item["source_type"], item["overall_sentiment"]), []).append(item)
    queues = [rng.sample(groups[key], len(groups[key])) for key in sorted(groups)]
    picked: list[dict] = []
    while len(picked) < size and any(queues):
        for queue in queues:
            if queue and len(picked) < size:
                picked.append(queue.pop())
    rng.shuffle(picked)  # the file order must not reveal the groups
    return picked


def cohen_kappa(pairs: list[tuple[str, str]]) -> float | None:
    """Agreement corrected for chance: 1 is perfect, 0 is what random guessing with the same mix would get."""
    n = len(pairs)
    human, model = Counter(h for h, _ in pairs), Counter(m for _, m in pairs)
    expected = sum(human[c] * model[c] for c in human) / n ** 2 if n else 1
    return None if expected == 1 else (sum(h == m for h, m in pairs) / n - expected) / (1 - expected)


def about_update_scores(pairs: list[tuple[str, str]]) -> tuple[float | None, float | None, float | None]:
    """Precision, recall and F1 of the model calling an item about this update (explicit or plausibly related)."""
    tp = sum(h in ABOUT_UPDATE and m in ABOUT_UPDATE for h, m in pairs)
    fp = sum(h not in ABOUT_UPDATE and m in ABOUT_UPDATE for h, m in pairs)
    fn = sum(h in ABOUT_UPDATE and m not in ABOUT_UPDATE for h, m in pairs)
    precision = tp / (tp + fp) if tp + fp else None
    recall = tp / (tp + fn) if tp + fn else None
    f1 = 2 * precision * recall / (precision + recall) if precision and recall else None
    return precision, recall, f1


def export_sample(conn, run_id: int, path: Path, size: int = 100, seed: int = 7) -> int:
    if path.exists():
        raise LabelError(f"{path} already exists and may hold your labels, so it is never overwritten.")
    row = conn.execute("SELECT r.app_id, g.is_synthetic FROM runs r JOIN games g USING (app_id) WHERE r.run_id = %s",
                       (run_id,)).fetchone()
    if row is None:
        raise LabelError(f"Run {run_id} does not exist.")
    app_id, synthetic = row
    if synthetic:
        raise LabelError("This run uses the synthetic demo game; validation needs real feedback.")
    cur = conn.execute(
        """SELECT rf.assessment_id, rf.source_type, u.title, u.primary_event_gid, fi.permalink, fv.text,
                  a.overall_sentiment
           FROM run_feedback rf
           JOIN feedback_items fi ON fi.feedback_id = rf.feedback_id
           JOIN feedback_versions fv ON fv.version_id = rf.version_id
           JOIN ai_assessments a ON a.assessment_id = rf.assessment_id
           JOIN updates u ON u.update_id = rf.update_id
           WHERE rf.run_id = %s AND rf.eligibility = 'eligible' AND rf.analysis_status = 'succeeded'""",
        (run_id,))
    items = [dict(zip([c.name for c in cur.description], r)) for r in cur]
    sample = stratified_sample(items, size, seed)
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="", encoding="utf-8-sig") as f:  # the BOM makes Excel read the file as UTF-8
        writer = csv.writer(f)
        writer.writerow(EXPORT_COLUMNS)
        for i, item in enumerate(sample, 1):
            writer.writerow([i, item["assessment_id"], item["source_type"], item["title"],
                             steam.ANNOUNCEMENT_URL.format(app_id=app_id, event_gid=item["primary_event_gid"]),
                             item["permalink"], item["text"], "", "", ""])
    return len(sample)


def read_labels(path: Path) -> tuple[int, list[dict]]:
    """All rows, and the rows with both labels filled. Half-filled or misspelled labels are an error."""
    with path.open(newline="", encoding="utf-8-sig") as f:
        rows = list(csv.DictReader(f))
    labeled, problems = [], []
    for row in rows:
        sentiment, relevance = (row[c].strip().lower() for c in ("human_sentiment", "human_relevance"))
        if not sentiment and not relevance:
            continue
        if sentiment not in SENTIMENTS:
            problems.append(f"row {row['sample_id']}: human_sentiment {sentiment!r}")
        if relevance not in RELEVANCE:
            problems.append(f"row {row['sample_id']}: human_relevance {relevance!r}")
        labeled.append({**row, "human_sentiment": sentiment, "human_relevance": relevance})
    if problems:
        raise LabelError("Fix these labels, then run label-score again:\n  " + "\n  ".join(problems)
                         + f"\nSentiment is one of: {', '.join(SENTIMENTS)}\nRelevance is one of: {', '.join(RELEVANCE)}")
    return len(rows), labeled


def _section(title: str, pairs: list[tuple[str, str]], sources: list[str], classes: tuple[str, ...]) -> list[str]:
    agree = sum(h == m for h, m in pairs)
    kappa = cohen_kappa(pairs)
    lines = [f"## {title}", "", f"Agreement: {agree} of {len(pairs)} ({agree / len(pairs):.0%}). Cohen's kappa: "
             + (f"{kappa:.2f}." if kappa is not None else "not defined (one class only)."), ""]
    for source in sorted(set(sources)):
        sp = [p for p, s in zip(pairs, sources) if s == source]
        lines.append(f"- {source}: {sum(h == m for h, m in sp)} of {len(sp)}")
    confusion = Counter(pairs)
    lines += ["", "Rows are the human label, columns the model's answer.", "",
              "| human \\ model | " + " | ".join(classes) + " |", "|---" * (len(classes) + 1) + "|"]
    lines += [f"| {h} | " + " | ".join(str(confusion[(h, m)]) for m in classes) + " |" for h in classes]
    return lines + [""]


def score_labels(conn, path: Path) -> str:
    """Compare the labels with the model, write <name>_report.md next to the CSV and return the report."""
    total, labeled = read_labels(path)
    if not labeled:
        raise LabelError("No labeled rows yet. Fill human_sentiment and human_relevance first.")
    model = {aid: rest for aid, *rest in conn.execute(
        """SELECT assessment_id, overall_sentiment, update_relevance, model, prompt_version FROM ai_assessments
           WHERE assessment_id = ANY(%s)""", ([int(r["assessment_id"]) for r in labeled],))}
    missing = [r["sample_id"] for r in labeled if int(r["assessment_id"]) not in model]
    if missing:
        raise LabelError(f"No stored model answer for rows {', '.join(missing)}; was assessment_id edited?")
    answers = [model[int(r["assessment_id"])] for r in labeled]
    sources = [r["source_type"] for r in labeled]
    sentiment = [(r["human_sentiment"], a[0]) for r, a in zip(labeled, answers)]
    relevance = [(r["human_relevance"], a[1]) for r, a in zip(labeled, answers)]
    precision, recall, f1 = about_update_scores(relevance)

    def pct(x):
        return f"{x:.0%}" if x is not None else "n/a"

    lines = ["# Model agreement with human labels", "",
             f"Labeled {len(labeled)} of {total} sampled items from `{path.name}`. Model: "
             + "; ".join(sorted({f"{a[2]}, prompt {a[3]}" for a in answers})) + ".",
             "The sample is spread across sources and the model's sentiment answers, so rare classes are "
             "over-represented: these figures describe this sample, not every item in the run.", ""]
    lines += _section("Overall sentiment", sentiment, sources, SENTIMENTS)
    lines += _section("Update relevance", relevance, sources, RELEVANCE)
    lines += ["## About this update or not", "",
              "Explicit or plausibly related counts as about the update; general and unrelated do not.", "",
              f"When the model says an item is about the update, the human agrees {pct(precision)} of the time "
              f"(precision). Of the items the human marked as about the update, the model found {pct(recall)} "
              f"(recall). F1: {pct(f1)}.", ""]
    lines += (_review_observations(conn, path, labeled) if len(labeled) == total else
              ["## Extracted observations", "", "Written once every row has both labels, so the model's answers "
               "are only shown after the blind labeling is finished.", ""])
    report = "\n".join(lines)
    path.with_name(path.stem + "_report.md").write_text(report, encoding="utf-8")
    return report


def _review_observations(conn, path: Path, labeled: list[dict]) -> list[str]:
    review = path.with_name(path.stem + "_observations.csv")
    lines = ["## Extracted observations", ""]
    if not review.exists():
        rows = conn.execute(
            """SELECT assessment_id, feature_key, sentiment, relevance, COALESCE(change_id, ''), evidence
               FROM feature_observations WHERE assessment_id = ANY(%s) ORDER BY assessment_id, position""",
            ([int(r["assessment_id"]) for r in labeled],)).fetchall()
        by_id = {int(r["assessment_id"]): r for r in labeled}
        with review.open("w", newline="", encoding="utf-8-sig") as f:
            writer = csv.writer(f)
            writer.writerow(REVIEW_COLUMNS)
            for aid, *observation in rows:
                writer.writerow([by_id[aid]["sample_id"], by_id[aid]["text"], *observation, ""])
        return lines + [f"Not reviewed yet. Open `{review.name}`, set `correct` to yes or no for each row, then run "
                        "label-score again.", ""]
    with review.open(newline="", encoding="utf-8-sig") as f:
        judged = [r["correct"].strip().lower() for r in csv.DictReader(f)]
    yes, no = judged.count("yes"), judged.count("no")
    if not yes + no:
        return lines + [f"Not reviewed yet: set `correct` in `{review.name}`.", ""]
    return lines + [f"{yes} of {yes + no} extracted observations judged correct ({yes / (yes + no):.0%}); "
                    f"{len(judged) - yes - no} not judged yet. This is precision only: features the model "
                    "missed are not counted.", ""]
