-- Use the schema containing your Day 2 SEARCH_CORPUS table.
-- Replace COURSE_WAREHOUSE and every STUDENT_YOUR_NAME before running.
--USE ROLE ALL_USERS_ROLE;
--USE SECONDARY ROLES AI_AGENTS_ATP524;
USE ROLE AI_AGENTS_ATP524;
USE WAREHOUSE compute_wh;
USE DATABASE BOOTCAMP;
USE SCHEMA ATP524_PRIVATE;

-- Each procedure returns one VARIANT object, not a table. The exercise
-- changes the descriptions in Snowsight, not these implementations.

CREATE OR REPLACE PROCEDURE LOOKUP_COURSE_SLIDE(LESSON_SLUG VARCHAR, PAGE_NUMBER NUMBER)
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    matches ARRAY;
BEGIN
    IF (LESSON_SLUG IS NULL OR TRIM(LESSON_SLUG) = '' OR PAGE_NUMBER IS NULL OR PAGE_NUMBER < 1) THEN
        RETURN OBJECT_CONSTRUCT('status', 'invalid_input', 'message',
            'Provide a lesson slug and a 1-based slide page number.');
    END IF;

    SELECT ARRAY_AGG(OBJECT_CONSTRUCT(
        'source_id', r.source_id,
        'citation', r.citation,
        'page_number', r.page_number,
        'excerpt', LEFT(r.search_text, 1500)
    )) WITHIN GROUP (ORDER BY r.source_id)
        INTO :matches
    FROM (
        SELECT c.source_id, c.citation, c.page_number, c.search_text
        FROM BOOTCAMP.ATP524.SEARCH_CORPUS AS c
        WHERE c.source_type = 'slide'
          AND c.lesson_slug = TRIM(:LESSON_SLUG)
          AND c.page_number = :PAGE_NUMBER
        ORDER BY c.source_id
        LIMIT 4
    ) AS r;

    RETURN OBJECT_CONSTRUCT('status', IFF(ARRAY_SIZE(matches) = 0, 'not_found', 'ok'),
        'matches', matches);
END;
$$;

CREATE OR REPLACE PROCEDURE LOOKUP_COURSE_TRANSCRIPT(LESSON_SLUG VARCHAR, AT_SECONDS NUMBER)
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    matches ARRAY;
BEGIN
    IF (LESSON_SLUG IS NULL OR TRIM(LESSON_SLUG) = '' OR AT_SECONDS IS NULL OR AT_SECONDS < 0) THEN
        RETURN OBJECT_CONSTRUCT('status', 'invalid_input', 'message',
            'Provide a lesson slug and elapsed whole seconds from the start of the recording.');
    END IF;

    SELECT ARRAY_AGG(OBJECT_CONSTRUCT(
        'source_id', r.source_id,
        'citation', r.citation,
        'start_seconds', r.start_seconds,
        'end_seconds', r.end_seconds,
        'excerpt', LEFT(r.search_text, 1500)
    )) WITHIN GROUP (ORDER BY r.start_seconds, r.source_id)
        INTO :matches
    FROM (
        SELECT c.source_id, c.citation, c.start_seconds, c.end_seconds, c.search_text
        FROM BOOTCAMP.ATP524.SEARCH_CORPUS AS c
        WHERE c.source_type = 'transcript'
          AND c.lesson_slug = TRIM(:LESSON_SLUG)
          AND :AT_SECONDS BETWEEN c.start_seconds AND c.end_seconds
        ORDER BY c.start_seconds, c.source_id
        LIMIT 4
    ) AS r;

    RETURN OBJECT_CONSTRUCT('status', IFF(ARRAY_SIZE(matches) = 0, 'not_found', 'ok'),
        'timestamps_are_estimated', TRUE, 'matches', matches);
END;
$$;

CREATE OR REPLACE PROCEDURE LOOKUP_COURSE_SOURCE(SOURCE_ID VARCHAR)
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    matches ARRAY;
BEGIN
    IF (SOURCE_ID IS NULL OR TRIM(SOURCE_ID) = '') THEN
        RETURN OBJECT_CONSTRUCT('status', 'invalid_input', 'message',
            'Provide an exact source ID returned by a course tool.');
    END IF;

    SELECT ARRAY_AGG(OBJECT_CONSTRUCT_KEEP_NULL(
        'source_id', c.source_id,
        'source_type', c.source_type,
        'lesson_slug', c.lesson_slug,
        'citation', c.citation,
        'excerpt', LEFT(c.search_text, 1500)
    ))
        INTO :matches
    FROM BOOTCAMP.ATP524.SEARCH_CORPUS AS c
    WHERE c.source_id = TRIM(:SOURCE_ID);

    RETURN OBJECT_CONSTRUCT('status', IFF(ARRAY_SIZE(matches) = 0, 'not_found', 'ok'),
        'matches', matches);
END;
$$;

-- Smoke tests. The first two expect ok when the Day 1 materials are present.
CALL LOOKUP_COURSE_SLIDE('unstructureddatamodelingonsnowflakeday1lecture-nov26', 15);
CALL LOOKUP_COURSE_TRANSCRIPT('unstructureddatamodelingonsnowflakeday1lecture-nov26', 1080);
-- Optional positive source test: copy a source_id from either successful call.
CALL LOOKUP_COURSE_SOURCE('unstructureddatamodelingonsnowflakeday1lecture-nov26:t0014');
--'unstructureddatamodelingonsnowflakeday1lecture-nov26:t0014'
CALL LOOKUP_COURSE_SOURCE('not-a-course-source');  -- not_found, matches: []
CALL LOOKUP_COURSE_SLIDE('unstructureddatamodelingonsnowflakeday1lecture-nov26', 0);  -- invalid_input
