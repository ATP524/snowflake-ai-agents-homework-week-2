USE ROLE AI_AGENTS_ATP524;
USE SECONDARY ROLES NONE;
USE WAREHOUSE compute_wh;
USE DATABASE bootcamp;
USE SCHEMA BOOTCAMP.ATP524_PRIVATE;

--TODO from 01: -- Run 02_check_counts.sql separately for the CC01 and CC02 sql_check values.
    ('CC01', 'unstructureddatamodelingonsnowflakeday1lecture-nov26'),
    ('CC02', 'unstructureddatamodelingonsnowflakeday1lecture-nov26'),

-- Replace the example name with the approved SEARCH_CORPUS table used by
-- the Day 2 COUNT_COURSE_ITEMS procedure. Run this worksheet separately.
SET hw_corpus = 'BOOTCAMP.ATP524.SEARCH_CORPUS'; --this is where the table lives

-- CC01 and CC02 use the same lesson. Each matching corpus row represents
-- one indexed chunk or page. COUNT ignores NULL, so both keys are present
-- even when one source type has no matching rows.
SELECT OBJECT_CONSTRUCT(
    'transcript_chunks', COUNT(CASE WHEN source_type = 'transcript' THEN 1 END),
    'slide_pages', COUNT(CASE WHEN source_type = 'slide' THEN 1 END)
) AS sql_check
FROM IDENTIFIER($hw_corpus)
WHERE lesson_slug = 'unstructureddatamodelingonsnowflakeday1lecture-nov26';
--OUTPUT:
/*
{
  "slide_pages": 33,
  "transcript_chunks": 35
}
*/
-- If both counts are zero, confirm the corpus and lesson before recording them.


--Request ID: fe746a06-2dca-450d-a1de-c53b8e136338