# Validation and data quality

## Status

**Model accuracy has not been measured yet.** No human labels exist so far, so every AI-derived label in this project is exploratory. This page will show the measured agreement once a labeled sample has been scored. No figures appear here until then.

## How the model is checked

1. **A blind sample.** `label-export` takes about 100 analyzed items from one real run and writes them to a CSV file without the model's answers. That way the person labeling isn't anchored by what the model said.
2. **Human labels.** A person reads each item and fills in two columns, using the same definitions the model was given (below).
3. **Scoring.** `label-score` joins each labeled row to the model's stored answer and reports:
   - **Agreement and Cohen's kappa** for overall sentiment (5 classes) and update relevance (4 classes). Kappa corrects agreement for chance: 1 is perfect, and 0 is what random guessing with the same mix of answers would score.
   - **Confusion matrices** (human label × model answer), so you can see which classes get mixed up.
   - **Precision, recall and F1 for "is this about the update?"** This is the decision that matters most, because only update-related feedback can move an update's label. Explicit or plausibly related counts as yes; general and unrelated count as no.
   - **Per-source agreement**, because Steam reviews and update-page comments behave differently.
4. **Extracted observations.** Once every row is labeled, `label-score` writes a second file listing each feature the model extracted from those items (feature, sentiment, relevance, evidence quote). A person marks each one correct or not. This measures precision only: features the model missed aren't counted.

### How the sample is chosen

Items are grouped by source and by the model's overall sentiment, and taken in turn from each group with a fixed random seed (7). The file order is then shuffled.

This makes sure rare answers such as mixed or unclear appear in the sample. The trade-off is that they're over-represented, so the figures describe the sample, not every item in the run. The model's answer is used only to spread the sample and is never written to the file.

## Label your own sample

Run these from the project folder.

1. Pick a finished run that uses real Steam feedback. The demo game is refused. Run IDs are listed under **Runs** in the control panel.
   ```powershell
   .venv\Scripts\python -m steam_analyzer label-export 12
   ```
   This writes `data\labels\run_12_labels.csv`. The `data\` folder stays on your computer and is never committed. An existing file is never overwritten, so your labels are safe.
2. Open the file in Excel or Google Sheets. For each row:
   - Read `text`. Open `patch_notes` when you need to know what the update changed.
   - Fill in `human_sentiment` and `human_relevance` using the definitions below.
   - `notes` is optional.
   - Don't change `sample_id` or `assessment_id`.
3. Save it as **CSV UTF-8 (Comma delimited)**. A plain "CSV" save in Excel can damage emoji and accented letters.
4. Score it. You can run this partway through to check for typos.
   ```powershell
   .venv\Scripts\python -m steam_analyzer label-score data\labels\run_12_labels.csv
   ```
5. When every row is labeled, the score step creates `run_12_labels_observations.csv`. Set `correct` to `yes` or `no` for each row, save, and run `label-score` again.
6. The full report is saved as `run_12_labels_report.md` next to the CSV.

### Label definitions

These match the instructions the model receives.

**`human_sentiment`**: the overall tone of the whole item.

| Value | Use when |
| --- | --- |
| `positive` | The item is approving overall. |
| `negative` | The item is critical overall. |
| `mixed` | It clearly praises something and clearly criticizes something else. |
| `neutral` | There's no opinion: a question, a statement, or a request for something new ("I'd like cross progression"). |
| `unclear` | You can't tell, for example because of sarcasm or an unclear target. |

**`human_relevance`**: how the item relates to *this* update. Go down the list and stop at the first one that fits.

| Order | Value | Use when |
| --- | --- | --- |
| 1 | `unrelated` | It isn't about the game at all: memes, jokes, bare exclamations, or replies to other commenters. |
| 2 | `explicit_update` | The text itself mentions this update, patch or hotfix, something that changed or broke "now" or "after the update", a fix that didn't work, or something listed in the patch notes. |
| 3 | `plausibly_related` | It describes a problem or feature that a listed change could have affected, but doesn't say so. |
| 4 | `general_game` | Anything else about the game: praise, complaints, bug reports, requests, wishlists, or opinions about the developer. |

Some reminders:

- A comment posted under the update's announcement isn't about the update just because of where it was posted.
- Short praise such as "love it" or "great game" counts as `general_game`.
- A demand to fix something ("please fix the hellpod steering") is negative about that thing.

**`correct`** (observations file): `yes` when all three of these hold, otherwise `no`:

- the quote really is about that feature;
- the sentiment toward that feature is right;
- the relevance is right.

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

## Results

*Pending: no labeled sample has been scored yet.*
