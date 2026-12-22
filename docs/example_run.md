# Example run: Helldivers 2 update 7.2.2

These are measured results from one complete, uncapped run on live Steam data. The labels and reasons come from a local AI model. Its reading of each review's tone matched the reviewer's own thumbs up/down 96.3% of the time (see [Model check](#model-check)), but which update a piece of feedback is about has no such reference, so read the reasons as an automated summary.

## The run

| | |
| --- | --- |
| Game | Helldivers 2 (Steam app 553850) |
| Update | Devoid of Liberty: 7.2.2 |
| Feedback window | 2026-10-29 10:00 UTC to 2026-11-11 10:20 UTC. The window is closed: it ends when 7.2.3 was announced. |
| Run | 802, completed 2026-12-22 04:40 UTC, no item cap |
| Model | qwen3:8b (Q4_K_M) through Ollama, prompt version 2026-11-08.3, temperature 0, 2 parallel requests |
| Hardware | RTX 3080 (10 GB) |
| Runtime | 2 h 58 min for collection and analysis. The median model time per item was 1.5 s. Another program was using the GPU during the first part of the run, so a clean run is faster. |

## Collection and eligibility

| | Steam reviews | Update-page comments |
| --- | ---: | ---: |
| Reported by Steam | 4,195 | 668 |
| Collected | 4,195 (complete) | 668 (complete) |
| Excluded | 257: 252 edited after the window closed, 5 empty | 28: 22 not English, 6 outside the window |
| Eligible | 3,938 | 640 |
| Analyzed | 3,643 | 624 |
| Not analyzed (failed validation or timed out) | 295 | 16 |
| Analysis coverage | 92.5% | 97.5% |

Both sources were collected completely and both clear the 90% coverage the labels require. Reviews edited after the window closed are left out because their text may describe a later update.

## Reception

| | Steam reviews | Update-page comments |
| --- | ---: | ---: |
| Analyzed authors | 3,643 | 493 |
| N: authors with a clear opinion about the patch | 1,102 | 305 |
| Positive / negative / mixed | 35 / 1,052 / 15 | 17 / 274 / 14 |
| Negative share of N | 95.5% | 89.8% |
| Source label | Negative | Negative |

**Overall label: Negative**, because both sources agree. As a separate measure that never decides the label, 883 of the 3,938 eligible reviews (22.4%) recommend the game on Steam.

## Model check

The model's overall sentiment for each analyzed review, compared with the reviewer's own Steam recommendation (the method is in [validation.md](validation.md)):

| Model sentiment | Recommended | Not recommended |
| --- | ---: | ---: |
| Positive | 478 | 29 |
| Negative | 87 | 2,537 |
| Mixed | 94 | 78 |
| Neutral or unclear | 205 | 135 |

Positive and negative answers match the thumbs on 3,015 of 3,131 reviews (96.3%), Cohen's kappa 0.87. The 512 mixed, neutral or unclear answers have no thumbs counterpart and are not scored.

## Most mentioned reasons

Distinct authors who mentioned each reason, as a share of all analyzed authors in that source. A reason is *recurring* when at least 5 authors and 5% of analyzed authors mention it.

| Reason | Steam reviews (of 3,643) | Update-page comments (of 493) |
| --- | ---: | ---: |
| The update overall | 621 (17%), recurring criticism | 116 (24%), recurring criticism |
| Crashes | 354 (10%), recurring criticism | 114 (23%), recurring criticism |
| Anti-cheat | 235 (6%), recurring criticism | 27 (5%), recurring and divided |
| Mods | 67 (2%) | 7 (1%) |
| Performance | 51 (1%) | 11 (2%) |

## What to keep in mind

- **The check covers tone, not topic.** The thumbs comparison shows the model reads sentiment well. Whether a complaint is about 7.2.2 or about the game in general has no reference on Steam, so the reasons rely on the quoted evidence, which links back to each review.
- **Some reasons are misassigned.** For example, one comment filed under crashes ("reflections fix? fsr fix?") is about graphics fixes.
- **A few non-English reviews get through.** Reviews use the language the reviewer picks on Steam, so a German review ("mods nicht verfügbar") was analyzed. The language check applies only to comments, which have no language tag.
- **Failures are counted, not hidden.** 311 eligible items (6.8%) were not analyzed. In 308 a model answer failed validation, nearly always because its evidence was not an exact quote of the text, and 3 timed out. Coverage reports them.
- **Timing is not cause.** Feedback posted while 7.2.2 was the current update is not proof that 7.2.2 caused it.
- **Integrity checks pass.** All six integrity checks in `quality` report 0 problems for this database.

## Reproduce

```powershell
.venv\Scripts\python -m steam_analyzer catalog          # lists updates with their IDs
.venv\Scripts\python -m steam_analyzer run <update id>  # 7.2.2 was update 97 in this database
.venv\Scripts\python -m steam_analyzer results <run id>
.venv\Scripts\python -m steam_analyzer quality
```

A new run collects the feedback as it is on Steam at that moment, so later edits and deletions can change the numbers slightly. The Power BI report shows the run after you click **Refresh**.
