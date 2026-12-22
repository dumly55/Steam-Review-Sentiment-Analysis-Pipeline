# Power BI report

The report is a Power BI project in [`powerbi/`](../powerbi/): open `powerbi/SteamUpdateReactions.pbip` in Power BI Desktop. A project is plain text that works with git:

- `SteamUpdateReactions.SemanticModel/` is the data model in TMDL: the seven tables, their relationships, column settings and 42 DAX measures (one file per table under `definition/tables/`).
- `SteamUpdateReactions.Report/` holds the four report pages, one JSON file per visual, and the colour theme.

The model imports seven PostgreSQL views whose names start with `pbi_`. They are the stable contract between the pipeline and Power BI: the pipeline can change its tables, but these views keep their names, columns and grain. Power BI Desktop is free and runs on Windows. The report uses **Import** mode, which means it keeps a copy of the data and shows new results only after you click **Refresh**.

## Data model

Each view shows only the **latest completed or partial run of each update**, so `update_id` on its own identifies an update and every relationship uses a single column. Timestamps are UTC. The model shows code values as readable text, for example `patch_related` as "Patch related", and no cell is left empty: a missing value reads as plain words, such as "Not tied to a listed change", "No praise quoted" or "Enough for a label".

| Table | One row per | Role |
| --- | --- | --- |
| `pbi_updates` | update | Lookup (dimension): title, window, as-of time, overall label, caveats, `data_kind` (live or synthetic demo) |
| `pbi_sources` | source (Steam reviews, update-page comments) | Lookup (dimension) |
| `pbi_source_results` | update and source | Label, author populations, coverage, exclusions by reason, collection status |
| `pbi_features` | update, source, tier and feature | Distinct authors, polarity split, share with its denominator, recurring status, example quotes |
| `pbi_daily_feedback` | update, source and day since release | Item counts, text sentiment and Steam recommendations per day |
| `pbi_evidence` | quoted observation | Evidence quotes with links back to Steam |
| `pbi_patch_changes` | update and patch-note change | The changes the model was given, numbered C1, C2 and so on |

```mermaid
erDiagram
    pbi_updates ||--o{ pbi_source_results : update_id
    pbi_updates ||--o{ pbi_features : update_id
    pbi_updates ||--o{ pbi_daily_feedback : update_id
    pbi_updates ||--o{ pbi_evidence : update_id
    pbi_updates ||--o{ pbi_patch_changes : update_id
    pbi_sources ||--o{ pbi_source_results : source_type
    pbi_sources ||--o{ pbi_features : source_type
    pbi_sources ||--o{ pbi_daily_feedback : source_type
    pbi_sources ||--o{ pbi_evidence : source_type
```

All nine relationships are many-to-one with a single filter direction, so filters flow from the two lookup tables to the data tables and never from one data table to another. That keeps every update's window and denominator separate.

**Why some author numbers show n/a.** Distinct-author counts come from SQL. They can't be added up: the same person can post during several updates and in both sources, so two updates with 50 authors each don't make 100 people. The author measures therefore show a value only when a visual narrows to one row of their table (one update and one source, plus one feature for feature measures). The Update detail cards show "n/a" otherwise, and also for the Steam recommendation share of comments, which have no thumbs up/down. Author-count columns are set to **Don't summarize** for the same reason. Item counts, such as eligible or analyzed items, can be added up and have normal totals.

## Open the report

1. From the project folder, make sure the views exist and at least one run has finished with status **completed** or **partial** (from the control panel or with `run`):

   ```powershell
   .venv\Scripts\python -m steam_analyzer initdb   # creates or refreshes the pbi_ views
   .venv\Scripts\python -m steam_analyzer demo     # optional: the synthetic demo game
   ```

2. Install **Power BI Desktop** from the Microsoft Store (free).
3. Double-click `powerbi\SteamUpdateReactions.pbip`. The pages open empty, with a note that some tables have no data yet.
4. Click **Refresh** (on the yellow bar, or **Home → Refresh**).
5. When Power BI asks for credentials for `localhost;steam_analyzer`, choose the **Database** tab. Use the read-only `steam_reader` login if you created it (see the README), or the user and password from `DATABASE_URL` in your `.env`. Click **Connect**.
6. If Power BI says it can't connect with encryption and asks to connect without it, click **OK**. The database is on your own computer, and a local PostgreSQL install doesn't use SSL by default.

Power BI remembers the credentials, so later refreshes are one click.

**Another server or database.** The connection uses two parameters, `PgServer` (default `localhost`) and `PgDatabase` (default `steam_analyzer`). Change them with **Home → Transform data → Edit parameters**, then refresh.

## Pages

Every page has the same layout: the title and the page buttons at the top, one row of filters below them with a **Data** notice at its right end, then the visuals. The notice says "Live Steam data", or "Includes invented demo data" in amber when the synthetic demo game is in view. The Update detail, Timeline and Evidence pages open on the [example run](example_run.md) (Devoid of Liberty: 7.2.2); if your database doesn't have that update, the pages stay empty until you pick one of yours in the **Update** filter. Reasons and topics are listed with the most mentioned first.

| Page | What it shows |
| --- | --- |
| Overview | Game filter; totals for updates, eligible and analyzed items, coverage and evidence quotes; one row per update with its window and the overall and source labels as coloured chips; run status, as-of time, capped sample and caveats; eligible items per update by source |
| Update detail | Pick one update and one source. Overall and source labels (coloured), N and analyzed authors, positive, negative and mixed shares of N, Steam's recommendation share, the patch-related reasons as a stacked bar chart and a table with their denominators and example quotes, other topics that don't decide the verdict, and the numbered patch-note changes |
| Timeline | Pick one update. Eligible items per day since release by source, positive and negative text share per day, the window with a note on how days are counted, and cumulative items by source |
| Evidence | Filters for update, source, sentiment, tier and feature (searchable). Every quoted piece of evidence with a link back to Steam, and a coverage table: collection status, cap, exclusions by reason, eligible, analyzed, failed and pending items, coverage and unknown authors |

The report uses a dark theme that matches the control panel. The label colours were checked for colour-blind separation on the dark background: Positive is blue (#338CED), Negative is orange (#E76624), Mixed is teal (#00A888), and Insufficient or uncertain is grey. The two sources have their own colours (Steam reviews violet, update-page comments amber), and no chart mixes source and label colours.

## Refresh after a run

1. Run the analysis from the control panel (or the CLI) and wait for the status **completed** or **partial**.
2. In Power BI, click **Home → Refresh**.

The Run button only updates PostgreSQL. Power BI shows the new results after you refresh. When an update has a newer finished run, that run replaces the older one in every table.

## Saving changes

**File → Save** writes your changes back into the project's text files, so they show up as normal git diffs. The `.pbi/` folders Power BI creates are ignored by git: `cache.abf` holds a copy of the imported Steam text, and `localSettings.json` is per computer.

## How the project was checked

- Before Power BI Desktop first saved the project, every report file validated against the Microsoft JSON schema version it declared (report 3.2.0, page 2.1.0, visual container 2.8.0), and the theme validated against the report theme schema. Desktop's save moves some files to newer schema versions that Microsoft has not published yet.
- The model loads in the Tabular Object Model that ships with Power BI Desktop, with 7 tables, 9 relationships and 42 measures.
- Power BI Desktop 2.161 refreshes the project from a local database and shows all four pages with live and demo data. All 42 measures evaluate without errors, every card and table cell has a value for every update and source, and the item counts per update, quote counts and cumulative daily counts match the same SQL views.
