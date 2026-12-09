-- Replace COURSE_WAREHOUSE and every ATP524 before running.
-- Keep COURSE_TOOL_DEMO as the target, or replace it with your lab agent's name.
USE ROLE AI_AGENTS_ATP524;
USE SECONDARY ROLES ALL_USERS_ROLE;
USE WAREHOUSE compute_wh;
USE DATABASE BOOTCAMP;
USE SCHEMA ATP524_PRIVATE; --also did it for ATP524

CREATE TABLE IF NOT EXISTS COURSE_AGENT_SPAN_LOG (
    agent_name VARCHAR NOT NULL,
    trace_id VARCHAR NOT NULL,
    span_id VARCHAR NOT NULL,
    span_name VARCHAR,
    started_at_utc TIMESTAMP_NTZ,
    finished_at_utc TIMESTAMP_NTZ,
    logged_at TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP()
);

-- Capture every observed span rather than dropping unfamiliar tool span names.
-- No prompt text, tool arguments, tool results, or raw event payloads are copied.
-- TODO: 'BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA
-- Also did it for BOOTCAMP.ATP524.BLOGGING_AGENT_ATP
CREATE OR REPLACE PROCEDURE LOG_COURSE_AGENT_TOOL_CALLS(TARGET_TRACE_ID VARCHAR)
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    rows_inserted NUMBER;
BEGIN
    IF (TARGET_TRACE_ID IS NULL OR TRIM(TARGET_TRACE_ID) = '') THEN
        RETURN OBJECT_CONSTRUCT('status', 'invalid_input', 'message',
            'Provide the exact trace ID of a completed lab turn.');
    END IF;

    MERGE INTO BOOTCAMP.ATP524_PRIVATE.COURSE_AGENT_SPAN_LOG AS dst
    USING (
        SELECT 'BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA' AS agent_name,
               e.trace:trace_id::VARCHAR AS trace_id,
               e.trace:span_id::VARCHAR AS span_id,
               e.record:name::VARCHAR AS span_name,
               e.start_timestamp AS started_at_utc,
               e.timestamp AS finished_at_utc
        FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
            'BOOTCAMP', 'ATP524_PRIVATE', 'BLOGGING_AGENT_FOR_ANNA', 'CORTEX AGENT'
        )) AS e
        WHERE e.record_type = 'SPAN'
          AND e.trace:trace_id::VARCHAR = TRIM(:TARGET_TRACE_ID)
          AND e.trace:span_id::VARCHAR IS NOT NULL
        QUALIFY ROW_NUMBER() OVER (
            PARTITION BY e.trace:span_id::VARCHAR
            ORDER BY e.timestamp DESC
        ) = 1
    ) AS src
    ON dst.agent_name = src.agent_name
       AND dst.trace_id = src.trace_id AND dst.span_id = src.span_id
    WHEN NOT MATCHED THEN INSERT (
        agent_name, trace_id, span_id, span_name, started_at_utc, finished_at_utc
    ) VALUES (
        src.agent_name, src.trace_id, src.span_id, src.span_name,
        src.started_at_utc, src.finished_at_utc
    );

    rows_inserted := SQLROWCOUNT;
    RETURN OBJECT_CONSTRUCT('status', IFF(rows_inserted > 0, 'logged', 'no_new_spans'),
        'trace_id', TRIM(TARGET_TRACE_ID), 'spans_inserted', rows_inserted);
END;
$$;

-- List all visible traces for one agent. You can run this SELECT by itself;
-- there is no need to create the table or procedure to discover trace IDs.
-- Change COURSE_TOOL_DEMO to COURSE_FACT_CHECKER to inspect the main agent.
-- span_count includes planning and other spans; it is not a tool-call count.
SELECT
    e.trace:trace_id::VARCHAR AS trace_id,
    MIN(e.start_timestamp) AS started_at_utc,
    MAX(e.timestamp) AS finished_at_utc,
    COUNT(*) AS span_count
FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
    'BOOTCAMP', 'ATP524_PRIVATE', 'BLOGGING_AGENT_FOR_ANNA', 'CORTEX AGENT'
)) AS e
WHERE e.record_type = 'SPAN'
  AND e.trace:trace_id::VARCHAR IS NOT NULL
GROUP BY 1
ORDER BY finished_at_utc DESC;

-- Substitute an observed trace ID. A sequential repeat should insert zero rows
-- unless more spans have appeared for the same trace since the first call.
-- CALL LOG_COURSE_AGENT_TOOL_CALLS('<trace_id>');
CALL LOG_COURSE_AGENT_TOOL_CALLS('01c8caaad37f9806d58f69e9b26777cc'); --ATP524 BLOGGING_AGENT_ATP
CALL LOG_COURSE_AGENT_TOOL_CALLS('8a826c4b2fcccd90d0e0633f8c1deacc'); --ATP_PRIVATE BLOGGING_AGENT_FOR_ATP


-- This is a span timeline, not a count of tool calls. Cross-check tool spans
-- against Observability before using the log to score routing.
SELECT span_name, span_id, started_at_utc, finished_at_utc
FROM COURSE_AGENT_SPAN_LOG
--WHERE trace_id = '01c8caaad37f9806d58f69e9b26777cc' --ATP524 BLOGGING_AGENT_ATP
WHERE trace_id = '8a826c4b2fcccd90d0e0633f8c1deacc' --ATP_PRIVATE BLOGGING_AGENT_FOR_ATP
ORDER BY started_at_utc, finished_at_utc, span_id;

