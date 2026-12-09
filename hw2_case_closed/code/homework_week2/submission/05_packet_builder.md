# 05_packet_builder.sql

Source of `BOOTCAMP.ATP524_PRIVATE.BUILD_HOMEWORK_PACKET()` and its tests, copied unchanged from `sql/05_packet_builder.sql`.

```sql
-- =============================================================================
-- 05_packet_builder.sql: BUILD_HOMEWORK_PACKET()
-- =============================================================================
-- WHAT IT DOES
--   Reads the 4 saved case summaries (HW_CASE_FILES) and 8 saved runs
--   (HW_CASE_RUNS), checks them, and returns ONE JSON object in the shape of
--   examples/homework-packet.json:
--     { "schema_version": 2,
--       "cases": [ { case_id, lesson_slug, diagnosis, changed_setting,
--                    runs: [ {baseline run}, {rerun run} ] }, ... ] }
--
-- README REQUIREMENTS -> WHERE THEY ARE HANDLED
--   CC01-CC04 exactly once, 1 baseline + 1 rerun each   -> STEP A checks
--   Missing or duplicate evidence fails, no packet       -> STEP A + RAISE
--   Same packet every build (no timestamps, fixed order) -> ORDER BY in STEP B/C
--   sql_check key kept as JSON null for CC03/CC04        -> OBJECT_CONSTRUCT_KEEP_NULL
--
-- HOW TO RUN
--   1. Run the CREATE PROCEDURE block once.
--   2. CALL BUILD_HOMEWORK_PACKET();         -- returns the packet
--   3. Run the TESTS at the bottom.
-- =============================================================================

USE ROLE AI_AGENTS_ATP524;
USE SECONDARY ROLES NONE;
USE WAREHOUSE COMPUTE_WH;
USE SCHEMA BOOTCAMP.ATP524_PRIVATE;   -- the procedure is created in this schema


CREATE OR REPLACE PROCEDURE BOOTCAMP.ATP524_PRIVATE.BUILD_HOMEWORK_PACKET()
RETURNS VARIANT             -- the packet is a JSON object; VARIANT holds any JSON
LANGUAGE SQL
EXECUTE AS CALLER           -- runs with YOUR role's privileges, like the logger
AS
$$
DECLARE
    n_problems INTEGER DEFAULT 0;   -- how many checks failed
    packet     VARIANT;             -- the finished JSON packet
    -- Snowflake Scripting exception messages must be fixed text, so this one
    -- points you to the validation query (TEST 0) that lists the exact problems.
    bad_evidence EXCEPTION (-20001,
        'Homework evidence failed validation; no packet built. Run TEST 0 in 05_packet_builder.sql to see each problem.');
BEGIN
    -- =========================================================================
    -- STEP A. Validate before building. Each SELECT below returns one row per
    -- problem; UNION ALL stacks them, and COUNT(*) totals them.
    -- Start from HW_REQUIRED_CASES and LEFT JOIN, so a MISSING row shows up as
    -- NULL instead of silently disappearing (an inner join would hide it).
    -- =========================================================================
    SELECT COUNT(*) INTO :n_problems
    FROM (
        -- 1. A required case has no summary
        SELECT r.case_id FROM BOOTCAMP.ATP524_PRIVATE.HW_REQUIRED_CASES r
        LEFT JOIN BOOTCAMP.ATP524_PRIVATE.HW_CASE_FILES f ON f.case_id = r.case_id
        WHERE f.case_id IS NULL
        UNION ALL
        -- 2. A summary exists for a case that isn't required (unknown case)
        SELECT f.case_id FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_FILES f
        LEFT JOIN BOOTCAMP.ATP524_PRIVATE.HW_REQUIRED_CASES r ON r.case_id = f.case_id
        WHERE r.case_id IS NULL
        UNION ALL
        -- 3. Duplicate summary for the same case
        SELECT case_id FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_FILES
        GROUP BY case_id HAVING COUNT(*) > 1
        UNION ALL
        -- 4. Summary uses the wrong lesson slug for its case
        SELECT f.case_id FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_FILES f
        JOIN BOOTCAMP.ATP524_PRIVATE.HW_REQUIRED_CASES r ON r.case_id = f.case_id
        WHERE f.lesson_slug <> r.lesson_slug
        UNION ALL
        -- 5. Orphan run: a run for a case that isn't required
        SELECT ru.case_id FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS ru
        LEFT JOIN BOOTCAMP.ATP524_PRIVATE.HW_REQUIRED_CASES r ON r.case_id = ru.case_id
        WHERE r.case_id IS NULL
        UNION ALL
        -- 6. A phase other than baseline/rerun
        SELECT case_id FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS
        WHERE phase NOT IN ('baseline', 'rerun')
        UNION ALL
        -- 7. Not exactly 1 baseline AND 1 rerun per required case
        --    (catches both missing runs = 0 and duplicate runs = 2)
        SELECT r.case_id FROM BOOTCAMP.ATP524_PRIVATE.HW_REQUIRED_CASES r
        LEFT JOIN BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS ru ON ru.case_id = r.case_id
        GROUP BY r.case_id
        HAVING COUNT_IF(ru.phase = 'baseline') <> 1 OR COUNT_IF(ru.phase = 'rerun') <> 1
        UNION ALL
        -- 8. Baseline and rerun don't share the same prompt_id and prompt
        SELECT case_id FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS
        GROUP BY case_id
        HAVING COUNT(DISTINCT prompt_id) > 1 OR COUNT(DISTINCT prompt) > 1
    );

    -- Any problem at all: stop here. RAISE ends the procedure with an error,
    -- so no packet is ever returned from bad data.
    IF (n_problems > 0) THEN
        RAISE bad_evidence;
    END IF;

    -- =========================================================================
    -- STEP B/C/D. Build the packet in three levels, one CTE per level.
    -- You can't aggregate twice in one SELECT (runs -> case, then cases ->
    -- packet), so each level gets its own CTE and the next one aggregates it.
    -- =========================================================================
    WITH run_objs AS (
        -- STEP B: one JSON object per run row.
        -- _KEEP_NULL keeps "sql_check": null for CC03/CC04; plain
        -- OBJECT_CONSTRUCT would drop the key because its value is NULL.
        SELECT case_id,
               phase,
               OBJECT_CONSTRUCT_KEEP_NULL(
                   'prompt_id',      prompt_id,
                   'phase',          phase,
                   'prompt',         prompt,
                   'answer',         answer,
                   'tool_evidence',  tool_evidence,
                   'observed_tools', observed_tools,
                   'citations',      citations,
                   'sql_check',      sql_check) AS run_obj
        FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS
    ),
    case_objs AS (
        -- STEP C: one JSON object per case, with its two runs as an array.
        -- WITHIN GROUP (ORDER BY ...) fixes the array order: baseline (0)
        -- before rerun (1). Without it the order isn't guaranteed.
        SELECT f.case_id,
               OBJECT_CONSTRUCT(
                   'case_id',         f.case_id,
                   'lesson_slug',     f.lesson_slug,
                   'diagnosis',       f.diagnosis,
                   'changed_setting', f.changed_setting,
                   'runs', ARRAY_AGG(r.run_obj)
                           WITHIN GROUP (ORDER BY IFF(r.phase = 'baseline', 0, 1))
               ) AS case_obj
        FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_FILES f
        JOIN run_objs r ON r.case_id = f.case_id   -- inner join is safe here: STEP A proved every case has both runs
        -- Every non-aggregated column in the SELECT must be in GROUP BY
        GROUP BY f.case_id, f.lesson_slug, f.diagnosis, f.changed_setting
    )
    -- STEP D: the packet itself. Cases sorted by case_id so every build is
    -- identical; no CURRENT_TIMESTAMP anywhere.
    SELECT OBJECT_CONSTRUCT(
               'schema_version', 2,
               'cases', ARRAY_AGG(case_obj) WITHIN GROUP (ORDER BY case_id))
      INTO :packet
    FROM case_objs;

    -- Return the packet itself, not wrapped in a status object: the agent
    -- passes this result to submit_homework unchanged.
    RETURN packet;
END;
$$;


-- =============================================================================
-- TESTS (README "Before you submit")
-- =============================================================================

-- TEST 0. List every validation problem by name (empty array = all good).
-- Same 8 checks as STEP A, labeled, so you can see what to fix.
WITH problems AS (
    SELECT 'missing case summary: ' || r.case_id AS problem
    FROM HW_REQUIRED_CASES r LEFT JOIN HW_CASE_FILES f ON f.case_id = r.case_id WHERE f.case_id IS NULL
    UNION ALL SELECT 'unknown case summary: ' || f.case_id
    FROM HW_CASE_FILES f LEFT JOIN HW_REQUIRED_CASES r ON r.case_id = f.case_id WHERE r.case_id IS NULL
    UNION ALL SELECT 'duplicate case summary: ' || case_id
    FROM HW_CASE_FILES GROUP BY case_id HAVING COUNT(*) > 1
    UNION ALL SELECT 'wrong lesson_slug: ' || f.case_id
    FROM HW_CASE_FILES f JOIN HW_REQUIRED_CASES r ON r.case_id = f.case_id WHERE f.lesson_slug <> r.lesson_slug
    UNION ALL SELECT 'orphan run: ' || ru.case_id
    FROM HW_CASE_RUNS ru LEFT JOIN HW_REQUIRED_CASES r ON r.case_id = ru.case_id WHERE r.case_id IS NULL
    UNION ALL SELECT 'bad phase: ' || case_id || ' ' || phase
    FROM HW_CASE_RUNS WHERE phase NOT IN ('baseline', 'rerun')
    UNION ALL SELECT 'need 1 baseline + 1 rerun: ' || r.case_id
    FROM HW_REQUIRED_CASES r LEFT JOIN HW_CASE_RUNS ru ON ru.case_id = r.case_id
    GROUP BY r.case_id HAVING COUNT_IF(ru.phase = 'baseline') <> 1 OR COUNT_IF(ru.phase = 'rerun') <> 1
    UNION ALL SELECT 'prompt_id/prompt differ across phases: ' || case_id
    FROM HW_CASE_RUNS GROUP BY case_id HAVING COUNT(DISTINCT prompt_id) > 1 OR COUNT(DISTINCT prompt) > 1
)
SELECT ARRAY_AGG(problem) WITHIN GROUP (ORDER BY problem) AS problems FROM problems;
--OUTPUT: [] --PASSES no problems 
--OUTPUT: ["need 1 baseline + 1 rerun: CC04"]

-- TEST 1. Happy path: should return the packet.
CALL BUILD_HOMEWORK_PACKET();


-- Shape check on the result you just got (expect 4 cases, 2 runs each,
-- baseline first, and sql_check null with the key present for CC03).
SELECT $1:schema_version                  AS schema_version,
       ARRAY_SIZE($1:cases)               AS n_cases,
       $1:cases[0]:case_id                AS first_case,
       $1:cases[2]:runs[0]:phase          AS cc03_first_phase,
       $1:cases[2]:runs[0]:sql_check      AS cc03_sql_check,
       ARRAY_CONTAINS('sql_check'::VARIANT, OBJECT_KEYS($1:cases[2]:runs[0])) AS cc03_has_sql_check_key
FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()));

-- TEST 2. Same packet twice: both hashes must match.
CALL BUILD_HOMEWORK_PACKET();
SET hash_1 = (SELECT HASH($1) FROM TABLE(RESULT_SCAN(LAST_QUERY_ID())));
CALL BUILD_HOMEWORK_PACKET();
SET hash_2 = (SELECT HASH($1) FROM TABLE(RESULT_SCAN(LAST_QUERY_ID())));
SELECT $hash_1 = $hash_2 AS same_packet_twice;
--OUTPUT: TRUE

-- TEST 3. Missing evidence must FAIL. Done inside a transaction so
-- ROLLBACK puts your real row back.
-- IMPORTANT: the CALL is SUPPOSED to error, and an error stops a multi-line
-- worksheet run before it reaches ROLLBACK. So run these one at a time:
--   (a) BEGIN + DELETE + CALL  -> expect error -20001 (that's a PASS)
--   (b) then run ROLLBACK by itself, BEFORE running anything else.
-- Running DDL (e.g. CREATE PROCEDURE) while the transaction is open would
-- auto-commit the DELETE and really lose the row.
BEGIN;
DELETE FROM HW_CASE_RUNS WHERE case_id = 'CC04' AND phase = 'rerun';
CALL BUILD_HOMEWORK_PACKET();   -- expect error -20001 (no packet) = PASS
ROLLBACK;                       -- run this line on its own after the error

-- TEST 4. Duplicate evidence must FAIL. Same pattern: run (a), then ROLLBACK alone.
BEGIN;
INSERT INTO HW_CASE_RUNS SELECT * FROM HW_CASE_RUNS WHERE case_id = 'CC01' AND phase = 'baseline';
CALL BUILD_HOMEWORK_PACKET();   -- expect error -20001 (no packet) = PASS
--OUTPUT: 
/*
Uncaught exception of type 'BAD_EVIDENCE' on line 62 at position 8 : Homework evidence failed validation; no packet built. Run TEST 0 in 05_packet_builder.sql to see each problem.
*/
ROLLBACK;                       -- run this line on its own after the error


-- TEST 5. After TESTS 3 and 4: confirm your real data is back
-- (expect every case 1 / 1 / 1 / 1, and TEST 0 returns []).
SELECT c.case_id,
       COUNT_IF(r.phase = 'baseline') AS baselines,
       COUNT_IF(r.phase = 'rerun')    AS reruns,
       COUNT(DISTINCT r.prompt)       AS distinct_prompts,
       MAX(IFF(f.case_id IS NULL, 0, 1)) AS has_summary
FROM HW_REQUIRED_CASES c
LEFT JOIN HW_CASE_RUNS  r ON r.case_id = c.case_id
LEFT JOIN HW_CASE_FILES f ON f.case_id = c.case_id
GROUP BY c.case_id ORDER BY c.case_id;


-- =============================================================================
-- REVIEW OF THE FIRST DRAFT (what changed and why)
-- =============================================================================
-- 1. IF (LESSON_SLUG IS NULL ...): copied from FETCH_COURSE_CONTEXT. This
--    procedure has no parameters, so LESSON_SLUG doesn't exist (invalid
--    identifier). Removed.
-- 2. r.ANSWER with no comma before r.TOOL_EVIDENCE: syntax error. Fixed.
-- 3. GROUP BY c.case_id while selecting un-aggregated run columns: every
--    non-aggregated column must be grouped. Fixed by building each level in
--    its own CTE with a matching GROUP BY.
-- 4. ORDER BY ...; inside the subquery: a semicolon ends the statement in the
--    middle of the query (syntax error), and ORDER BY in a subquery doesn't
--    control output order anyway. Ordering now lives in WITHIN GROUP.
-- 5. Two levels of ARRAY_AGG in one SELECT, and case_obj never defined:
--    you can't aggregate an aggregate in the same SELECT. Split into
--    run_objs -> case_objs -> packet.
-- 6. Two expressions INTO one variable, and `matches ARRAY` for an OBJECT:
--    now one SELECT ... INTO :packet, typed VARIANT.
-- 7. Case objects lacked case_id/lesson_slug and diagnosis/changed_setting
--    weren't in the output: added to OBJECT_CONSTRUCT in case_objs.
-- 8. RETURN OBJECT_CONSTRUCT('status', ..., 'matches', ...): that wraps the
--    packet, so submit_homework would get the wrong shape. Now returns the
--    packet itself.
-- 9. No validation: README requires failing on missing/duplicate evidence.
--    Added STEP A + RAISE.
-- 10. Procedure name unqualified with no USE SCHEMA: it could be created in
--     whatever schema was current. Now fully qualified.
-- 11. LEFT JOINs from HW_REQUIRED_CASES were the right instinct, for
--     validation. Kept in STEP A, where finding missing rows is the point.



DESCRIBE AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_WRITER_AGENT_FOR_ANNA;
-- =============================================================================
-- REFERENCE: table definitions (from GET_DDL)
-- =============================================================================
/*
create or replace TABLE HW_CASE_RUNS (
  CASE_ID VARCHAR(16777216) NOT NULL,
  PROMPT_ID VARCHAR(16777216) NOT NULL,
  PHASE VARCHAR(16777216) NOT NULL,
  PROMPT VARCHAR(16777216) NOT NULL,
  ANSWER VARCHAR(16777216) NOT NULL,
  TOOL_EVIDENCE VARCHAR(16777216) NOT NULL,
  OBSERVED_TOOLS ARRAY NOT NULL,
  CITATIONS ARRAY NOT NULL,
  SQL_CHECK OBJECT
);

create or replace TABLE HW_CASE_FILES (
  CASE_ID VARCHAR(16777216) NOT NULL,
  LESSON_SLUG VARCHAR(16777216) NOT NULL,
  DIAGNOSIS VARCHAR(16777216) NOT NULL,
  CHANGED_SETTING VARCHAR(16777216) NOT NULL
);

create or replace view HW_REQUIRED_CASES(CASE_ID, LESSON_SLUG) as
SELECT column1::VARCHAR AS case_id, column2::VARCHAR AS lesson_slug
FROM VALUES
    ('CC01', 'unstructureddatamodelingonsnowflakeday1lecture-nov26'),
    ('CC02', 'unstructureddatamodelingonsnowflakeday1lecture-nov26'),
    ('CC03', 'unstructureddatamodelingonsnowflakeday1lab-nov26'),
    ('CC04', 'kickoff-nov26');
*/

```
