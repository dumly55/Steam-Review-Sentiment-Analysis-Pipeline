# Example run: Helldivers 2 update 7.2.2

These are measured results from one complete, uncapped run on live Steam data. The labels and reasons come from a local AI model whose accuracy has **not been measured against human labels yet** (see [validation.md](validation.md)), so treat them as exploratory.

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

- **Not validated yet.** A blind sample of 100 items from this run (51 reviews, 49 comments) is ready for human labeling. The measured agreement will be published in [validation.md](validation.md).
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
