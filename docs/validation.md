# Validation and data quality

Everything on this page runs automatically. Nobody has to label or type anything.

## How the model's reading is checked

Every Steam review comes with the reviewer's own verdict: a thumbs up (recommended) or thumbs down (not recommended). That gives a free reference for the model's **overall sentiment** of each review, so the pipeline compares the two for every analyzed review in a run. The SQL view `v_sentiment_check` does the counting, and the result is shown under **Model check** for each update in the control panel and in the `results` command.

- **Mapping.** Positive should match recommended, and negative should match not recommended. Mixed, neutral and unclear answers have no thumbs counterpart, so they are counted in the table but left out of the score.
- **Agreement** is the share of scored reviews where the two match.
- **Cohen's kappa** corrects agreement for chance. If most reviews are negative, a model that always answers "negative" would agree often without reading anything; kappa gives that model 0. A kappa of 1 is perfect agreement.

What this does and does not show:

- It checks how the model reads the **tone** of a review. It does not check which update a review is about, or which features it names. Those have no reference on Steam, so they rely on the answer validation below and on the quoted evidence, which links back to Steam for every reason in the reports.
- A thumbs up is about the game as a whole. Someone can recommend the game and still criticize a patch, so some disagreement is the reviewer's choice, not a model error.
- Comments have no thumbs up/down, so they are not part of this check.

## Result for the example run

Run 802, Helldivers 2 update 7.2.2, all 3,643 analyzed reviews (see [example_run.md](example_run.md)):

| Model sentiment | Recommended | Not recommended |
| --- | ---: | ---: |
| Positive | 478 | 29 |
| Negative | 87 | 2,537 |
| Mixed | 94 | 78 |
| Neutral or unclear | 205 | 135 |

The model's sentiment matches the reviewer's own thumbs on **3,015 of 3,131** scored reviews (**96.3%**), with **Cohen's kappa 0.87**. The other 512 reviews (14%) got mixed, neutral or unclear answers and are not scored. Most disagreements are recommended reviews that the model read as negative (87), which fits people who recommend the game while complaining about the update.

## Built-in answer validation

Before an answer is stored, the pipeline rejects it if it breaks the JSON schema, names the wrong item, cites a patch change that doesn't exist, or quotes evidence that isn't in the feedback text. A rejected answer is retried with the reason; if it still fails, the item counts as failed and stays in the coverage denominator, so failures lower coverage instead of disappearing. In run 802, 311 of 4,578 eligible items (6.8%) failed this way, nearly all because the evidence was not an exact quote.

## Data quality checks

```powershell
.venv\Scripts\python -m steam_analyzer quality
```

This prints every check in the `v_quality_checks` SQL view for the configured game. The command exits with an error if any integrity check fails.

**Integrity checks** should always find nothing. Any count above zero means a bug:

- Eligible feedback created outside its update's window.
- Feedback dated after it was collected.
- A model answer that was made from different text than the version the run analyzed.
- An evidence quote that isn't in the feedback text, using the same match the extraction validator uses.
- Eligible items left unanalyzed in a finished run.
- Populations out of order: more analyzed than eligible items, or more qualifying authors than analyzed authors.

**Info checks** report counts to keep an eye on:

- model answers that failed validation, broken down by reason;
- exclusions by reason (summed across runs);
- analyzed items whose author is unknown;
- sources that stopped early or were unavailable;
- updates with uncertain windows or simultaneous releases;
- updates whose patch notes were missing or edited after the window.

Duplicate items, duplicate model answers and duplicate run memberships are prevented by unique constraints in `sql/schema.sql`. Pagination, eligibility, author de-duplication and the grain of each reporting view are covered by the test suite.
