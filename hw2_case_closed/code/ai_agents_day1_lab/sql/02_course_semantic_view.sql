-- Replace the role if needed, COURSE_WAREHOUSE, and STUDENT_YOUR_NAME.
-- Use the schema where Day 2 step 6 created SEARCH_CORPUS.
USE ROLE AI_AGENTS_ATP524;
--ALL_USERS_ROLE;
USE SECONDARY ROLES AI_AGENTS_ATP524;
USE WAREHOUSE compute_wh;
USE DATABASE BOOTCAMP;
USE SCHEMA ATP524_PRIVATE;

CREATE OR REPLACE SEMANTIC VIEW COURSE_CORPUS_METRICS
    TABLES (
        corpus AS SEARCH_CORPUS
            COMMENT = 'One row per transcript chunk, slide page, or FAQ entry.'
    )
    DIMENSIONS (
        corpus.source_type AS source_type
            COMMENT = 'Type of corpus item: transcript, slide, or faq.',
        corpus.lesson_slug AS lesson_slug
            COMMENT = 'Exact course lesson slug. Academy FAQs have no lesson slug.'
    )
    METRICS (
        corpus.indexed_item_count AS COUNT(*)
            COMMENT = 'Number of corpus rows, not distinct lessons, recordings, or slide decks.'
    )
    COMMENT = 'Counts course corpus items. It does not cover index freshness, retrieval quality, or lecture claims.';

-- The first Analyst prompt should match this result.
SELECT source_type, indexed_item_count
FROM SEMANTIC_VIEW(
    COURSE_CORPUS_METRICS
    DIMENSIONS corpus.source_type
    METRICS corpus.indexed_item_count
)
ORDER BY source_type;

-- Control: these rows should match the semantic-view query above.
SELECT source_type, COUNT(*) AS indexed_item_count
FROM SEARCH_CORPUS
GROUP BY source_type
ORDER BY source_type;

-- The Day 1 lecture follow-up should match this result.
SELECT source_type, indexed_item_count
FROM SEMANTIC_VIEW(
    COURSE_CORPUS_METRICS
    DIMENSIONS corpus.source_type
    METRICS corpus.indexed_item_count
    WHERE corpus.lesson_slug = 'unstructureddatamodelingonsnowflakeday1lecture-nov26'
)
ORDER BY source_type;
