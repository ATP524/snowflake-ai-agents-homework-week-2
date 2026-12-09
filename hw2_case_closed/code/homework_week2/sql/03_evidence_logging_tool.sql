USE ROLE AI_AGENTS_ATP524;
USE SECONDARY ROLES NONE;
USE WAREHOUSE compute_wh;
USE DATABASE bootcamp;
USE SCHEMA BOOTCAMP.ATP524_PRIVATE;

-- LOG_HOMEWORK_EVIDENCE: saves one reviewed homework run or case summary.
-- Security model:
--   * EXECUTE AS CALLER: runs with your role's privileges, nothing more.
--   * Table names are hard-coded; agent input is only ever used as bound values (:var).
--   * Everything is validated before the single guarded INSERT, so a rejected call
--     never changes a table, and an existing row is never overwritten.
-- Why EVIDENCE_JSON is text, not a JSON type: agent tools pass arguments as plain values. The procedure turns the text into a real JSON object with TRY_PARSE_JSON(EVIDENCE_JSON) and stores the result in v.

CREATE OR REPLACE PROCEDURE BOOTCAMP.ATP524_PRIVATE.LOG_HOMEWORK_EVIDENCE(RECORD_KIND VARCHAR, EVIDENCE_JSON VARCHAR)
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    v               VARIANT;   -- parsed EVIDENCE_JSON
    case_id         VARCHAR;
    prompt_id       VARCHAR;
    phase           VARCHAR;
    prompt          VARCHAR;
    answer          VARCHAR;
    tool_evidence   VARCHAR;
    observed_tools  VARIANT;
    citations       VARIANT;
    sql_check       VARIANT;
    lesson_slug     VARCHAR;
    diagnosis       VARCHAR;
    changed_setting VARCHAR;
    n               INTEGER DEFAULT 0;
    same_n          INTEGER DEFAULT 0;
    bad_n           INTEGER DEFAULT 0;
BEGIN
    -- 1. Record kind and JSON shape ------------------------------------------
    IF (RECORD_KIND IS NULL OR RECORD_KIND NOT IN ('run', 'case')) THEN
        RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason', 'RECORD_KIND must be run or case');
    END IF;

    v := TRY_PARSE_JSON(EVIDENCE_JSON);   -- NULL (not an error) on malformed JSON
    IF (v IS NULL OR TYPEOF(v) <> 'OBJECT') THEN
        RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason', 'EVIDENCE_JSON must be one JSON object');
    END IF;

    -- 2. Exact field set: no missing and no unexpected keys --------------------
    IF (RECORD_KIND = 'run') THEN
        IF (ARRAY_SORT(OBJECT_KEYS(v)) <> ARRAY_SORT(ARRAY_CONSTRUCT(
                'case_id', 'prompt_id', 'phase', 'prompt', 'answer', 'tool_evidence',
                'observed_tools', 'citations', 'sql_check'))) THEN
            RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason',
                'run fields must be exactly: case_id, prompt_id, phase, prompt, answer, tool_evidence, observed_tools, citations, sql_check');
        END IF;
    ELSE
        IF (ARRAY_SORT(OBJECT_KEYS(v)) <> ARRAY_SORT(ARRAY_CONSTRUCT(
                'case_id', 'lesson_slug', 'diagnosis', 'changed_setting'))) THEN
            RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason',
                'case fields must be exactly: case_id, lesson_slug, diagnosis, changed_setting');
        END IF;
    END IF;

    -- 3. Known case (allow-list is HW_REQUIRED_CASES, not HW_CASE_FILES) -------
    IF (NOT IS_VARCHAR(v:case_id)) THEN
        RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason', 'case_id must be a string');
    END IF;
    case_id := v:case_id::VARCHAR;

    SELECT COUNT(*) INTO :n
    FROM BOOTCAMP.ATP524_PRIVATE.HW_REQUIRED_CASES
    WHERE case_id = :case_id;
    IF (n = 0) THEN
        RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason', 'unknown case_id', 'case_id', case_id);
    END IF;

    -- =========================================================================
    -- RUN records -> HW_CASE_RUNS, keyed by (case_id, phase)
    -- =========================================================================
    IF (RECORD_KIND = 'run') THEN
        -- Type-check before casting: ::VARCHAR would silently turn 5 into '5'.
        IF (NOT (IS_VARCHAR(v:prompt_id) AND IS_VARCHAR(v:phase) AND IS_VARCHAR(v:prompt)
                 AND IS_VARCHAR(v:answer) AND IS_VARCHAR(v:tool_evidence))) THEN
            RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason',
                'prompt_id, phase, prompt, answer and tool_evidence must be strings');
        END IF;
        prompt_id        := v:prompt_id::VARCHAR;
        phase         := v:phase::VARCHAR;
        prompt := v:prompt::VARCHAR;      -- stored verbatim, never trimmed
        answer := v:answer::VARCHAR;
        tool_evidence       := v:tool_evidence::VARCHAR;

        IF (TRIM(prompt_id) = '' OR TRIM(prompt) = '' OR TRIM(answer) = '') THEN
            RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason', 'prompt_id, prompt and answer must not be empty');
        END IF;
        IF (phase NOT IN ('baseline', 'rerun')) THEN
            RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason', 'phase must be baseline or rerun');
        END IF;
        IF (tool_evidence NOT IN ('verified', 'unverified')) THEN
            RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason', 'tool_evidence must be verified or unverified');
        END IF;

        -- observed_tools: array of strings (empty array is allowed)
        IF (NOT IS_ARRAY(v:observed_tools)) THEN
            RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason', 'observed_tools must be an array');
        END IF;
        observed_tools := v:observed_tools;
        SELECT COUNT_IF(TYPEOF(f.value) <> 'VARCHAR') INTO :bad_n
        FROM TABLE(FLATTEN(input => :observed_tools)) f;
        IF (bad_n > 0) THEN
            RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason', 'observed_tools must contain only tool-name strings');
        END IF;

        -- citations: array of {source_id, locator} string objects (empty allowed)
        IF (NOT IS_ARRAY(v:citations)) THEN
            RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason', 'citations must be an array');
        END IF;
        citations := v:citations;
        SELECT COUNT_IF(NOT COALESCE(
                   IS_OBJECT(f.value)
                   AND ARRAY_SORT(OBJECT_KEYS(f.value)) = ARRAY_CONSTRUCT('locator', 'source_id')
                   AND IS_VARCHAR(f.value:source_id)
                   AND IS_VARCHAR(f.value:locator), FALSE)) INTO :bad_n
        FROM TABLE(FLATTEN(input => :citations)) f;
        IF (bad_n > 0) THEN
            RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason',
                'each citation must be an object with exactly source_id and locator strings');
        END IF;

        -- sql_check: object of nonnegative integers for CC01/CC02, JSON null otherwise
        IF (case_id IN ('CC01', 'CC02')) THEN
            sql_check := v:sql_check;
            IF (NOT COALESCE(
                    IS_OBJECT(sql_check)
                    AND ARRAY_SORT(OBJECT_KEYS(sql_check)) = ARRAY_CONSTRUCT('slide_pages', 'transcript_chunks')
                    AND TYPEOF(sql_check:transcript_chunks) = 'INTEGER'
                    AND TYPEOF(sql_check:slide_pages) = 'INTEGER'
                    AND sql_check:transcript_chunks::INTEGER >= 0
                    AND sql_check:slide_pages::INTEGER >= 0, FALSE)) THEN
                RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason',
                    'sql_check must be {transcript_chunks, slide_pages} with nonnegative integers for ' || case_id);
            END IF;
        ELSE
            -- A JSON null is a VARIANT 'NULL_VALUE', not SQL NULL; store it as SQL NULL.
            IF (TYPEOF(v:sql_check) <> 'NULL_VALUE') THEN
                RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason', 'sql_check must be JSON null for ' || case_id);
            END IF;
            sql_check := NULL;
        END IF;

        -- The other phase, if already saved, must use the same prompt_id and prompt
        SELECT COUNT_IF(prompt_id <> :prompt_id OR prompt <> :prompt) INTO :bad_n
        FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS
        WHERE case_id = :case_id AND phase <> :phase;
        IF (bad_n > 0) THEN
            RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason',
                'prompt_id and prompt must match the other saved phase', 'case_id', case_id, 'phase', phase);
        END IF;

        -- Idempotency: compare parsed values with any row already saved for the key
        SELECT COUNT(*),
               COUNT_IF(prompt_id = :prompt_id AND prompt = :prompt AND answer = :answer
                        AND tool_evidence = :tool_evidence
                        AND observed_tools = :observed_tools::ARRAY
                        AND citations = :citations::ARRAY
                        AND EQUAL_NULL(sql_check, :sql_check::OBJECT))
          INTO :n, :same_n
        FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS
        WHERE case_id = :case_id AND phase = :phase;

        IF (n > 0) THEN
            IF (same_n > 0) THEN
                RETURN OBJECT_CONSTRUCT('status', 'already_saved', 'case_id', case_id, 'phase', phase);
            END IF;
            RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason',
                'a different record is already saved for this case and phase; fix it manually in Snowsight',
                'case_id', case_id, 'phase', phase);
        END IF;

        -- INSERT ... SELECT (not VALUES) so the ARRAY/OBJECT casts are allowed;
        -- NOT EXISTS guards against a double insert of the same key.
        INSERT INTO BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS
            (case_id, prompt_id, phase, prompt, answer, tool_evidence, observed_tools, citations, sql_check)
        SELECT :case_id, :prompt_id, :phase, :prompt, :answer, :tool_evidence, :observed_tools::ARRAY, :citations::ARRAY, :sql_check::OBJECT
        WHERE NOT EXISTS (
            SELECT 1 FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS
            WHERE case_id = :case_id AND phase = :phase);

        IF (SQLROWCOUNT = 0) THEN
            RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason', 'row was saved concurrently; inspect it', 'case_id', case_id, 'phase', phase);
        END IF;
        RETURN OBJECT_CONSTRUCT('status', 'saved', 'case_id', case_id, 'phase', phase);
    END IF;

    -- =========================================================================
    -- CASE records -> HW_CASE_FILES, keyed by case_id
    -- =========================================================================
    IF (NOT (IS_VARCHAR(v:lesson_slug) AND IS_VARCHAR(v:diagnosis) AND IS_VARCHAR(v:changed_setting))) THEN
        RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason',
            'lesson_slug, diagnosis and changed_setting must be strings');
    END IF;
    lesson_slug := v:lesson_slug::VARCHAR;
    diagnosis := v:diagnosis::VARCHAR;
    changed_setting  := v:changed_setting::VARCHAR;

    IF (TRIM(diagnosis) = '' OR TRIM(changed_setting) = '') THEN
        RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason', 'diagnosis and changed_setting must not be empty');
    END IF;

    SELECT COUNT(*) INTO :n
    FROM BOOTCAMP.ATP524_PRIVATE.HW_REQUIRED_CASES
    WHERE case_id = :case_id AND lesson_slug = :lesson_slug;
    IF (n = 0) THEN
        RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason', 'lesson_slug does not match the required case', 'case_id', case_id);
    END IF;

    SELECT COUNT(*),
           COUNT_IF(lesson_slug = :lesson_slug AND diagnosis = :diagnosis AND changed_setting = :changed_setting)
      INTO :n, :same_n
    FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_FILES
    WHERE case_id = :case_id;

    IF (n > 0) THEN
        IF (same_n > 0) THEN
            RETURN OBJECT_CONSTRUCT('status', 'already_saved', 'case_id', case_id);
        END IF;
        RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason',
            'a different case summary is already saved; fix it manually in Snowsight', 'case_id', case_id);
    END IF;

    INSERT INTO BOOTCAMP.ATP524_PRIVATE.HW_CASE_FILES (case_id, lesson_slug, diagnosis, changed_setting)
    SELECT :case_id, :lesson_slug, :diagnosis, :changed_setting
    WHERE NOT EXISTS (
        SELECT 1 FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_FILES WHERE case_id = :case_id);

    IF (SQLROWCOUNT = 0) THEN
        RETURN OBJECT_CONSTRUCT('status', 'rejected', 'reason', 'row was saved concurrently; inspect it', 'case_id', case_id);
    END IF;
    RETURN OBJECT_CONSTRUCT('status', 'saved', 'case_id', case_id);
END;
$$;

-----------------------------------------------------------------------------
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
    'BOOTCAMP', 'ATP524_PRIVATE', 'BLOGGING_WRITER_AGENT_FOR_ANNA', 'CORTEX AGENT'
)) AS e
WHERE e.record_type = 'SPAN'
  AND e.trace:trace_id::VARCHAR IS NOT NULL
GROUP BY 1
ORDER BY finished_at_utc DESC;

-- Substitute an observed trace ID. A sequential repeat should insert zero rows
-- unless more spans have appeared for the same trace since the first call.
-- CALL LOG_COURSE_AGENT_TOOL_CALLS('<trace_id>');
-- (trace-ID call removed: LOG_HOMEWORK_EVIDENCE takes (RECORD_KIND, EVIDENCE_JSON), not a trace ID)
/* copy of question to Agent in chat:
Log the CC01 baseline with prompt ID count. Use the exact preceding case prompt and final answer, not this logging request. Tool use was unverified; use an empty observed-tools list. Use the SQL_CHECK object I'm pasting below. Save the answer as written even if it conflicts with the SQL check. Tell me the save status. SQL_CHECK object: { "slide_pages": 33, "transcript_chunks": 35 }
*/

-- (trace-ID call removed; see above)
/* copy of question to Agent in chat:
For lesson unstructureddatamodelingonsnowflakeday1lecture-nov26, how many indexed transcript chunks and slide pages are in the course corpus? Give separate exact counts and say what each number counts.
*/

-- This is a span timeline, not a count of tool calls. Cross-check tool spans
-- against Observability before using the log to score routing.
SELECT span_name, span_id, started_at_utc, finished_at_utc
FROM COURSE_AGENT_SPAN_LOG
--WHERE trace_id = 'a06022e752c93629ac445301cdba0ca4' --ATP524 BLOGGING_AGENT_ATP
WHERE trace_id = '89021baf1c14becf0d1b8619baa4ae9b' --ATP_PRIVATE BLOGGING_AGENT_FOR_ATP
ORDER BY started_at_utc, finished_at_utc, span_id;


SELECT e.record:name::VARCHAR AS span_name,
       e.record_attributes        AS attrs
FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
    'BOOTCAMP','ATP524_PRIVATE','BLOGGING_WRITER_AGENT_FOR_ANNA','CORTEX AGENT')) e
WHERE e.record_type = 'SPAN'
  AND e.trace:trace_id::VARCHAR = '<trace_id>'
ORDER BY e.start_timestamp;



--TESTING calling the procedure
--find in custom tool traces 
/*
evidence_json: "{\"case_id\":\"CC01\",\"prompt_id\":\"count\",\"phase\":\"baseline\",\"prompt\":\"For lesson unstructureddatamodelingonsnowflakeday1lecture-nov26, how many indexed transcript chunks and slide pages are in the course corpus? Give separate exact counts and say what each number counts.\",\"answer\":\"For lesson **unstructureddatamodelingonsnowflakeday1lecture-nov26**, the course corpus has:\\n\\n- **35 transcript chunks.** These are the indexed pieces of the lecture transcript. Each one is a separate passage of the spoken lecture text.\\n- **33 slide pages.** These are the indexed pages from the lecture's slide deck. Each one is a single slide page.\\n\\nThese are exact counts from the course search corpus table, not estimates. I filtered it to this lesson and counted the rows for each source type.\",\"tool_evidence\":\"unverified\",\"observed_tools\":[],\"citations\":[],\"sql_check\":{\"transcript_chunks\":35,\"slide_pages\":33}}"
record_kind: "run"
*/

CALL LOG_HOMEWORK_EVIDENCE('run', $${"case_id":"CC01","prompt_id":"count","phase":"baseline","prompt":"For lesson unstructureddatamodelingonsnowflakeday1lecture-nov26, how many indexed transcript chunks and slide pages are in the course corpus? Give separate exact counts and say what each number counts.","answer":"For lesson **unstructureddatamodelingonsnowflakeday1lecture-nov26**, the course corpus has:\n\n- **35 transcript chunks.** These are the indexed pieces of the lecture transcript. Each one is a separate passage of the spoken lecture text.\n- **33 slide pages.** These are the indexed pages from the lecture's slide deck. Each one is a single slide page.\n\nThese are exact counts from the course search corpus table, not estimates. I filtered it to this lesson and counted the rows for each source type.","tool_evidence":"unverified","observed_tools":[],"citations":[],"sql_check":{"transcript_chunks":35,"slide_pages":33}}$$);
--OUTPUT:
/*
{
  "case_id": "CC01",
  "phase": "baseline",
  "status": "already_saved"
}
*/


--ATP note: the JSON argument is now wrapped in $$ … $$ instead of '…'. Inside $$ nothing gets escaped, so the apostrophe is fine. I also took out the \" and \\n escapes the trace view adds, so it's plain JSON. 


--ATP note:
-- CALL LOG_HOMEWORK_EVIDENCE('run', '{"case_id":"CC01", ...}');
--                         ^RECORD_KIND  ^EVIDENCE_JSON
/*
the blogging Cortex Agent (for real logging): by registering the register the tool into my agent, once it's asked something like "Log the CC01 baseline…" in the agent chat. The agent fills in RECORD_KIND = 'run' and builds EVIDENCE_JSON from the prompt, answer and evidence you gave it. The tool description in the .md tells it to "Use RECORD_KIND of run or case and pass one JSON object as a string in EVIDENCE_JSON."
*/

-- one time run because I didn't edit the prompt correctly as I did see the verified tools in the traces so they were verified
--already ran the CC01 baseline call with unverified and []: that row is saved. Re-logging it as verified with tool names will be rejected with "a different record is already saved". The doc says that's intended, and that you should fix a wrong row yourself in Snowsight (update or delete it). If you want, I can write the UPDATE for that row once you tell me the tool names from the trace.
DELETE FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS
WHERE case_id = 'CC01' AND phase = 'baseline';

--How to do it manually and upate the row in snowsight but having the agent and logger tool do it in Agent studio:
UPDATE BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS
SET tool_evidence = 'verified',
    observed_tools = ARRAY_CONSTRUCT('fetch_course_context')
WHERE case_id = 'CC01' AND phase = 'baseline';



--Inspect the row
SELECT * FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS ORDER BY case_id, phase;

--How the pieces connect (from DESCRIBE AGENT and the procedure's code):
--DESCRIBE AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA
--DESCRIBE AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_WRITER_AGENT_FOR_ANNA
--SELECT GET_DDL('PROCEDURE','BOOTCAMP.ATP524_PRIVATE.FETCH_COURSE_CONTEXT(VARCHAR)')

-- 1. BLOGGING_WRITER_AGENT_FOR_ANNA is the agent you chat with. Its orchestration instructions are empty ("orchestration":{}). It picks a tool based only on the tool descriptions. It chose fetch_course_context, whose description is "calls another ai agent to get necessary context we need for the blog".
-- 2. fetch_course_context runs the procedure BOOTCAMP.ATP524_PRIVATE.FETCH_COURSE_CONTEXT. That procedure passes your question to the other agent through SNOWFLAKE.CORTEX.DATA_AGENT_RUN.
-- 3. BLOGGING_AGENT_FOR_ANNA does the actual research, and its orchestration instructions apply. Rule 2, "Retrieve Structured Metrics First … query Cortex Analyst … Never estimate", is why it sent the count question to Cortex Analyst. The output you pasted earlier shows this ("Queried Cortex Analyst (course_metrics …)").



--DIAGNOSIS SUMMARY
--CC01: the phantom inventory
-- baseline counts match my SQL query check; citations is empy and meant to be empty as it used SEARCH_CORPUS(); thus, it queried for the counts from a row in a table, and there's nothing for the citation format of a slide page or video recording timestamp. Had I pushed the agent to fix this empty citations, it would either invent them or cite search its which is what CC001 warns against -- "Search hits are not an inventory"
--baseline passed; setting change before re-run of same prompt: The setting re count behaviour, not citations. I added an orchestration instruction that inventory or count questions must go to the structured count tool and never be estimated from search results.
--Do re-run results still match after Orchestration Instructions added? 


--CC02: the answer key that grades itself
--citations do matter: CC02. That prompt says "cite the source for the method". So you'll fill citations with the real source_id and slide or timestamp locator, after opening the source to check it. If the CC02 baseline comes back without a usable citation, that's when to change a setting. The best place is the agent's response instructions. For example: "When an answer draws on lecture content, cite each source as its source_id plus a slide number or recording timestamp. Don't cite sources for counts that come from SQL."





--which version is my agent using to run? 
--FETCH_COURSE_CONTEXT calls 'BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA' with no suffix, so it gets the default.
--recent run times of inner agent 
SELECT e.trace:trace_id::VARCHAR trace_id, MIN(e.start_timestamp) started_utc, COUNT(*) spans
FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS('BOOTCAMP','ATP524_PRIVATE','BLOGGING_AGENT_FOR_ANNA','CORTEX AGENT')) e
WHERE e.record_type='SPAN' GROUP BY 1 ORDER BY 2 DESC LIMIT 5

--list versions of the inner blogging research agent
SHOW VERSIONS IN AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA;


--What your setup shows:
/*
Version	                                    Created (PST)	      Default?
LIVE (the draft you edit in Agent Studio)	Dec 2, 13:52:10.948	   no
VERSION$3 (alias PRODUCTION)	            Dec 2, 13:52:10.518	   yes
VERSION$2                                  	Dec 2, 13:23	       no
VERSION$1                               	Dec 2, 08:32           no
*/
--VERSION$3 was the default throughout. All of the inner agent's recent runs started after it was created (from 22:29 UTC Dec 2, which is 14:29 PST). So your CC01 baseline used VERSION$3.

--post re-run checks for what was written by agent
SELECT * FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS WHERE case_id = 'CC01' ORDER BY phase;

--Loggined the diagnosis and results to the second table:
/*
Format (examples/homework-packet.annotated.json shows these as one or two plain sentences each):

- lesson_slug must be exactly unstructureddatamodelingonsnowflakeday1lecture-nov26. The logger checks it against HW_REQUIRED_CASES.
- diagnosis should say what you changed, what happened, and what your independent SQL check showed. README.md also asks you to say where an answer went wrong (tool choice, retrieval, or the final answer). If nothing went wrong, say so.
- changed_setting names the one setting you changed, like the sample: "Planning instruction: use course_metrics for exact corpus counts."
- Neither text field can be empty. Once saved, the summary can't be overwritten, so get the wording right before you send it.
*/

--made mistakes and logger won't re-run
UPDATE BOOTCAMP.ATP524_PRIVATE.HW_CASE_FILES
SET diagnosis = REPLACE(diagnosis, 'BLOGGING_AGENT_WRITER_FOR_ANNA', 'BLOGGING_WRITER_AGENT_FOR_ANNA'),
    changed_setting = 'Orchestration (planning) instruction, BLOGGING_AGENT_FOR_ANNA step 2: ' || changed_setting
WHERE case_id = 'CC01';

--updates
-- 1. observed_tools for both CC01 runs
UPDATE BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS
SET observed_tools = ARRAY_CONSTRUCT('fetch_course_context', 'course_metrics')
WHERE case_id = 'CC01' AND phase IN ('baseline', 'rerun');

-- 2. diagnosis: replace the "reported" wording with what the trace shows
UPDATE BOOTCAMP.ATP524_PRIVATE.HW_CASE_FILES
SET diagnosis = REPLACE(diagnosis,
    'that agent reported querying Cortex Analyst on the corpus table',
    'that agent called course_metrics (Cortex Analyst on BOOTCAMP.ATP524.COURSE_CORPUS_METRICS), as shown in its trace')
WHERE case_id = 'CC01';

-- 3. check
SELECT phase, observed_tools FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS WHERE case_id = 'CC01' ORDER BY phase;
SELECT diagnosis FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_FILES WHERE case_id = 'CC01';


SELECT * FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_FILES WHERE case_id = 'CC01';

/*
--
First I'll check that your UPDATE ran once, and look up how to switch the default version back.The CC01 fix went through: the agent name in `diagnosis` is now correct and `changed_setting` starts with the label, added once. Now I'll check that the restore statement compiles.Don't re-paste the old instructions. Switch the default version back to `VERSION$3`.

Your baseline setup is still saved unchanged in `VERSION$3`; committed versions can't be edited. Re-pasting and publishing would make a new `VERSION$5` that's only a copy. A small difference such as a space, a line break or another field could slip in, and then the CC02 baseline wouldn't be the same setup as CC01's. Pointing the default back at `VERSION$3` restores the exact original.

**Restore it** (compiles):
```sql
ALTER AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA SET DEFAULT_VERSION = 'VERSION$3';
```
`fetch_course_context` calls the agent without a version, so it gets whatever version is the default. The Snowflake docs also describe moving the default like this as the way to roll back.

**Then check it:**
```sql
SHOW VERSIONS IN AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA;
```
`VERSION$3` should show `is_default = true`. The PRODUCTION alias may stay on `VERSION$4`. That doesn't affect your chain, which uses the default, but you can move it back in Agent Studio to avoid confusion.

**The LIVE draft still contains your CC01 rule.** If you make your CC02 change by editing the draft in Agent Studio, you'd be starting from the CC01 text, and the CC02 rerun would include two changes. Before you edit for CC02, change step 2 in the draft back to the original wording (you can copy it from `VERSION$3`). Then add only your CC02 change, commit, and make that the default.

Also, for CC02, start the baseline in a new chat once the default is back on `VERSION$3`.
*/

--VERSION PROCESS
/*
I'll look up the exact syntax for moving an alias so I can give you commands that keep PRODUCTION and DEFAULT together.
The simplest rule: always point PRODUCTION and DEFAULT at the same version, and move them together.

`fetch_course_context` uses only DEFAULT, because it calls the agent without a version suffix. Agent Studio shows you PRODUCTION. If you always move both, what you see and what runs can't drift apart.

Two things from the Snowflake docs:
- Each alias belongs to one version at a time. Setting PRODUCTION on `VERSION$3` removes it from `VERSION$4`, so no clean-up is needed.
- An unpinned DEFAULT follows each new commit. After you run `SET DEFAULT_VERSION`, it stays put until you move it again. So every time you commit a new version for a case, you need to move both yourself.
*/

--Restore the baseline before CC02. Both statements compile; run them together:
ALTER AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA MODIFY VERSION VERSION$3 SET ALIAS = PRODUCTION;
ALTER AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA SET DEFAULT_VERSION = 'VERSION$3';


--Check them. The row with `alias = PRODUCTION` should also be the row with `is_default = true`:
SHOW VERSIONS IN AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_AGENT_FOR_ANNA;


--For each later case:
-- 1. **Baseline:** confirm PRODUCTION and DEFAULT are both on `VERSION$3`, then run the case prompt in a new chat and log it.
-- 2. **Change:** in the LIVE draft, start from `VERSION$3`'s text and make only this case's single edit.
-- 3. **Commit** it as a new version, for example `VERSION$5` for CC02, from Agent Studio or with `ALTER AGENT ... COMMIT`.
-- 4. **Promote:** run both statements above with the new version number in place of `VERSION$3`, then check with `SHOW VERSIONS`.
-- 5. **Rerun** in a new chat and log it.
-- 6. **Restore:** run both statements with `VERSION$3` again before starting the next case.



--Each run look up the inner agents tools with this query:
SELECT CONVERT_TIMEZONE('UTC','America/Los_Angeles', MIN(e.start_timestamp) OVER (PARTITION BY e.trace:trace_id)) AS run_started_pst,
       e.record:name::VARCHAR AS span_name,
       e.record_attributes:"snow.ai.observability.object.version.name"::VARCHAR AS version_name
FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
    'BOOTCAMP','ATP524_PRIVATE','BLOGGING_AGENT_FOR_ANNA','CORTEX AGENT')) e
WHERE e.record_type = 'SPAN'
QUALIFY span_name ILIKE '%course_%' OR span_name ILIKE 'ToolCall-%'
ORDER BY run_started_pst DESC;


SELECT source_id, citation, page_number, start_seconds, LEFT(search_text, 300) AS text_preview
FROM BOOTCAMP.ATP524.SEARCH_CORPUS
WHERE lesson_slug = 'unstructureddatamodelingonsnowflakeday1lecture-nov26'
  AND (page_number = 19                          -- slide: use the cited page
       OR citation ILIKE '%14:05%')              -- transcript: use the cited time
ORDER BY source_type, page_number, start_seconds;


--citsation
[{"source_id": "7dfc688d47438413:p017", "locator": "unstructureddatamodelingonsnowflakeday1lecture-nov26, slide 17"},
 {"source_id": "7dfc688d47438413:p019", "locator": "unstructureddatamodelingonsnowflakeday1lecture-nov26, slide 19"},
 {"source_id": "7dfc688d47438413:p020", "locator": "unstructureddatamodelingonsnowflakeday1lecture-nov26, slide 20"}]

 SELECT phase, prompt_id, observed_tools, ARRAY_SIZE(citations) AS n_citations, sql_check,
       prompt = FIRST_VALUE(prompt) OVER (ORDER BY phase) AS same_prompt
FROM BOOTCAMP.ATP524_PRIVATE.HW_CASE_RUNS WHERE case_id = 'CC02' ORDER BY phase;