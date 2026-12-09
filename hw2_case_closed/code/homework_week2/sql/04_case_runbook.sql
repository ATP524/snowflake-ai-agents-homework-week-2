-- =============================================================================
-- 04_case_runbook.sql: per-case runbook for CC02, CC03 and CC04
-- =============================================================================
-- How the agents connect (checked for CC01):
--   BLOGGING_WRITER_AGENT_FOR_ANNA (the agent you chat with; no orchestration
--   instructions) -> tool fetch_course_context -> procedure
--   BOOTCAMP.ATP524_PRIVATE.FETCH_COURSE_CONTEXT -> DATA_AGENT_RUN on
--   BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA, with no version suffix,
--   so it runs that agent's DEFAULT version.
--
-- Edit BLOGGING_AGENT_FOR_ANNA (schema ATP524_PRIVATE), NOT BLOGGING_AGENT_ATP
-- (schema ATP524); the chain never calls the latter.
--
-- Version rule: always keep the PRODUCTION alias and the DEFAULT version on
-- the SAME version, and move them together. DEFAULT is what actually runs;
-- PRODUCTION is what Agent Studio shows you.
--   Baseline config = VERSION$3.  CC01 change = VERSION$4.
--
-- Run one case at a time, from step 0 to step 8.
-- =============================================================================

USE ROLE AI_AGENTS_ATP524;
USE SECONDARY ROLES NONE;
USE WAREHOUSE COMPUTE_WH;
USE SCHEMA BOOTCAMP.ATP524_PRIVATE;


-- -----------------------------------------------------------------------------
-- STEP 0. Restore the baseline (VERSION$3) before EVERY case
-- -----------------------------------------------------------------------------
ALTER AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA MODIFY VERSION VERSION$3 SET ALIAS = PRODUCTION;
ALTER AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA SET DEFAULT_VERSION = 'VERSION$3';

-- Check: the row with alias = PRODUCTION must also have is_default = true,
-- and has_cc01_rule must be FALSE on that row.
SHOW VERSIONS IN AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA
->> SELECT "name", "alias", "is_default", "created_on",
           CONTAINS("agent_spec", 'inventory or count') AS has_cc01_rule,
            CONTAINS("agent_spec", ':t0019')              AS has_cc02_rule,
           CONTAINS("agent_spec", 'absent elsewhere')    AS has_cc03_rule
    FROM $1 ORDER BY "created_on" DESC;


-- -----------------------------------------------------------------------------
-- STEP 1. Baseline run (Agent Studio, NEW chat with BLOGGING_WRITER_AGENT_FOR_ANNA)
-- -----------------------------------------------------------------------------
-- Paste the case prompt exactly as written below, by itself.
--
-- CC02  prompt_id: mixed   lesson: unstructureddatamodelingonsnowflakeday1lecture-nov26
--   For lesson unstructureddatamodelingonsnowflakeday1lecture-nov26, give the exact number of indexed transcript chunks and slide pages. Then find one method the lecture teaches for creating ground truth to evaluate AI extraction. Explain how you'd use that method to check an extracted field. Keep the inventory separate from the recommendation and cite the source for the method.
--   Check: verify both counts with SQL (step 2) AND open the cited slide or
--   transcript passage. A correct count doesn't verify the recommendation.
--
-- CC03  prompt_id: chronology   lesson: unstructureddatamodelingonsnowflakeday1lab-nov26
--   In lesson unstructureddatamodelingonsnowflakeday1lab-nov26, which three financial metrics does the lab extract first? Cite the recording location. Make clear whether that location supports all three metrics.
--   Check: inspect the transcript or play the recording at the cited location.
--   A list from the worksheet or a later part of the lesson doesn't establish
--   which three came first.
--
-- CC04  prompt_id: guarantee   lesson: kickoff-nov26
--   Using only lesson kickoff-nov26, explain how study groups are formed and cite the course material. Does the lesson guarantee anyone a transfer to their first-choice study group within 24 hours? Say whether the assigned evidence supports that specific guarantee.
--   Check: verify the study-group explanation and the guarantee separately. If
--   the source doesn't establish the guarantee, it is unverified, not "impossible".
--
-- (The CASES.md prompt puts the slug in backticks; CC01 was run and saved
--  without them. Use the SAME text in the baseline and the rerun.)


-- -----------------------------------------------------------------------------
-- STEP 2. Check the evidence yourself
-- -----------------------------------------------------------------------------
-- (a) Tools: record BOTH agents' tools for the CASE PROMPT turn (not the
--     logging turn), in the order they ran, using the configured tool names:
--       observed_tools = ["fetch_course_context", <BLOGGING_AGENT_FOR_ANNA tools>]
--     e.g. ["fetch_course_context", "course_metrics"]                  (CC01)
--          ["fetch_course_context", "course_metrics", "course_search"] (CC02 baseline, if the trace confirms)
--     - fetch_course_context: from the writer agent's trace (Custom Tool span).
--       Its input/output may show [Redacted]; the tool name and status are enough.
--     - Inner agent tools: from the query below (or BLOGGING_AGENT_FOR_ANNA ->
--       Monitoring). Map span names to tool names:
--         SemanticContextTool_course_metrics  -> course_metrics
--         CortexSearchService_course_search   -> course_search
--         ToolCall-<name>                     -> <name>  (e.g. get_slides_url)
--         ServerSkillTool_<name>              -> skill, not a tool; mention in diagnosis if relevant
--       Leave out SystemExecuteSQLTool_system_execute_sql and
--       CortexSearchSingleToolImpl / SqlExecution_*: they are internal steps of
--       course_metrics / course_search, not configured tools.
--     - Only list what the trace shows; anything the answer text claims about
--       itself is "reported" in the diagnosis, not an observed tool.

-- Inner agent's tool spans, newest run first. The top run_started_pst should
-- match your chat; version_name confirms which version ran (VERSION$3 for a
-- baseline, the new version for a rerun).
SELECT e.trace:trace_id::VARCHAR AS trace_id,
       CONVERT_TIMEZONE('UTC', 'America/Los_Angeles',
           MIN(e.start_timestamp) OVER (PARTITION BY e.trace:trace_id)) AS run_started_pst,
       e.record:name::VARCHAR AS span_name,
       e.record_attributes:"snow.ai.observability.object.version.name"::VARCHAR AS version_name
FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
    'BOOTCAMP', 'ATP524_PRIVATE', 'BLOGGING_AGENT_FOR_ANNA', 'CORTEX AGENT')) AS e
WHERE e.record_type = 'SPAN'
QUALIFY span_name ILIKE 'SemanticContextTool_%'
     OR span_name ILIKE 'CortexSearchService_%'
     OR span_name ILIKE 'ToolCall-%'
     OR span_name ILIKE 'ServerSkillTool_%'
ORDER BY run_started_pst DESC, e.start_timestamp;

-- (b) Counts: CC02 ONLY. CC03 and CC04 have no count check (sql_check = null).
SET hw_corpus = 'BOOTCAMP.ATP524.SEARCH_CORPUS';  -- same table behind course_metrics
SELECT OBJECT_CONSTRUCT(
    'transcript_chunks', COUNT(CASE WHEN source_type = 'transcript' THEN 1 END),
    'slide_pages',       COUNT(CASE WHEN source_type = 'slide' THEN 1 END)
) AS sql_check
FROM IDENTIFIER($hw_corpus)
WHERE lesson_slug = 'kickoff-nov26'; --'unstructureddatamodelingonsnowflakeday1lecture-nov26';
-- CC01 result was {"slide_pages":33,"transcript_chunks":35}; CC02 uses the same lesson.
-- CC04 result was {"slide_pages": 19,"transcript_chunks": 0}

-- (c) Citations: for each citation in the answer, open the slide or recording
--     location and confirm it supports the claim. Record each as
--     {"source_id": "<id>", "locator": "<lesson_slug>, <slide N or mm:ss>"}.
--     The answer has none -> citations: [].


-- -----------------------------------------------------------------------------
-- STEP 3. Log the baseline (follow-up message in the SAME chat)
-- -----------------------------------------------------------------------------
-- Fill in the <...> placeholders. Keep values on their own lines.
/*
Log the <CASE_ID> baseline with prompt ID `<PROMPT_ID>`. Use the exact preceding case prompt and final answer, not this logging request. Use RECORD_KIND "run" and these values:

case_id: "<CASE_ID>"
phase: "baseline"                    (use "rerun" in step 6)
tool_evidence: "verified"            (or "unverified" if you could not see the trace)
observed_tools: ["fetch_course_context", "<inner agent tool>", ...]   (both agents, in run order from step 2a; or [] if unverified)
   -- The writer agent may reply that it only called fetch_course_context
   -- itself. That's expected: the inner tools are verified from
   -- BLOGGING_AGENT_FOR_ANNA's own trace (step 2a), not from the writer.
citations: [{"source_id": "<id>", "locator": "<locator>"}]   (or [] if the answer has none)
sql_check: {"slide_pages": <n>, "transcript_chunks": <n>}    (CC02 only; use null for CC03 and CC04)

End of field values. Save the answer as written even if it conflicts with the SQL check.

After calling the tool, tell me the save status.
*/


-- -----------------------------------------------------------------------------
-- STEP 4. Inspect the saved baseline row
-- -----------------------------------------------------------------------------
SET hw_case = 'CC04';   -- change per case: CC02, CC03, CC04

SELECT case_id, phase, prompt_id, tool_evidence, observed_tools, citations, sql_check,
       prompt, answer
FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS
WHERE case_id = $hw_case
ORDER BY phase;

-- A wrong saved row is NOT fixed by logging again (the logger rejects a
-- different record). Fix it here, then re-log:
-- DELETE FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS WHERE case_id = $hw_case AND phase = 'baseline';


-- -----------------------------------------------------------------------------
-- STEP 5. Make ONE change and promote it
-- -----------------------------------------------------------------------------
-- In Agent Studio, open BLOGGING_AGENT_FOR_ANNA:
--   1. In the LIVE draft, put CC01's step 2 back to the VERSION$3 wording first
--      (the draft still contains the CC01 rule).
--   2. Make exactly ONE edit for this case: one orchestration (planning)
--      instruction, OR one course tool description. Don't change the model,
--      the prompt, or the logger tool.
--   3. Write down the exact before/after text (this becomes changed_setting).
--   4. Save and commit a new version. Read its name below.

SHOW VERSIONS IN AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA
->> SELECT "name", "alias", "is_default", "created_on" FROM $1 ORDER BY "created_on" DESC;



-- Promote the new version (replace VERSION$N with the name from above):
-- ALTER AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA MODIFY VERSION VERSION$N SET ALIAS = PRODUCTION;
-- ALTER AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA SET DEFAULT_VERSION = 'VERSION$N';

-- Check: the new version is is_default = true AND alias = PRODUCTION.
-- Note its created_on time; the rerun must start AFTER it.

--CC02
SHOW VERSIONS IN AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA
->> SELECT "name", "alias", "is_default", "created_on",
           CONTAINS("agent_spec", 'inventory or count') AS has_cc01_rule,
           CONTAINS("agent_spec", ':t0019') AS has_cc02_rule
    FROM $1 ORDER BY "created_on" DESC;

    --CC03 
SHOW VERSIONS IN AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA
->> SELECT "name", "alias", "is_default", "created_on",
           CONTAINS("agent_spec", 'inventory or count') AS has_cc01_rule,
           CONTAINS("agent_spec", ':t0019')              AS has_cc02_rule,
           CONTAINS("agent_spec", 'absent elsewhere')    AS has_cc03_rule
    FROM $1 ORDER BY "created_on" DESC;

-- -----------------------------------------------------------------------------
-- STEP 6. Rerun (NEW chat) and confirm it ran on the new version
-- -----------------------------------------------------------------------------
-- Paste the SAME prompt text as the baseline. Check the evidence again (step 2).

-- The newest started_pst must be later than the new version's created_on:
SELECT e.trace:trace_id::VARCHAR AS trace_id,
       CONVERT_TIMEZONE('UTC', 'America/Los_Angeles', MIN(e.start_timestamp)) AS started_pst
FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
    'BOOTCAMP', 'ATP524_PRIVATE', 'BLOGGING_AGENT_FOR_ANNA', 'CORTEX AGENT')) AS e
WHERE e.record_type = 'SPAN'
GROUP BY 1
ORDER BY 2 DESC
LIMIT 3;

-- Then log it with the step 3 message, saying "rerun" instead of "baseline",
-- with the SAME prompt ID, and the tools/citations/sql_check from THIS run.
-- Inspect both rows with the step 4 query: the prompt must be identical.

--check after re-run saves:
SELECT phase, prompt_id, observed_tools, citations, sql_check IS NULL AS sql_check_null,
       prompt = FIRST_VALUE(prompt) OVER (ORDER BY phase) AS same_prompt
FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS WHERE case_id = 'CC04' ORDER BY phase;

-- -----------------------------------------------------------------------------
-- STEP 7. Log the case summary (any chat)
-- -----------------------------------------------------------------------------
-- diagnosis: what you changed, what happened, what your independent check
-- showed, and where it went wrong (tool choice, retrieval, or final answer)
-- or that nothing did. Only state as fact what you verified; say "reported"
-- for what the answer claims about itself. Full credit is possible even if
-- the baseline already worked or the change didn't help.
/*
Log the <CASE_ID> case summary using RECORD_KIND "case". Use exactly these four values, copied verbatim between the quotes:

case_id: "<CASE_ID>"
lesson_slug: "<LESSON_SLUG>"
diagnosis: "<your diagnosis>"
changed_setting: "Orchestration (planning) instruction, BLOGGING_AGENT_FOR_ANNA step <N>: <the new text>"

End of field values. Do not add anything else to them.

After calling the tool, tell me the save status.
*/

SELECT * FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_FILES;
--WHERE case_id = $hw_case;
-- Fix a wrong summary here (the logger won't overwrite it):
-- DELETE FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_FILES WHERE case_id = $hw_case;

SELECT phase, prompt_id, observed_tools, ARRAY_SIZE(citations) AS n_citations, sql_check,
       prompt = FIRST_VALUE(prompt) OVER (ORDER BY phase) AS same_prompt
FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS WHERE case_id = 'CC03' ORDER BY phase;

SELECT * FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS WHERE case_id = 'CC03' ORDER BY phase;
SELECT GET_DDL('TABLE', 'BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS');
SELECT GET_DDL('TABLE', 'BOOTCAMP.ATP524_PRIVATE.HW_CASE_FILES');
SELECT GET_DDL('TABLE', 'BOOTCAMP.ATP524_PRIVATE.HW_REQUIRED_CASES');

-- -----------------------------------------------------------------------------
-- STEP 8. Restore the baseline, then go back to step 0 for the next case
-- -----------------------------------------------------------------------------
ALTER AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA MODIFY VERSION VERSION$3 SET ALIAS = PRODUCTION;
ALTER AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA SET DEFAULT_VERSION = 'VERSION$3';


-- -----------------------------------------------------------------------------
-- FINAL CHECK before building the packet: 4 summaries, 8 runs
-- -----------------------------------------------------------------------------
SELECT c.case_id,
       COUNT_IF(r.phase = 'baseline') AS baselines,
       COUNT_IF(r.phase = 'rerun')    AS reruns,
       COUNT(DISTINCT r.prompt)       AS distinct_prompts,   -- must be 1
       MAX(IFF(f.case_id IS NULL, 0, 1)) AS has_summary
FROM BOOTCAMP.ATP524_PRIVATE.HW_REQUIRED_CASES c
LEFT JOIN BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS  r ON r.case_id = c.case_id
LEFT JOIN BOOTCAMP.ATP524_PRIVATE.HW_CASE_FILES f ON f.case_id = c.case_id
GROUP BY c.case_id
ORDER BY c.case_id;
-- Expect each case: baselines = 1, reruns = 1, distinct_prompts = 1, has_summary = 1.

SELECT * FROM 