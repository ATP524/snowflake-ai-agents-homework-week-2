USE ROLE AI_AGENTS_ATP524;
USE SECONDARY ROLES NONE;
USE WAREHOUSE compute_wh;
USE DATABASE bootcamp;
USE SCHEMA BOOTCAMP.ATP524_PRIVATE;


-- Select your assigned role, warehouse, and private schema before running.
SELECT CURRENT_ROLE(), CURRENT_WAREHOUSE(), CURRENT_DATABASE(), CURRENT_SCHEMA();

CREATE TABLE IF NOT EXISTS HW_CASE_FILES (
    case_id VARCHAR NOT NULL,
    lesson_slug VARCHAR NOT NULL,
    diagnosis VARCHAR NOT NULL,
    changed_setting VARCHAR NOT NULL
);

CREATE TABLE IF NOT EXISTS HW_CASE_RUNS (
    case_id VARCHAR NOT NULL,
    prompt_id VARCHAR NOT NULL,
    phase VARCHAR NOT NULL, -- baseline or rerun
    prompt VARCHAR NOT NULL,
    answer VARCHAR NOT NULL,
    tool_evidence VARCHAR NOT NULL, -- verified or unverified
    observed_tools ARRAY NOT NULL,
    citations ARRAY NOT NULL, -- objects with source_id and locator
    sql_check OBJECT -- counts for the count prompt; NULL when not applicable
);

-- Run 02_check_counts.sql separately for the CC01 and CC02 sql_check values.

CREATE OR REPLACE VIEW HW_REQUIRED_CASES AS
SELECT column1::VARCHAR AS case_id, column2::VARCHAR AS lesson_slug
FROM VALUES
    ('CC01', 'unstructureddatamodelingonsnowflakeday1lecture-nov26'),
    ('CC02', 'unstructureddatamodelingonsnowflakeday1lecture-nov26'),
    ('CC03', 'unstructureddatamodelingonsnowflakeday1lab-nov26'),
    ('CC04', 'kickoff-nov26');

-- TODO: Implement LOG_HOMEWORK_EVIDENCE(RECORD_KIND VARCHAR,
-- EVIDENCE_JSON VARCHAR) RETURNS VARIANT. See EVIDENCE_LOGGER.md.
-- Register it as a Cortex Agent custom tool and use it to save four case
-- summaries and eight reviewed runs. Log each run only after the answer
-- is final and you've checked its evidence.
--
-- TODO: Implement BUILD_HOMEWORK_PACKET() RETURNS VARIANT.
-- Check HW_CASE_FILES against HW_REQUIRED_CASES: one row per required case,
-- with the assigned slug and no unknown cases. Check HW_CASE_RUNS: one
-- baseline and one rerun per required case, no extra or orphan runs, and
-- identical prompt_id and prompt across the pair. Fail before returning
-- a packet if any check fails.
-- Return one object with schema_version = 2 and a cases array sorted by
-- case_id. Put the baseline before the rerun in each runs array. Keep the
-- sql_check key with JSON null for CC03 and CC04. Omit build timestamps.
--
-- To test your builder, use the statement for the object you created:
-- CALL BUILD_HOMEWORK_PACKET();          -- stored procedure
-- SELECT BUILD_HOMEWORK_PACKET();        -- scalar function
-- Test missing and duplicate runs before submitting.
