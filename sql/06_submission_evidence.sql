-- =============================================================================
-- 06_submission_evidence.sql: collect trusted evidence for an agent submission
-- =============================================================================
-- WHY THIS FILE EXISTS
--   The grader wants server-origin evidence for Sections C and D:
--     1. The raw JSON that submit_homework returned, for the first filing AND
--        for the identical retry (status + attempt number).
--     2. The Discord bot DM showing "Submitted" for the packet being graded.
--     3. A packet HASH() next to that screenshot, so it can be matched to TEST 2.
--     4. (Optional) Observability rows with tool name, status and request_id.
--
-- KEY LESSON
--   Snowflake traces record THAT a tool ran (name, status, request_id) but NOT
--   what it returned. In BLOGGING_WRITER_AGENT_FOR_ANNA's traces, no span holds
--   the server response or the agent's reply text, and the Snowsight trace
--   panel shows "[Redacted]". So the raw response can't be recovered afterwards.
--   You must CAPTURE IT AT CALL TIME. This file makes the agent save it to a
--   table as part of the submission.
--
-- ORDER OF USE
--   Run SETUP once (STEP 1), then for each submission:
--     STEP 2 before submitting, STEP 3 in the agent chat,
--     STEPS 4-5 after approving, STEP 6 to package it.
-- =============================================================================

USE ROLE AI_AGENTS_ATP524;
USE SECONDARY ROLES NONE;
USE WAREHOUSE COMPUTE_WH;
USE SCHEMA BOOTCAMP.ATP524_PRIVATE;


-- =============================================================================
-- STEP 1 (SETUP, once). A receipts table plus a logger the agent can call.
-- =============================================================================
-- One row per submit_homework call. RAW_RESPONSE is the server's JSON exactly as
-- returned. PACKET_HASH ties the filing to the packet's content.
CREATE TABLE IF NOT EXISTS BOOTCAMP.ATP524_PRIVATE.HW_SUBMISSION_RECEIPTS (
    logged_at     TIMESTAMP_NTZ DEFAULT SYSDATE(),   -- UTC; SYSDATE() is UTC
    call_label    VARCHAR NOT NULL,                  -- 'first_filing' / 'retry' / ...
    question_id   INTEGER NOT NULL,
    packet_hash   VARCHAR NOT NULL,                  -- HASH(packet), computed here, not by the agent
    raw_response  VARIANT NOT NULL                   -- server JSON, unchanged
);

-- The agent passes the response text. The procedure computes the packet hash
-- ITSELF from the saved rows, so the agent can't get the hash wrong.
CREATE OR REPLACE PROCEDURE BOOTCAMP.ATP524_PRIVATE.LOG_SUBMISSION_RECEIPT(
    CALL_LABEL VARCHAR, QUESTION_ID INTEGER, RAW_RESPONSE VARCHAR)
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    packet VARIANT;
    resp   VARIANT;
    h      VARCHAR;
BEGIN
    resp := TRY_PARSE_JSON(:RAW_RESPONSE);              -- NULL if not valid JSON
    IF (resp IS NULL) THEN
        resp := TO_VARIANT(:RAW_RESPONSE);              -- keep plain-text responses as a string
    END IF;
    CALL BOOTCAMP.ATP524_PRIVATE.BUILD_HOMEWORK_PACKET() INTO :packet;  -- same packet the filing used
    h := HASH(packet)::VARCHAR;
    INSERT INTO BOOTCAMP.ATP524_PRIVATE.HW_SUBMISSION_RECEIPTS (call_label, question_id, packet_hash, raw_response)
        SELECT :CALL_LABEL, :QUESTION_ID, :h, :resp;
    RETURN OBJECT_CONSTRUCT('saved', TRUE, 'call_label', :CALL_LABEL, 'packet_hash', :h);
END;
$$;

-- Then register it on the writer agent: Agent editor -> Tools -> Custom tool ->
-- procedure LOG_SUBMISSION_RECEIPT. Suggested description:
--   "Right after every submit_homework call, save its response. Pass
--    RAW_RESPONSE as the exact tool output text, unchanged. Use CALL_LABEL
--    first_filing or retry."
-- Save and publish, then check DEFAULT and PRODUCTION point to the new version.


-- =============================================================================
-- STEP 2 (before submitting). Record the packet's fingerprint.
-- =============================================================================
-- HASH() works on the JSON's content, not its spacing. So it stays the same
-- even if the agent re-formats packet.json, while byte sizes can differ.
-- SHA2 of the compact JSON is a second, standard fingerprint.
EXECUTE IMMEDIATE $$
DECLARE p VARIANT;
BEGIN
    CALL BOOTCAMP.ATP524_PRIVATE.BUILD_HOMEWORK_PACKET() INTO :p;
    RETURN OBJECT_CONSTRUCT(
        'packet_hash',  HASH(p),                 -- compare with TEST 2 in 05_packet_builder.sql
        'sha256',       SHA2(TO_JSON(p), 256),
        'compact_bytes', LENGTH(TO_JSON(p)),
        'n_cases',      ARRAY_SIZE(p:cases));
END;
$$;
-- Write down packet_hash. It goes next to the Discord screenshot (STEP 5).


-- =============================================================================
-- STEP 3 (agent chat). Submit, then capture the raw response twice.
-- =============================================================================
-- Prompt for the FIRST filing:
--   Call build_homework_packet. If it fails, show the error and stop.
--   Call DataExpert submit_homework for question_id 5576 with packet.json
--   (the result, unchanged) and the attached files.
--   Then call log_submission_receipt with CALL_LABEL 'first_filing',
--   QUESTION_ID 5576 and RAW_RESPONSE set to the exact submit_homework output.
--   Finally, show me that output verbatim in a code block.
--
-- Prompt for the RETRY, in the same chat and BEFORE approving: the same prompt
-- with CALL_LABEL 'retry'.
-- Screenshot each code block. That is the "raw JSON" the grader asked for.


-- =============================================================================
-- STEP 4 (after both calls). Prove the retry matched the first filing.
-- =============================================================================
SELECT call_label, logged_at, packet_hash,
       raw_response                       AS raw_json,      -- the grader's "raw JSON"
       raw_response:outcome::VARCHAR      AS outcome,       -- key names depend on the server;
       raw_response:attempt::VARCHAR      AS attempt        -- inspect raw_json and adjust
FROM BOOTCAMP.ATP524_PRIVATE.HW_SUBMISSION_RECEIPTS
WHERE question_id = 5576
ORDER BY logged_at;

-- One-line verdict: the retry passes if both rows have the same hash and attempt.
SELECT COUNT(*)                                  AS calls,
       COUNT(DISTINCT packet_hash) = 1           AS same_packet,
       COUNT(DISTINCT raw_response:attempt) = 1  AS same_attempt
FROM BOOTCAMP.ATP524_PRIVATE.HW_SUBMISSION_RECEIPTS
WHERE question_id = 5576 AND call_label IN ('first_filing', 'retry');


-- =============================================================================
-- STEP 5 (after approving in Discord). The Discord record.
-- =============================================================================
-- Snowflake can't see Discord, so this step is manual. Take one screenshot of
-- the TechCreator Bot DM that shows:
--   - "Submitted", the attempt number, the file list and size
--   - "Notes from your agent", including your approval note
-- Then:
--   - right-click the message -> Copy Message Link, and keep the link with the
--     screenshot
--   - put the STEP 2 packet_hash next to it, e.g. in EVIDENCE.md:
--     "discord.png approves attempt #N; packet HASH() = <value>, same as TEST 2"


-- =============================================================================
-- STEP 6 (optional). Observability rows, joined to your receipts.
-- =============================================================================
-- Snowflake's own record of each call. start_timestamp is already UTC
-- (TIMESTAMP_NTZ), so don't convert it again.
-- The join adds the agent-relayed response saved in STEP 3.
WITH mcp_calls AS (
    SELECT e.start_timestamp                                                                   AS start_utc,
           e.trace:trace_id::VARCHAR                                                           AS trace_id,
           e.record_attributes:"snow.ai.observability.agent.tool.server_mcp.name"::VARCHAR     AS tool,
           e.record_attributes:"snow.ai.observability.agent.tool.server_mcp.status"::VARCHAR   AS status,
           e.record_attributes:"snow.ai.observability.agent.tool.server_mcp.request_id"::VARCHAR AS request_id
    FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
            'BOOTCAMP', 'ATP524_PRIVATE', 'BLOGGING_WRITER_AGENT_FOR_ANNA', 'CORTEX AGENT')) e
    WHERE e.record_type = 'SPAN'
      AND e.record:name::VARCHAR ILIKE 'ServerMCPTool%'
      AND tool ILIKE '%submit_homework'
)
SELECT c.start_utc, c.trace_id, c.tool, c.status, c.request_id,
       r.call_label, r.packet_hash,
       r.raw_response:outcome::VARCHAR AS relayed_outcome,
       r.raw_response:attempt::VARCHAR AS relayed_attempt
FROM mcp_calls c
LEFT JOIN BOOTCAMP.ATP524_PRIVATE.HW_SUBMISSION_RECEIPTS r
       ON r.logged_at BETWEEN c.start_utc AND DATEADD('minute', 5, c.start_utc)   -- receipt saved right after the call
ORDER BY c.start_utc;
-- Screenshot the first few rows with their column headers. That is the
-- "optional observability rows" item.
