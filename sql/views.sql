-- Aggregation views, applied after schema.sql by `python -m steam_analyzer initdb`.
-- Views hold no data, so they are dropped and recreated on every initdb.
--
-- SQL is the authoritative place for every count, share and label. Thresholds and the feature alias map
-- come from each run's frozen config (runs.config -> analysis), so editing config/analysis.json never
-- changes an existing run. Each view states its grain; never join two views at different grains and
-- then count rows.

DROP VIEW IF EXISTS v_quality_checks, pbi_patch_changes, pbi_evidence, pbi_daily_feedback, pbi_features, pbi_source_results,
    pbi_sources, pbi_updates,
    v_latest_update_results, v_sentiment_check, v_update_reception, v_feature_reasons, v_source_reception,
    v_author_reactions, v_feature_authors, v_observations, v_run_feedback CASCADE;

-- Grain: one row per run membership (run, update, source, item).
CREATE VIEW v_run_feedback AS
SELECT rf.run_id, rf.update_id, rf.source_type, rf.source_item_id, rf.eligibility, rf.exclusion_reason,
       rf.analysis_status, rf.cache_hit, rf.assessment_id,
       fi.author_id, fi.created_at, fi.permalink,
       fv.version_id, fv.text, fv.voted_up, fv.language,
       a.overall_sentiment, a.update_relevance
FROM run_feedback rf
JOIN feedback_items fi ON fi.feedback_id = rf.feedback_id
LEFT JOIN feedback_versions fv ON fv.version_id = rf.version_id
LEFT JOIN ai_assessments a ON a.assessment_id = rf.assessment_id AND a.status = 'succeeded';

-- Grain: one row per feature observation of an eligible, successfully analyzed item.
-- tier: patch_related = explicit update reaction, or plausibly related with a linked patch change;
--       tentative = plausibly related without a linked change; general; unrelated.
CREATE VIEW v_observations AS
SELECT rf.run_id, rf.update_id, rf.source_type, rf.source_item_id, o.position, rf.author_id, rf.permalink,
       rf.created_at,
       COALESCE(r.config #>> ARRAY['analysis', 'feature_aliases', o.feature_key], o.feature_key) AS feature_key,
       o.category, o.sentiment, o.relevance, o.change_id, o.evidence,
       CASE WHEN o.relevance = 'explicit_update'
              OR (o.relevance = 'plausibly_related' AND o.change_id IS NOT NULL) THEN 'patch_related'
            WHEN o.relevance = 'plausibly_related' THEN 'tentative'
            WHEN o.relevance = 'general_game' THEN 'general'
            ELSE 'unrelated' END AS tier
FROM v_run_feedback rf
JOIN runs r ON r.run_id = rf.run_id
JOIN feature_observations o ON o.assessment_id = rf.assessment_id
WHERE rf.eligibility = 'eligible' AND rf.analysis_status = 'succeeded';

-- Grain: one row per (run, update, source, tier, feature, identifiable author).
-- An author counts once per feature however many times they mention it. Explicitly mixed, or both
-- positive and negative, is mixed; neutral/unclear never dilutes a clear positive or negative.
CREATE VIEW v_feature_authors AS
SELECT run_id, update_id, source_type, tier, feature_key, author_id,
       CASE WHEN bool_or(sentiment = 'mixed') OR (bool_or(sentiment = 'positive') AND bool_or(sentiment = 'negative'))
                 THEN 'mixed'
            WHEN bool_or(sentiment = 'positive') THEN 'positive'
            WHEN bool_or(sentiment = 'negative') THEN 'negative'
            ELSE 'neutral_unclear' END AS polarity,
       count(*) AS observations
FROM v_observations
WHERE author_id IS NOT NULL
GROUP BY run_id, update_id, source_type, tier, feature_key, author_id;

-- Grain: one row per (run, update, source, identifiable author) with an evaluative patch-related reaction.
-- Built from observation-level relevance, not the item's overall sentiment: general praise of the game
-- plus criticism of a patch change is a negative patch reaction.
CREATE VIEW v_author_reactions AS
SELECT run_id, update_id, source_type, author_id,
       CASE WHEN bool_or(polarity = 'mixed') OR (bool_or(polarity = 'positive') AND bool_or(polarity = 'negative'))
                 THEN 'mixed'
            WHEN bool_or(polarity = 'positive') THEN 'positive'
            ELSE 'negative' END AS reaction
FROM v_feature_authors
WHERE tier = 'patch_related' AND polarity <> 'neutral_unclear'
GROUP BY run_id, update_id, source_type, author_id;

-- Grain: one row per (run, update, source). Populations, coverage and the source label.
CREATE VIEW v_source_reception AS
WITH thresholds AS (
    SELECT run_id,
           (config #>> '{analysis,thresholds,label_min_qualifying_authors}')::int AS min_authors,
           (config #>> '{analysis,thresholds,label_min_coverage}')::numeric AS min_coverage,
           (config #>> '{analysis,thresholds,label_majority_share}')::numeric AS majority,
           (config #>> '{analysis,thresholds,label_min_margin}')::numeric AS margin
    FROM runs
), collection AS (
    SELECT run_id, update_id, source_type,
           CASE WHEN bool_and(status = 'complete') THEN 'complete'
                WHEN bool_and(status = 'unavailable') THEN 'unavailable'
                WHEN bool_or(status IN ('pending', 'collecting')) THEN 'collecting'
                ELSE 'partial' END AS collection_status,
           bool_or(capped) AS capped,
           count(*) AS channels,
           CASE WHEN bool_and(reported_total IS NOT NULL) THEN sum(reported_total) END AS reported_total,
           string_agg(NULLIF(detail, ''), '; ' ORDER BY run_source_id) AS collection_detail
    FROM run_sources
    GROUP BY run_id, update_id, source_type
), items AS (
    SELECT run_id, update_id, source_type,
           count(*) AS collected,
           count(*) FILTER (WHERE eligibility = 'excluded') AS excluded,
           count(*) FILTER (WHERE exclusion_reason = 'outside_window') AS excluded_outside_window,
           count(*) FILTER (WHERE exclusion_reason = 'edited_after_window') AS excluded_edited_after_window,
           count(*) FILTER (WHERE exclusion_reason = 'non_english') AS excluded_non_english,
           count(*) FILTER (WHERE exclusion_reason = 'empty_text') AS excluded_empty_text,
           count(*) FILTER (WHERE eligibility = 'eligible') AS eligible,
           count(*) FILTER (WHERE eligibility = 'eligible' AND language = 'uncertain') AS eligible_uncertain_language,
           count(*) FILTER (WHERE eligibility = 'eligible' AND analysis_status = 'succeeded') AS analyzed,
           count(*) FILTER (WHERE eligibility = 'eligible' AND analysis_status = 'failed') AS failed,
           count(*) FILTER (WHERE eligibility = 'eligible' AND analysis_status = 'pending') AS pending,
           count(*) FILTER (WHERE eligibility = 'eligible' AND cache_hit) AS cache_hits,
           count(DISTINCT author_id) FILTER (WHERE eligibility = 'eligible' AND analysis_status = 'succeeded')
               AS analyzed_authors,
           count(*) FILTER (WHERE eligibility = 'eligible' AND analysis_status = 'succeeded' AND author_id IS NULL)
               AS unknown_author_items,
           count(*) FILTER (WHERE eligibility = 'eligible' AND voted_up) AS recommended,
           count(*) FILTER (WHERE eligibility = 'eligible' AND voted_up IS NOT NULL) AS with_recommendation,
           count(*) FILTER (WHERE overall_sentiment = 'positive') AS text_positive,
           count(*) FILTER (WHERE overall_sentiment = 'negative') AS text_negative,
           count(*) FILTER (WHERE overall_sentiment = 'mixed') AS text_mixed,
           count(*) FILTER (WHERE overall_sentiment IN ('neutral', 'unclear')) AS text_neutral_unclear
    FROM v_run_feedback
    GROUP BY run_id, update_id, source_type
), reactions AS (
    SELECT run_id, update_id, source_type,
           count(*) FILTER (WHERE reaction = 'positive') AS positive_authors,
           count(*) FILTER (WHERE reaction = 'negative') AS negative_authors,
           count(*) FILTER (WHERE reaction = 'mixed') AS mixed_authors
    FROM v_author_reactions
    GROUP BY run_id, update_id, source_type
), combined AS (
    SELECT c.run_id, c.update_id, c.source_type, c.collection_status, c.capped, c.channels, c.reported_total,
           c.collection_detail,
           COALESCE(i.collected, 0) AS collected, COALESCE(i.excluded, 0) AS excluded,
           COALESCE(i.excluded_outside_window, 0) AS excluded_outside_window,
           COALESCE(i.excluded_edited_after_window, 0) AS excluded_edited_after_window,
           COALESCE(i.excluded_non_english, 0) AS excluded_non_english,
           COALESCE(i.excluded_empty_text, 0) AS excluded_empty_text,
           COALESCE(i.eligible, 0) AS eligible,
           COALESCE(i.eligible_uncertain_language, 0) AS eligible_uncertain_language,
           COALESCE(i.analyzed, 0) AS analyzed, COALESCE(i.failed, 0) AS failed,
           COALESCE(i.pending, 0) AS pending, COALESCE(i.cache_hits, 0) AS cache_hits,
           COALESCE(i.analyzed_authors, 0) AS analyzed_authors,
           COALESCE(i.unknown_author_items, 0) AS unknown_author_items,
           COALESCE(i.recommended, 0) AS recommended, COALESCE(i.with_recommendation, 0) AS with_recommendation,
           COALESCE(i.text_positive, 0) AS text_positive, COALESCE(i.text_negative, 0) AS text_negative,
           COALESCE(i.text_mixed, 0) AS text_mixed, COALESCE(i.text_neutral_unclear, 0) AS text_neutral_unclear,
           COALESCE(x.positive_authors, 0) AS positive_authors,
           COALESCE(x.negative_authors, 0) AS negative_authors,
           COALESCE(x.mixed_authors, 0) AS mixed_authors,
           t.min_authors, t.min_coverage, t.majority, t.margin
    FROM collection c
    JOIN thresholds t USING (run_id)
    LEFT JOIN items i USING (run_id, update_id, source_type)
    LEFT JOIN reactions x USING (run_id, update_id, source_type)
), judged AS (
    SELECT combined.*,
           positive_authors + negative_authors + mixed_authors AS qualifying_update_authors,
           round(analyzed::numeric / NULLIF(eligible, 0), 4) AS coverage,
           CASE WHEN collection_status <> 'complete' THEN 'collection ' || collection_status
                WHEN eligible = 0 THEN 'no eligible feedback'
                WHEN analyzed < min_coverage * eligible
                    THEN 'analysis coverage below ' || round(min_coverage * 100) || '%'
                WHEN positive_authors + negative_authors + mixed_authors < min_authors
                    THEN 'fewer than ' || min_authors || ' qualifying authors'
           END AS insufficient_reason
    FROM combined
)
SELECT run_id, update_id, source_type,
       CASE WHEN insufficient_reason IS NOT NULL THEN 'Insufficient feedback'
            WHEN positive_authors >= majority * qualifying_update_authors
             AND positive_authors - negative_authors >= margin * qualifying_update_authors THEN 'Positive'
            WHEN negative_authors >= majority * qualifying_update_authors
             AND negative_authors - positive_authors >= margin * qualifying_update_authors THEN 'Negative'
            ELSE 'Mixed' END AS label,
       insufficient_reason,
       collection_status, capped, channels, reported_total, collection_detail,
       collected, excluded, excluded_outside_window, excluded_edited_after_window, excluded_non_english,
       excluded_empty_text, eligible, eligible_uncertain_language, analyzed, failed, pending, cache_hits, coverage,
       analyzed_authors, unknown_author_items,
       qualifying_update_authors, positive_authors, negative_authors, mixed_authors,
       recommended, with_recommendation,
       round(recommended::numeric / NULLIF(with_recommendation, 0), 4) AS recommendation_share,
       text_positive, text_negative, text_mixed, text_neutral_unclear
FROM judged;

-- Grain: one row per (run, update, source, tier, feature).
-- share = distinct identifiable authors mentioning the feature / analyzed_authors of that source and window.
CREATE VIEW v_feature_reasons AS
WITH obs AS (
    SELECT run_id, update_id, source_type, tier, feature_key,
           mode() WITHIN GROUP (ORDER BY category) AS category,
           mode() WITHIN GROUP (ORDER BY change_id) AS change_id,
           count(*) AS observations,
           count(*) FILTER (WHERE author_id IS NULL) AS unknown_author_observations,
           (array_agg(evidence ORDER BY author_id IS NULL, created_at) FILTER (WHERE sentiment = 'positive'))[1]
               AS positive_example,
           (array_agg(permalink ORDER BY author_id IS NULL, created_at) FILTER (WHERE sentiment = 'positive'))[1]
               AS positive_example_link,
           (array_agg(evidence ORDER BY author_id IS NULL, created_at) FILTER (WHERE sentiment = 'negative'))[1]
               AS negative_example,
           (array_agg(permalink ORDER BY author_id IS NULL, created_at) FILTER (WHERE sentiment = 'negative'))[1]
               AS negative_example_link,
           (array_agg(evidence ORDER BY author_id IS NULL, created_at))[1] AS any_example,
           (array_agg(permalink ORDER BY author_id IS NULL, created_at))[1] AS any_example_link
    FROM v_observations
    GROUP BY run_id, update_id, source_type, tier, feature_key
), authors AS (
    SELECT run_id, update_id, source_type, tier, feature_key,
           count(*) AS authors,
           count(*) FILTER (WHERE polarity = 'positive') AS positive_authors,
           count(*) FILTER (WHERE polarity = 'negative') AS negative_authors,
           count(*) FILTER (WHERE polarity = 'mixed') AS mixed_authors,
           count(*) FILTER (WHERE polarity = 'neutral_unclear') AS neutral_unclear_authors
    FROM v_feature_authors
    GROUP BY run_id, update_id, source_type, tier, feature_key
), joined AS (
    SELECT o.*, COALESCE(a.authors, 0) AS authors,
           COALESCE(a.positive_authors, 0) AS positive_authors,
           COALESCE(a.negative_authors, 0) AS negative_authors,
           COALESCE(a.mixed_authors, 0) AS mixed_authors,
           COALESCE(a.neutral_unclear_authors, 0) AS neutral_unclear_authors,
           s.analyzed_authors,
           (r.config #>> '{analysis,thresholds,recurring_min_authors}')::int AS min_authors,
           (r.config #>> '{analysis,thresholds,recurring_min_share}')::numeric AS min_share
    FROM obs o
    LEFT JOIN authors a USING (run_id, update_id, source_type, tier, feature_key)
    JOIN v_source_reception s USING (run_id, update_id, source_type)
    JOIN runs r ON r.run_id = o.run_id
), passes AS (
    SELECT joined.*,
           positive_authors >= min_authors AND positive_authors >= min_share * analyzed_authors AS positive_recurs,
           negative_authors >= min_authors AND negative_authors >= min_share * analyzed_authors AS negative_recurs,
           mixed_authors >= min_authors AND mixed_authors >= min_share * analyzed_authors AS mixed_recurs,
           positive_authors + negative_authors + mixed_authors >= min_authors
               AND positive_authors + negative_authors + mixed_authors >= min_share * analyzed_authors AS evaluative_recurs,
           authors >= min_authors AND authors >= min_share * analyzed_authors AS mentions_recur
    FROM joined
)
SELECT run_id, update_id, source_type, tier, feature_key, category, change_id,
       authors, analyzed_authors, round(authors::numeric / NULLIF(analyzed_authors, 0), 4) AS share,
       positive_authors, negative_authors, mixed_authors, neutral_unclear_authors,
       observations, unknown_author_observations,
       CASE WHEN positive_recurs AND NOT negative_recurs AND NOT mixed_recurs THEN 'recurring_praise'
            WHEN negative_recurs AND NOT positive_recurs AND NOT mixed_recurs THEN 'recurring_criticism'
            WHEN evaluative_recurs THEN 'recurring_mixed'
            WHEN mentions_recur THEN 'recurring_neutral'
            ELSE 'limited' END AS support,
       positive_example, positive_example_link, negative_example, negative_example_link,
       any_example, any_example_link
FROM passes;

-- Grain: one row per (run, update). The overall label combines the two source labels.
CREATE VIEW v_update_reception AS
WITH src AS (
    SELECT run_id, update_id,
           max(label) FILTER (WHERE source_type = 'review') AS reviews_label,
           max(label) FILTER (WHERE source_type = 'comment') AS comments_label
    FROM v_source_reception
    GROUP BY run_id, update_id
), usable AS (
    SELECT src.*,
           reviews_label IS NOT NULL AND reviews_label <> 'Insufficient feedback' AS reviews_usable,
           comments_label IS NOT NULL AND comments_label <> 'Insufficient feedback' AS comments_usable
    FROM src
)
SELECT ru.run_id, ru.update_id, u.title, u.version, ru.window_start, ru.window_end, ru.window_status,
       r.cutoff_at AS as_of, r.status AS run_status, ru.notes_status, ru.notes_truncated,
       ru.simultaneous_release, snap.released_at_source,
       us.reviews_label, us.comments_label,
       CASE WHEN ru.window_status = 'uncertain' THEN 'Uncertain window'
            WHEN us.reviews_usable AND us.comments_usable THEN
                 CASE WHEN us.reviews_label = us.comments_label THEN us.reviews_label ELSE 'Mixed' END
            WHEN us.reviews_usable THEN us.reviews_label
            WHEN us.comments_usable THEN us.comments_label
            ELSE 'Insufficient feedback' END AS overall_label,
       CASE WHEN us.reviews_usable AND us.comments_usable THEN 'both sources'
            WHEN us.reviews_usable THEN 'provisional, reviews only'
            WHEN us.comments_usable THEN 'provisional, comments only' END AS basis,
       array_remove(ARRAY[
           CASE WHEN ru.window_status = 'ongoing' THEN 'Ongoing window: results are as of the run cutoff.' END,
           CASE WHEN ru.window_status = 'uncertain' THEN 'Uncertain window: ' || ru.window_note END,
           CASE WHEN ru.simultaneous_release
                THEN 'Released at the same time as another update; feedback cannot be attributed to only one.' END,
           CASE WHEN snap.released_at_source = 'announcement_published'
                THEN 'Release time is the announcement post time (no separate go-live time is published).' END,
           CASE WHEN ru.notes_status = 'edited_after_window'
                THEN 'Patch notes were edited after this window closed and no earlier copy exists; patch context is provisional.' END,
           CASE WHEN ru.notes_status = 'missing' THEN 'No patch notes were captured; patch context is missing.' END,
           CASE WHEN ru.notes_truncated
                THEN 'Patch notes were cut to fit the model input; changes after the cut were not available to it.' END
       ], NULL) AS caveats
FROM run_updates ru
JOIN runs r ON r.run_id = ru.run_id
JOIN updates u ON u.update_id = ru.update_id
LEFT JOIN usable us ON us.run_id = ru.run_id AND us.update_id = ru.update_id
LEFT JOIN LATERAL (
    SELECT e ->> 'released_at_source' AS released_at_source
    FROM jsonb_array_elements(r.timeline_snapshot) e
    WHERE (e ->> 'update_id')::bigint = ru.update_id
) snap ON TRUE;

-- Grain: one row per (run, update) with analyzed reviews.
-- An automatic check of the model's reading: its overall text sentiment against each reviewer's own Steam
-- recommendation. Positive pairs with recommended, negative with not recommended. Mixed, neutral and
-- unclear have no counterpart, so they are counted but left out of agreement and kappa. It never feeds a label.
CREATE VIEW v_sentiment_check AS
WITH cells AS (
    SELECT run_id, update_id,
           count(*) FILTER (WHERE overall_sentiment = 'positive' AND voted_up) AS positive_recommended,
           count(*) FILTER (WHERE overall_sentiment = 'positive' AND NOT voted_up) AS positive_not_recommended,
           count(*) FILTER (WHERE overall_sentiment = 'negative' AND voted_up) AS negative_recommended,
           count(*) FILTER (WHERE overall_sentiment = 'negative' AND NOT voted_up) AS negative_not_recommended,
           count(*) FILTER (WHERE overall_sentiment = 'mixed' AND voted_up) AS mixed_recommended,
           count(*) FILTER (WHERE overall_sentiment = 'mixed' AND NOT voted_up) AS mixed_not_recommended,
           count(*) FILTER (WHERE overall_sentiment IN ('neutral', 'unclear') AND voted_up) AS neutral_recommended,
           count(*) FILTER (WHERE overall_sentiment IN ('neutral', 'unclear') AND NOT voted_up) AS neutral_not_recommended
    FROM v_run_feedback
    WHERE source_type = 'review' AND eligibility = 'eligible' AND overall_sentiment IS NOT NULL AND voted_up IS NOT NULL
    GROUP BY run_id, update_id
), totals AS (
    SELECT cells.*,
           positive_recommended + positive_not_recommended + negative_recommended + negative_not_recommended AS decided,
           positive_recommended + negative_not_recommended AS agreeing,
           -- chance agreement: P(model positive) * P(recommended) + P(model negative) * P(not recommended)
           ((positive_recommended + positive_not_recommended)::numeric * (positive_recommended + negative_recommended)
            + (negative_recommended + negative_not_recommended)::numeric * (positive_not_recommended + negative_not_recommended))
           / NULLIF((positive_recommended + positive_not_recommended + negative_recommended + negative_not_recommended)::numeric ^ 2, 0)
               AS expected
    FROM cells
)
SELECT run_id, update_id,
       positive_recommended, positive_not_recommended, negative_recommended, negative_not_recommended,
       mixed_recommended, mixed_not_recommended, neutral_recommended, neutral_not_recommended,
       decided, agreeing,
       round(agreeing::numeric / NULLIF(decided, 0), 4) AS agreement,
       round((agreeing::numeric / NULLIF(decided, 0) - expected) / NULLIF(1 - expected, 0), 4) AS kappa
FROM totals;

-- Grain: one row per update: its most recent completed or partial run.
CREATE VIEW v_latest_update_results AS
SELECT DISTINCT ON (update_id) *
FROM v_update_reception
WHERE run_status IN ('completed', 'partial')
ORDER BY update_id, run_id DESC;

-- Grain: one row per (game, check), across every run of that game.
-- integrity checks should always find 0 rows (status pass, otherwise FAIL); info checks report counts.
CREATE VIEW v_quality_checks AS
SELECT g.app_id, c.kind, c.check_name, c.affected, c.detail,
       CASE WHEN c.kind = 'info' THEN 'info' WHEN c.affected = 0 THEN 'pass' ELSE 'FAIL' END AS status
FROM games g
CROSS JOIN LATERAL (
    SELECT 1 AS sort, 'integrity' AS kind, 'Eligible feedback outside its update window' AS check_name,
           count(*) AS affected, NULL::text AS detail
    FROM run_feedback rf
    JOIN runs r USING (run_id)
    JOIN run_updates ru USING (run_id, update_id)
    JOIN feedback_items fi ON fi.feedback_id = rf.feedback_id
    WHERE r.app_id = g.app_id AND rf.eligibility = 'eligible'
      AND NOT (fi.created_at >= ru.window_start AND fi.created_at < COALESCE(ru.window_end, r.cutoff_at))
    UNION ALL
    SELECT 2, 'integrity', 'Feedback dated after it was collected', count(*), NULL
    FROM feedback_items
    WHERE app_id = g.app_id AND created_at > first_observed_at + interval '5 minutes'
    UNION ALL
    SELECT 3, 'integrity', 'Assessment made from different text than the analyzed version', count(*), NULL
    FROM run_feedback rf
    JOIN runs r USING (run_id)
    JOIN feedback_versions fv ON fv.version_id = rf.version_id
    JOIN ai_assessments a ON a.assessment_id = rf.assessment_id
    WHERE r.app_id = g.app_id AND a.text_sha256 <> fv.text_sha256
    UNION ALL
    SELECT 4, 'integrity', 'Evidence quote not found in the feedback text', count(*), NULL
    FROM v_run_feedback rf
    JOIN runs r USING (run_id)
    JOIN feature_observations o ON o.assessment_id = rf.assessment_id
    WHERE r.app_id = g.app_id  -- same whitespace-collapsing match the extraction validator uses
      AND position(btrim(regexp_replace(o.evidence, '\s+', ' ', 'g'))
                   IN btrim(regexp_replace(rf.text, '\s+', ' ', 'g'))) = 0
    UNION ALL
    SELECT 5, 'integrity', 'Eligible items never analyzed in a finished run', count(*), NULL
    FROM run_feedback rf
    JOIN runs r USING (run_id)
    WHERE r.app_id = g.app_id AND r.status IN ('completed', 'partial')
      AND rf.eligibility = 'eligible' AND rf.analysis_status = 'pending'
    UNION ALL
    SELECT 6, 'integrity', 'Populations out of order (analyzed > eligible, or qualifying > analyzed authors)',
           count(*), NULL
    FROM v_source_reception s
    JOIN runs r USING (run_id)
    WHERE r.app_id = g.app_id AND (s.analyzed > s.eligible OR s.qualifying_update_authors > s.analyzed_authors)
    UNION ALL
    SELECT 7, 'info', 'Model answers that failed validation', COALESCE(sum(n), 0)::bigint,
           string_agg(reason || ' ' || n, ', ' ORDER BY n DESC)
    FROM (SELECT CASE WHEN error LIKE '%not an exact quote%' THEN 'evidence not quoted'
                      WHEN error LIKE '%not valid JSON%' THEN 'invalid JSON'
                      WHEN error LIKE '%not a listed change%' THEN 'unknown change id'
                      WHEN error LIKE '%must be one of%' THEN 'invalid value'
                      ELSE 'other' END AS reason, count(*) AS n
          FROM ai_assessments WHERE app_id = g.app_id AND status = 'failed' GROUP BY 1) f
    UNION ALL
    SELECT 8, 'info', 'Exclusions across all runs (an item in two runs counts twice)', COALESCE(sum(n), 0)::bigint,
           string_agg(exclusion_reason || ' ' || n, ', ' ORDER BY n DESC)
    FROM (SELECT exclusion_reason, count(*) AS n FROM run_feedback rf JOIN runs r USING (run_id)
          WHERE r.app_id = g.app_id AND rf.eligibility = 'excluded' GROUP BY 1) x
    UNION ALL
    SELECT 9, 'info', 'Analyzed items with an unknown author', count(*), NULL
    FROM run_feedback rf
    JOIN runs r USING (run_id)
    JOIN feedback_items fi ON fi.feedback_id = rf.feedback_id
    WHERE r.app_id = g.app_id AND rf.analysis_status = 'succeeded' AND fi.author_id IS NULL
    UNION ALL
    SELECT 10, 'info', 'Sources that stopped early (not capped) or were unavailable', count(*),
           string_agg(DISTINCT rs.status, ', ')
    FROM run_sources rs
    JOIN runs r USING (run_id)
    WHERE r.app_id = g.app_id AND (rs.status = 'unavailable' OR (rs.status = 'partial' AND NOT rs.capped))
    UNION ALL
    SELECT 11, 'info', 'Analyzed updates with uncertain windows or a simultaneous release', count(*), NULL
    FROM run_updates ru
    JOIN runs r USING (run_id)
    WHERE r.app_id = g.app_id AND (ru.window_status = 'uncertain' OR ru.simultaneous_release)
    UNION ALL
    SELECT 12, 'info', 'Analyzed updates with missing or later-edited patch notes', count(*),
           string_agg(DISTINCT notes_status, ', ')
    FROM run_updates ru
    JOIN runs r USING (run_id)
    WHERE r.app_id = g.app_id AND ru.notes_status IN ('missing', 'edited_after_window')
) c
ORDER BY g.app_id, c.sort;

-- ---------------------------------------------------------------------------
-- Power BI views (pbi_*): the stable contract the report imports. Each holds only the latest completed
-- or partial run of every update, so update_id alone is the key and relationships need one column.
-- Timestamps are plain UTC (*_utc). Author counts come from SQL: never add them up across updates or
-- sources in the report, because one person can post in several windows and in both sources.
-- ---------------------------------------------------------------------------

-- Grain: one row per update with a finished run. Dimension table.
CREATE VIEW pbi_updates AS
SELECT l.update_id, l.run_id, g.name AS game,
       CASE WHEN g.is_synthetic THEN 'Synthetic demo' ELSE 'Live Steam data' END AS data_kind,
       l.title, l.version, u.release_type,
       l.window_start AT TIME ZONE 'UTC' AS window_start_utc,
       l.window_end AT TIME ZONE 'UTC' AS window_end_utc,
       l.window_status, l.as_of AT TIME ZONE 'UTC' AS as_of_utc, l.run_status,
       EXISTS (SELECT 1 FROM run_sources s WHERE s.run_id = l.run_id AND s.update_id = l.update_id AND s.capped)
           AS capped_sample,
       l.overall_label, l.basis, l.reviews_label, l.comments_label,
       array_to_string(l.caveats, ' ') AS caveats
FROM v_latest_update_results l
JOIN updates u ON u.update_id = l.update_id
JOIN games g ON g.app_id = u.app_id;

-- Grain: one row per source. Dimension table, so one slicer filters every source-level table.
CREATE VIEW pbi_sources AS
SELECT * FROM (VALUES ('review', 'Steam reviews', 1), ('comment', 'Update-page comments', 2))
    AS s (source_type, source_name, sort_order);

-- Grain: one row per (update, source). Label, populations, coverage, exclusions and collection status.
CREATE VIEW pbi_source_results AS
SELECT s.*
FROM v_source_reception s
JOIN pbi_updates p USING (run_id, update_id);

-- Grain: one row per (update, source, tier, feature). share = authors / analyzed_authors of that source.
CREATE VIEW pbi_features AS
SELECT f.*, c.text AS change_text
FROM v_feature_reasons f
JOIN pbi_updates p USING (run_id, update_id)
LEFT JOIN run_note_changes c USING (run_id, update_id, change_id);

-- Grain: one row per (update, source, day_number) with eligible feedback. Day 0 is the first 24 hours
-- after the release, so several updates line up on one axis. These are item counts, not people.
CREATE VIEW pbi_daily_feedback AS
SELECT update_id, source_type, day_number,
       (window_start + day_number * interval '1 day') AT TIME ZONE 'UTC' AS day_start_utc,
       count(*) AS eligible_items,
       count(*) FILTER (WHERE analysis_status = 'succeeded') AS analyzed_items,
       count(*) FILTER (WHERE analysis_status = 'failed') AS failed_items,
       count(*) FILTER (WHERE overall_sentiment = 'positive') AS text_positive,
       count(*) FILTER (WHERE overall_sentiment = 'negative') AS text_negative,
       count(*) FILTER (WHERE overall_sentiment = 'mixed') AS text_mixed,
       count(*) FILTER (WHERE overall_sentiment IN ('neutral', 'unclear')) AS text_neutral_unclear,
       count(*) FILTER (WHERE voted_up) AS recommended,
       count(*) FILTER (WHERE NOT voted_up) AS not_recommended
FROM (SELECT f.*, ru.window_start,
             floor(extract(epoch FROM f.created_at - ru.window_start) / 86400)::int AS day_number
      FROM v_run_feedback f
      JOIN pbi_updates p USING (run_id, update_id)
      JOIN run_updates ru USING (run_id, update_id)
      WHERE f.eligibility = 'eligible') d
GROUP BY update_id, source_type, day_number, window_start;

-- Grain: one row per feature observation (update, source, item, position). Quotes for drill-down:
-- counting these rows counts mentions, not people.
CREATE VIEW pbi_evidence AS
SELECT o.update_id, o.source_type, o.source_item_id, o.position, o.feature_key, o.category, o.sentiment,
       o.relevance, o.tier, o.change_id, c.text AS change_text, o.evidence, o.permalink,
       o.author_id IS NOT NULL AS author_known,
       o.created_at AT TIME ZONE 'UTC' AS created_at_utc
FROM v_observations o
JOIN pbi_updates p USING (run_id, update_id)
LEFT JOIN run_note_changes c USING (run_id, update_id, change_id);

-- Grain: one row per (update, change): the patch-note changes the model was given, in note order.
CREATE VIEW pbi_patch_changes AS
SELECT c.update_id, c.change_id, substring(c.change_id FROM 2)::int AS change_number, c.section, c.text
FROM run_note_changes c
JOIN pbi_updates p USING (run_id, update_id);
