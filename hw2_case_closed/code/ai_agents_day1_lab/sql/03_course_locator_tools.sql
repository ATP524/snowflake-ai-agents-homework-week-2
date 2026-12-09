-- Use the same role, warehouse, database, and student schema as worksheet 01.
-- Replace COURSE_WAREHOUSE and every STUDENT_YOUR_NAME before running.
--USE ROLE ALL_USERS_ROLE;
--USE SECONDARY ROLES AI_AGENTS_ATP524;
USE ROLE AI_AGENTS_ATP524;
USE WAREHOUSE compute_wh;
USE DATABASE BOOTCAMP;
USE SCHEMA ATP524_PRIVATE;

-- These tools return locators, never excerpt text.
CREATE OR REPLACE PROCEDURE LIST_COURSE_SLIDE_PAGES(LESSON_SLUG VARCHAR)
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    matches ARRAY;
BEGIN
    IF (LESSON_SLUG IS NULL OR TRIM(LESSON_SLUG) = '') THEN
        RETURN OBJECT_CONSTRUCT('status', 'invalid_input');
    END IF;
    SELECT ARRAY_AGG(OBJECT_CONSTRUCT('source_id', source_id, 'page_number', page_number,
        'citation', citation)) WITHIN GROUP (ORDER BY page_number, source_id)
        INTO :matches
    FROM (
        SELECT c.source_id, c.page_number, c.citation
        FROM BOOTCAMP.ATP524.SEARCH_CORPUS c
        WHERE c.lesson_slug = TRIM(:LESSON_SLUG) AND c.source_type = 'slide'
        ORDER BY c.page_number, c.source_id
        LIMIT 20
    ) pages;
    RETURN OBJECT_CONSTRUCT('status', IFF(ARRAY_SIZE(matches) = 0, 'not_found', 'ok'),
        'matches', matches);
END;
$$;

CREATE OR REPLACE PROCEDURE LIST_COURSE_TRANSCRIPT_TIMES(LESSON_SLUG VARCHAR)
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    matches ARRAY;
BEGIN
    IF (LESSON_SLUG IS NULL OR TRIM(LESSON_SLUG) = '') THEN
        RETURN OBJECT_CONSTRUCT('status', 'invalid_input');
    END IF;
    SELECT ARRAY_AGG(OBJECT_CONSTRUCT('source_id', source_id, 'start_seconds', start_seconds,
        'end_seconds', end_seconds, 'citation', citation))
        WITHIN GROUP (ORDER BY start_seconds, source_id)
        INTO :matches
    FROM (
        SELECT c.source_id, c.start_seconds, c.end_seconds, c.citation
        FROM BOOTCAMP.ATP524.SEARCH_CORPUS c
        WHERE c.lesson_slug = TRIM(:LESSON_SLUG) AND c.source_type = 'transcript'
          AND c.start_seconds IS NOT NULL AND c.end_seconds IS NOT NULL
        ORDER BY c.start_seconds, c.source_id
        LIMIT 20
    ) timings;
    RETURN OBJECT_CONSTRUCT('status', IFF(ARRAY_SIZE(matches) = 0, 'not_found', 'ok'),
        'timestamps_are_estimated', TRUE, 'matches', matches);
END;
$$;

CREATE OR REPLACE PROCEDURE LOOKUP_COURSE_CITATION(SOURCE_ID VARCHAR)
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    matches ARRAY;
BEGIN
    IF (SOURCE_ID IS NULL OR TRIM(SOURCE_ID) = '') THEN
        RETURN OBJECT_CONSTRUCT('status', 'invalid_input');
    END IF;
    SELECT ARRAY_AGG(OBJECT_CONSTRUCT('source_id', c.source_id, 'source_type', c.source_type,
        'citation', c.citation)) INTO :matches
    FROM BOOTCAMP.ATP524.SEARCH_CORPUS c
    WHERE c.source_id = TRIM(:SOURCE_ID);
    RETURN OBJECT_CONSTRUCT('status', IFF(ARRAY_SIZE(matches) = 0, 'not_found', 'ok'),
        'matches', matches);
END;
$$;

CALL LIST_COURSE_SLIDE_PAGES('unstructureddatamodelingonsnowflakeday1lecture-nov26');
CALL LIST_COURSE_TRANSCRIPT_TIMES('unstructureddatamodelingonsnowflakeday1lecture-nov26');
-- Replace with a source_id from either list; expect status ok and no excerpt.
CALL LOOKUP_COURSE_CITATION('<source_id>');
CALL LOOKUP_COURSE_CITATION('unstructureddatamodelingonsnowflakeday1lecture-nov26:t0003');
--OUTPUT
/*
{
  "matches": [
    {
      "citation": "Unstructured Data Modeling on Snowflake Day 1 Lecture, transcript about 3:41-5:07",
      "source_id": "unstructureddatamodelingonsnowflakeday1lecture-nov26:t0003",
      "source_type": "transcript"
    }
  ],
  "status": "ok"
}
*/
