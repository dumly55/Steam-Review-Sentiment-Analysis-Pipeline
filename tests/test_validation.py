"""The labeling sample and the agreement measures, on hand-made data."""

from steam_analyzer.validation import about_update_scores, cohen_kappa, stratified_sample


def test_kappa_matches_the_textbook_example():
    # 50 items: both say yes 20, human yes / model no 5, human no / model yes 10, both no 15.
    pairs = [("yes", "yes")] * 20 + [("yes", "no")] * 5 + [("no", "yes")] * 10 + [("no", "no")] * 15
    assert round(cohen_kappa(pairs), 4) == 0.4  # observed 0.7, chance 0.5
    assert cohen_kappa([("neutral", "neutral")] * 3) is None  # one class only: chance agreement is 1
    assert cohen_kappa([]) is None


def test_about_update_precision_and_recall():
    pairs = [("explicit_update", "explicit_update"),     # both about the update
             ("general_game", "plausibly_related"),      # model says about it, human does not
             ("plausibly_related", "general_game"),      # model missed it
             ("unrelated", "unrelated")]
    assert about_update_scores(pairs) == (0.5, 0.5, 0.5)
    assert about_update_scores([("unrelated", "general_game")]) == (None, None, None)


def test_sample_keeps_rare_answers_and_is_repeatable():
    items = ([{"assessment_id": i, "source_type": "review", "overall_sentiment": "positive"} for i in range(50)]
             + [{"assessment_id": 100 + i, "source_type": "review", "overall_sentiment": "mixed"} for i in range(2)]
             + [{"assessment_id": 200, "source_type": "comment", "overall_sentiment": "unclear"}])
    sample = stratified_sample(items, 10, seed=7)
    ids = [s["assessment_id"] for s in sample]
    assert len(set(ids)) == 10 and {100, 101, 200} <= set(ids)  # every rare item is in
    assert ids == [s["assessment_id"] for s in stratified_sample(items, 10, seed=7)]
    assert len(stratified_sample(items, 500, seed=7)) == 53  # never more than exists
