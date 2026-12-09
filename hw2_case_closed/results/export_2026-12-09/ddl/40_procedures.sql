-- @@ PRIVATE: BUILD_HOMEWORK_PACKET()
CREATE OR REPLACE PROCEDURE <%DATABASE%>.<%PRIVATE_SCHEMA%>.BUILD_HOMEWORK_PACKET()
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS '
DECLARE
    n_problems INTEGER DEFAULT 0;   -- how many checks failed
    packet     VARIANT;             -- the finished JSON packet
    -- Snowflake Scripting exception messages must be fixed text, so this one
    -- points you to the validation query (TEST 0) that lists the exact problems.
    bad_evidence EXCEPTION (-20001,
        ''Homework evidence failed validation; no packet built. Run TEST 0 in 05_packet_builder.sql to see each problem.'');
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
        SELECT r.case_id FROM <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_REQUIRED_CASES r
        LEFT JOIN <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_CASE_FILES f ON f.case_id = r.case_id
        WHERE f.case_id IS NULL
        UNION ALL
        -- 2. A summary exists for a case that isn''t required (unknown case)
        SELECT f.case_id FROM <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_CASE_FILES f
        LEFT JOIN <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_REQUIRED_CASES r ON r.case_id = f.case_id
        WHERE r.case_id IS NULL
        UNION ALL
        -- 3. Duplicate summary for the same case
        SELECT case_id FROM <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_CASE_FILES
        GROUP BY case_id HAVING COUNT(*) > 1
        UNION ALL
        -- 4. Summary uses the wrong lesson slug for its case
        SELECT f.case_id FROM <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_CASE_FILES f
        JOIN <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_REQUIRED_CASES r ON r.case_id = f.case_id
        WHERE f.lesson_slug <> r.lesson_slug
        UNION ALL
        -- 5. Orphan run: a run for a case that isn''t required
        SELECT ru.case_id FROM <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_CASE_RUNS ru
        LEFT JOIN <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_REQUIRED_CASES r ON r.case_id = ru.case_id
        WHERE r.case_id IS NULL
        UNION ALL
        -- 6. A phase other than baseline/rerun
        SELECT case_id FROM <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_CASE_RUNS
        WHERE phase NOT IN (''baseline'', ''rerun'')
        UNION ALL
        -- 7. Not exactly 1 baseline AND 1 rerun per required case
        --    (catches both missing runs = 0 and duplicate runs = 2)
        SELECT r.case_id FROM <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_REQUIRED_CASES r
        LEFT JOIN <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_CASE_RUNS ru ON ru.case_id = r.case_id
        GROUP BY r.case_id
        HAVING COUNT_IF(ru.phase = ''baseline'') <> 1 OR COUNT_IF(ru.phase = ''rerun'') <> 1
        UNION ALL
        -- 8. Baseline and rerun don''t share the same prompt_id and prompt
        SELECT case_id FROM <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_CASE_RUNS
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
    -- You can''t aggregate twice in one SELECT (runs -> case, then cases ->
    -- packet), so each level gets its own CTE and the next one aggregates it.
    -- =========================================================================
    WITH run_objs AS (
        -- STEP B: one JSON object per run row.
        -- _KEEP_NULL keeps "sql_check": null for CC03/CC04; plain
        -- OBJECT_CONSTRUCT would drop the key because its value is NULL.
        SELECT case_id,
               phase,
               OBJECT_CONSTRUCT_KEEP_NULL(
                   ''prompt_id'',      prompt_id,
                   ''phase'',          phase,
                   ''prompt'',         prompt,
                   ''answer'',         answer,
                   ''tool_evidence'',  tool_evidence,
                   ''observed_tools'', observed_tools,
                   ''citations'',      citations,
                   ''sql_check'',      sql_check) AS run_obj
        FROM <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_CASE_RUNS
    ),
    case_objs AS (
        -- STEP C: one JSON object per case, with its two runs as an array.
        -- WITHIN GROUP (ORDER BY ...) fixes the array order: baseline (0)
        -- before rerun (1). Without it the order isn''t guaranteed.
        SELECT f.case_id,
               OBJECT_CONSTRUCT(
                   ''case_id'',         f.case_id,
                   ''lesson_slug'',     f.lesson_slug,
                   ''diagnosis'',       f.diagnosis,
                   ''changed_setting'', f.changed_setting,
                   ''runs'', ARRAY_AGG(r.run_obj)
                           WITHIN GROUP (ORDER BY IFF(r.phase = ''baseline'', 0, 1))
               ) AS case_obj
        FROM <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_CASE_FILES f
        JOIN run_objs r ON r.case_id = f.case_id   -- inner join is safe here: STEP A proved every case has both runs
        -- Every non-aggregated column in the SELECT must be in GROUP BY
        GROUP BY f.case_id, f.lesson_slug, f.diagnosis, f.changed_setting
    )
    -- STEP D: the packet itself. Cases sorted by case_id so every build is
    -- identical; no CURRENT_TIMESTAMP anywhere.
    SELECT OBJECT_CONSTRUCT(
               ''schema_version'', 2,
               ''cases'', ARRAY_AGG(case_obj) WITHIN GROUP (ORDER BY case_id))
      INTO :packet
    FROM case_objs;

    -- Return the packet itself, not wrapped in a status object: the agent
    -- passes this result to submit_homework unchanged.
    RETURN packet;
END;
';

-- @@ PRIVATE: COUNT_COURSE_ITEMS(VARCHAR)
CREATE OR REPLACE PROCEDURE <%DATABASE%>.<%PRIVATE_SCHEMA%>.COUNT_COURSE_ITEMS("LESSON_SLUG" VARCHAR)
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS '
DECLARE
  counts VARIANT;
BEGIN
  IF (LESSON_SLUG IS NULL OR TRIM(LESSON_SLUG) = '''') THEN
    RETURN OBJECT_CONSTRUCT(''status'', ''invalid_input'', ''message'', ''Supply an exact lesson slug.'');
  END IF;

  SELECT OBJECT_CONSTRUCT(
    ''slide_pages'', COALESCE(COUNT_IF(c.source_type = ''slide''), 0),
    ''transcript_chunks'', COALESCE(COUNT_IF(c.source_type = ''transcript''), 0)
  ) INTO :counts
  FROM <%DATABASE%>.<%LAB_SCHEMA%>.SEARCH_CORPUS AS c
  WHERE c.lesson_slug = :LESSON_SLUG;

  RETURN counts;
END;
';

-- @@ PRIVATE: FETCH_COURSE_CONTEXT(VARCHAR)
CREATE OR REPLACE PROCEDURE <%DATABASE%>.<%PRIVATE_SCHEMA%>.FETCH_COURSE_CONTEXT("RESEARCH_QUESTION" VARCHAR)
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS '
DECLARE
  request_body VARCHAR;
  agent_response VARIANT;
  research_brief VARCHAR;
BEGIN
  IF (RESEARCH_QUESTION IS NULL OR TRIM(RESEARCH_QUESTION) = ''''
      OR LENGTH(RESEARCH_QUESTION) > 4000) THEN
    RETURN OBJECT_CONSTRUCT(''status'', ''invalid_input'',
                            ''message'', ''Supply a non-empty research question of at most 4000 characters.'');
  END IF;

  request_body := TO_JSON(OBJECT_CONSTRUCT(
    ''messages'', ARRAY_CONSTRUCT(OBJECT_CONSTRUCT(
      ''role'', ''user'',
      ''content'', ARRAY_CONSTRUCT(OBJECT_CONSTRUCT(''type'', ''text'', ''text'', RESEARCH_QUESTION))
    )),
    ''stream'', FALSE
  ));

  SELECT TRY_PARSE_JSON(SNOWFLAKE.CORTEX.DATA_AGENT_RUN(
    ''<%DATABASE%>.<%PRIVATE_SCHEMA%>.BLOGGING_AGENT_FOR_ANNA'', :request_body
  )) INTO :agent_response;

  SELECT LISTAGG(f.value:text::VARCHAR, ''\\n'') WITHIN GROUP (ORDER BY f.index)
    INTO :research_brief
  FROM TABLE(FLATTEN(INPUT => :agent_response, PATH => ''content'')) AS f
  WHERE f.value:type::VARCHAR = ''text'';

  RETURN OBJECT_CONSTRUCT(
    ''status'', IFF(NULLIF(TRIM(research_brief), '''') IS NULL, ''no_context'', ''ok''),
    ''research_brief'', research_brief,
    ''context_run_id'', agent_response:metadata:run_id,
    ''warnings'', agent_response:warnings
  );
END;
';

-- @@ PRIVATE: GET_SLIDE_IMAGE_URL(VARCHAR, NUMBER)
CREATE OR REPLACE PROCEDURE <%DATABASE%>.<%PRIVATE_SCHEMA%>.GET_SLIDE_IMAGE_URL("LESSON_SLUG" VARCHAR, "PAGE_NUMBER" NUMBER(38,0))
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS OWNER
AS '
DECLARE
  asset_path VARCHAR;
  path_count NUMBER;
  presigned_url VARCHAR;
BEGIN
  IF (LESSON_SLUG IS NULL OR TRIM(LESSON_SLUG) = ''''
      OR PAGE_NUMBER IS NULL OR PAGE_NUMBER < 1) THEN
    RETURN ''Invalid input: supply an exact lesson slug and a positive, 1-based page number.'';
  END IF;

  SELECT COUNT(DISTINCT i.image_path), MIN(i.image_path)
    INTO :path_count, :asset_path
  FROM <%DATABASE%>.<%LAB_SCHEMA%>.SLIDE_DECKS AS d
  JOIN <%DATABASE%>.<%LAB_SCHEMA%>.SLIDE_IMAGES AS i ON i.deck_id = d.deck_id
  WHERE d.lesson_slug = :LESSON_SLUG AND i.page_number = :PAGE_NUMBER;

  IF (path_count = 0) THEN
    RETURN ''No rendered image found for that lesson and page.'';
  ELSEIF (path_count > 1) THEN
    RETURN ''Multiple rendered images match that lesson and page; no URL generated.'';
  END IF;

  SELECT GET_PRESIGNED_URL(@<%DATABASE%>.<%LAB_SCHEMA%>.SLIDE_IMAGES, relative_path, 3600)
    INTO :presigned_url
  FROM DIRECTORY(@<%DATABASE%>.<%LAB_SCHEMA%>.SLIDE_IMAGES)
  WHERE relative_path = :asset_path;

  IF (presigned_url IS NULL) THEN
    RETURN ''Page image is missing from the SLIDE_IMAGES stage directory.'';
  END IF;

  RETURN presigned_url;
END;
';

-- @@ PRIVATE: GET_SLIDE_URL(VARCHAR)
CREATE OR REPLACE PROCEDURE <%DATABASE%>.<%PRIVATE_SCHEMA%>.GET_SLIDE_URL("LESSON_SLUG" VARCHAR)
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS OWNER
AS '
DECLARE
  asset_path VARCHAR;
  path_count NUMBER;
  presigned_url VARCHAR;
BEGIN
  IF (LESSON_SLUG IS NULL OR TRIM(LESSON_SLUG) = '''') THEN
    RETURN ''Invalid input: supply an exact lesson slug.'';
  END IF;

  SELECT COUNT(DISTINCT d.stage_path), MIN(d.stage_path)
    INTO :path_count, :asset_path
  FROM <%DATABASE%>.<%LAB_SCHEMA%>.SLIDE_DECKS AS d
  WHERE d.lesson_slug = :LESSON_SLUG;

  IF (path_count = 0) THEN
    RETURN ''No slide deck found for lesson '' || LESSON_SLUG;
  ELSEIF (path_count > 1) THEN
    RETURN ''Multiple slide decks found for lesson '' || LESSON_SLUG || ''; no URL generated.'';
  END IF;

  SELECT GET_PRESIGNED_URL(@<%DATABASE%>.<%LAB_SCHEMA%>.LESSON_SLIDES, relative_path, 3600)
    INTO :presigned_url
  FROM DIRECTORY(@<%DATABASE%>.<%LAB_SCHEMA%>.LESSON_SLIDES)
  WHERE relative_path = :asset_path;

  IF (presigned_url IS NULL) THEN
    RETURN ''Slide deck is missing from the LESSON_SLIDES directory.'';
  END IF;

  RETURN presigned_url;
END;
';

-- @@ PRIVATE: LIST_COURSE_SLIDE_PAGES(VARCHAR)
CREATE OR REPLACE PROCEDURE <%DATABASE%>.<%PRIVATE_SCHEMA%>.LIST_COURSE_SLIDE_PAGES("LESSON_SLUG" VARCHAR)
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS '
DECLARE
    matches ARRAY;
BEGIN
    IF (LESSON_SLUG IS NULL OR TRIM(LESSON_SLUG) = '''') THEN
        RETURN OBJECT_CONSTRUCT(''status'', ''invalid_input'');
    END IF;
    SELECT ARRAY_AGG(OBJECT_CONSTRUCT(''source_id'', source_id, ''page_number'', page_number,
        ''citation'', citation)) WITHIN GROUP (ORDER BY page_number, source_id)
        INTO :matches
    FROM (
        SELECT c.source_id, c.page_number, c.citation
        FROM <%DATABASE%>.<%LAB_SCHEMA%>.SEARCH_CORPUS c
        WHERE c.lesson_slug = TRIM(:LESSON_SLUG) AND c.source_type = ''slide''
        ORDER BY c.page_number, c.source_id
        LIMIT 20
    ) pages;
    RETURN OBJECT_CONSTRUCT(''status'', IFF(ARRAY_SIZE(matches) = 0, ''not_found'', ''ok''),
        ''matches'', matches);
END;
';

-- @@ PRIVATE: LIST_COURSE_TRANSCRIPT_TIMES(VARCHAR)
CREATE OR REPLACE PROCEDURE <%DATABASE%>.<%PRIVATE_SCHEMA%>.LIST_COURSE_TRANSCRIPT_TIMES("LESSON_SLUG" VARCHAR)
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS '
DECLARE
    matches ARRAY;
BEGIN
    IF (LESSON_SLUG IS NULL OR TRIM(LESSON_SLUG) = '''') THEN
        RETURN OBJECT_CONSTRUCT(''status'', ''invalid_input'');
    END IF;
    SELECT ARRAY_AGG(OBJECT_CONSTRUCT(''source_id'', source_id, ''start_seconds'', start_seconds,
        ''end_seconds'', end_seconds, ''citation'', citation))
        WITHIN GROUP (ORDER BY start_seconds, source_id)
        INTO :matches
    FROM (
        SELECT c.source_id, c.start_seconds, c.end_seconds, c.citation
        FROM <%DATABASE%>.<%LAB_SCHEMA%>.SEARCH_CORPUS c
        WHERE c.lesson_slug = TRIM(:LESSON_SLUG) AND c.source_type = ''transcript''
          AND c.start_seconds IS NOT NULL AND c.end_seconds IS NOT NULL
        ORDER BY c.start_seconds, c.source_id
        LIMIT 20
    ) timings;
    RETURN OBJECT_CONSTRUCT(''status'', IFF(ARRAY_SIZE(matches) = 0, ''not_found'', ''ok''),
        ''timestamps_are_estimated'', TRUE, ''matches'', matches);
END;
';

-- @@ PRIVATE: LOG_COURSE_AGENT_TOOL_CALLS(VARCHAR)
CREATE OR REPLACE PROCEDURE <%DATABASE%>.<%PRIVATE_SCHEMA%>.LOG_COURSE_AGENT_TOOL_CALLS("TARGET_TRACE_ID" VARCHAR)
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS '
DECLARE
    rows_inserted NUMBER;
BEGIN
    IF (TARGET_TRACE_ID IS NULL OR TRIM(TARGET_TRACE_ID) = '''') THEN
        RETURN OBJECT_CONSTRUCT(''status'', ''invalid_input'', ''message'',
            ''Provide the exact trace ID of a completed lab turn.'');
    END IF;

    MERGE INTO <%DATABASE%>.<%PRIVATE_SCHEMA%>.COURSE_AGENT_SPAN_LOG AS dst
    USING (
        SELECT ''<%DATABASE%>.<%PRIVATE_SCHEMA%>.BLOGGING_AGENT_FOR_ANNA'' AS agent_name,
               e.trace:trace_id::VARCHAR AS trace_id,
               e.trace:span_id::VARCHAR AS span_id,
               e.record:name::VARCHAR AS span_name,
               e.start_timestamp AS started_at_utc,
               e.timestamp AS finished_at_utc
        FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
            ''BOOTCAMP'', ''ATP524_PRIVATE'', ''BLOGGING_AGENT_FOR_ANNA'', ''CORTEX AGENT''
        )) AS e
        WHERE e.record_type = ''SPAN''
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
    RETURN OBJECT_CONSTRUCT(''status'', IFF(rows_inserted > 0, ''logged'', ''no_new_spans''),
        ''trace_id'', TRIM(TARGET_TRACE_ID), ''spans_inserted'', rows_inserted);
END;
';

-- @@ PRIVATE: LOG_HOMEWORK_EVIDENCE(VARCHAR, VARCHAR)
CREATE OR REPLACE PROCEDURE <%DATABASE%>.<%PRIVATE_SCHEMA%>.LOG_HOMEWORK_EVIDENCE("RECORD_KIND" VARCHAR, "EVIDENCE_JSON" VARCHAR)
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS '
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
    IF (RECORD_KIND IS NULL OR RECORD_KIND NOT IN (''run'', ''case'')) THEN
        RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'', ''RECORD_KIND must be run or case'');
    END IF;

    v := TRY_PARSE_JSON(EVIDENCE_JSON);   -- NULL (not an error) on malformed JSON
    IF (v IS NULL OR TYPEOF(v) <> ''OBJECT'') THEN
        RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'', ''EVIDENCE_JSON must be one JSON object'');
    END IF;

    -- 2. Exact field set: no missing and no unexpected keys --------------------
    IF (RECORD_KIND = ''run'') THEN
        IF (ARRAY_SORT(OBJECT_KEYS(v)) <> ARRAY_SORT(ARRAY_CONSTRUCT(
                ''case_id'', ''prompt_id'', ''phase'', ''prompt'', ''answer'', ''tool_evidence'',
                ''observed_tools'', ''citations'', ''sql_check''))) THEN
            RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'',
                ''run fields must be exactly: case_id, prompt_id, phase, prompt, answer, tool_evidence, observed_tools, citations, sql_check'');
        END IF;
    ELSE
        IF (ARRAY_SORT(OBJECT_KEYS(v)) <> ARRAY_SORT(ARRAY_CONSTRUCT(
                ''case_id'', ''lesson_slug'', ''diagnosis'', ''changed_setting''))) THEN
            RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'',
                ''case fields must be exactly: case_id, lesson_slug, diagnosis, changed_setting'');
        END IF;
    END IF;

    -- 3. Known case (allow-list is HW_REQUIRED_CASES, not HW_CASE_FILES) -------
    IF (NOT IS_VARCHAR(v:case_id)) THEN
        RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'', ''case_id must be a string'');
    END IF;
    case_id := v:case_id::VARCHAR;

    SELECT COUNT(*) INTO :n
    FROM <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_REQUIRED_CASES
    WHERE case_id = :case_id;
    IF (n = 0) THEN
        RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'', ''unknown case_id'', ''case_id'', case_id);
    END IF;

    -- =========================================================================
    -- RUN records -> HW_CASE_RUNS, keyed by (case_id, phase)
    -- =========================================================================
    IF (RECORD_KIND = ''run'') THEN
        -- Type-check before casting: ::VARCHAR would silently turn 5 into ''5''.
        IF (NOT (IS_VARCHAR(v:prompt_id) AND IS_VARCHAR(v:phase) AND IS_VARCHAR(v:prompt)
                 AND IS_VARCHAR(v:answer) AND IS_VARCHAR(v:tool_evidence))) THEN
            RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'',
                ''prompt_id, phase, prompt, answer and tool_evidence must be strings'');
        END IF;
        prompt_id        := v:prompt_id::VARCHAR;
        phase         := v:phase::VARCHAR;
        prompt := v:prompt::VARCHAR;      -- stored verbatim, never trimmed
        answer := v:answer::VARCHAR;
        tool_evidence       := v:tool_evidence::VARCHAR;

        IF (TRIM(prompt_id) = '''' OR TRIM(prompt) = '''' OR TRIM(answer) = '''') THEN
            RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'', ''prompt_id, prompt and answer must not be empty'');
        END IF;
        IF (phase NOT IN (''baseline'', ''rerun'')) THEN
            RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'', ''phase must be baseline or rerun'');
        END IF;
        IF (tool_evidence NOT IN (''verified'', ''unverified'')) THEN
            RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'', ''tool_evidence must be verified or unverified'');
        END IF;

        -- observed_tools: array of strings (empty array is allowed)
        IF (NOT IS_ARRAY(v:observed_tools)) THEN
            RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'', ''observed_tools must be an array'');
        END IF;
        observed_tools := v:observed_tools;
        SELECT COUNT_IF(TYPEOF(f.value) <> ''VARCHAR'') INTO :bad_n
        FROM TABLE(FLATTEN(input => :observed_tools)) f;
        IF (bad_n > 0) THEN
            RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'', ''observed_tools must contain only tool-name strings'');
        END IF;

        -- citations: array of {source_id, locator} string objects (empty allowed)
        IF (NOT IS_ARRAY(v:citations)) THEN
            RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'', ''citations must be an array'');
        END IF;
        citations := v:citations;
        SELECT COUNT_IF(NOT COALESCE(
                   IS_OBJECT(f.value)
                   AND ARRAY_SORT(OBJECT_KEYS(f.value)) = ARRAY_CONSTRUCT(''locator'', ''source_id'')
                   AND IS_VARCHAR(f.value:source_id)
                   AND IS_VARCHAR(f.value:locator), FALSE)) INTO :bad_n
        FROM TABLE(FLATTEN(input => :citations)) f;
        IF (bad_n > 0) THEN
            RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'',
                ''each citation must be an object with exactly source_id and locator strings'');
        END IF;

        -- sql_check: object of nonnegative integers for CC01/CC02, JSON null otherwise
        IF (case_id IN (''CC01'', ''CC02'')) THEN
            sql_check := v:sql_check;
            IF (NOT COALESCE(
                    IS_OBJECT(sql_check)
                    AND ARRAY_SORT(OBJECT_KEYS(sql_check)) = ARRAY_CONSTRUCT(''slide_pages'', ''transcript_chunks'')
                    AND TYPEOF(sql_check:transcript_chunks) = ''INTEGER''
                    AND TYPEOF(sql_check:slide_pages) = ''INTEGER''
                    AND sql_check:transcript_chunks::INTEGER >= 0
                    AND sql_check:slide_pages::INTEGER >= 0, FALSE)) THEN
                RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'',
                    ''sql_check must be {transcript_chunks, slide_pages} with nonnegative integers for '' || case_id);
            END IF;
        ELSE
            -- A JSON null is a VARIANT ''NULL_VALUE'', not SQL NULL; store it as SQL NULL.
            IF (TYPEOF(v:sql_check) <> ''NULL_VALUE'') THEN
                RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'', ''sql_check must be JSON null for '' || case_id);
            END IF;
            sql_check := NULL;
        END IF;

        -- The other phase, if already saved, must use the same prompt_id and prompt
        SELECT COUNT_IF(prompt_id <> :prompt_id OR prompt <> :prompt) INTO :bad_n
        FROM <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_CASE_RUNS
        WHERE case_id = :case_id AND phase <> :phase;
        IF (bad_n > 0) THEN
            RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'',
                ''prompt_id and prompt must match the other saved phase'', ''case_id'', case_id, ''phase'', phase);
        END IF;

        -- Idempotency: compare parsed values with any row already saved for the key
        SELECT COUNT(*),
               COUNT_IF(prompt_id = :prompt_id AND prompt = :prompt AND answer = :answer
                        AND tool_evidence = :tool_evidence
                        AND observed_tools = :observed_tools::ARRAY
                        AND citations = :citations::ARRAY
                        AND EQUAL_NULL(sql_check, :sql_check::OBJECT))
          INTO :n, :same_n
        FROM <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_CASE_RUNS
        WHERE case_id = :case_id AND phase = :phase;

        IF (n > 0) THEN
            IF (same_n > 0) THEN
                RETURN OBJECT_CONSTRUCT(''status'', ''already_saved'', ''case_id'', case_id, ''phase'', phase);
            END IF;
            RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'',
                ''a different record is already saved for this case and phase; fix it manually in Snowsight'',
                ''case_id'', case_id, ''phase'', phase);
        END IF;

        -- INSERT ... SELECT (not VALUES) so the ARRAY/OBJECT casts are allowed;
        -- NOT EXISTS guards against a double insert of the same key.
        INSERT INTO <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_CASE_RUNS
            (case_id, prompt_id, phase, prompt, answer, tool_evidence, observed_tools, citations, sql_check)
        SELECT :case_id, :prompt_id, :phase, :prompt, :answer, :tool_evidence, :observed_tools::ARRAY, :citations::ARRAY, :sql_check::OBJECT
        WHERE NOT EXISTS (
            SELECT 1 FROM <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_CASE_RUNS
            WHERE case_id = :case_id AND phase = :phase);

        IF (SQLROWCOUNT = 0) THEN
            RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'', ''row was saved concurrently; inspect it'', ''case_id'', case_id, ''phase'', phase);
        END IF;
        RETURN OBJECT_CONSTRUCT(''status'', ''saved'', ''case_id'', case_id, ''phase'', phase);
    END IF;

    -- =========================================================================
    -- CASE records -> HW_CASE_FILES, keyed by case_id
    -- =========================================================================
    IF (NOT (IS_VARCHAR(v:lesson_slug) AND IS_VARCHAR(v:diagnosis) AND IS_VARCHAR(v:changed_setting))) THEN
        RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'',
            ''lesson_slug, diagnosis and changed_setting must be strings'');
    END IF;
    lesson_slug := v:lesson_slug::VARCHAR;
    diagnosis := v:diagnosis::VARCHAR;
    changed_setting  := v:changed_setting::VARCHAR;

    IF (TRIM(diagnosis) = '''' OR TRIM(changed_setting) = '''') THEN
        RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'', ''diagnosis and changed_setting must not be empty'');
    END IF;

    SELECT COUNT(*) INTO :n
    FROM <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_REQUIRED_CASES
    WHERE case_id = :case_id AND lesson_slug = :lesson_slug;
    IF (n = 0) THEN
        RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'', ''lesson_slug does not match the required case'', ''case_id'', case_id);
    END IF;

    SELECT COUNT(*),
           COUNT_IF(lesson_slug = :lesson_slug AND diagnosis = :diagnosis AND changed_setting = :changed_setting)
      INTO :n, :same_n
    FROM <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_CASE_FILES
    WHERE case_id = :case_id;

    IF (n > 0) THEN
        IF (same_n > 0) THEN
            RETURN OBJECT_CONSTRUCT(''status'', ''already_saved'', ''case_id'', case_id);
        END IF;
        RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'',
            ''a different case summary is already saved; fix it manually in Snowsight'', ''case_id'', case_id);
    END IF;

    INSERT INTO <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_CASE_FILES (case_id, lesson_slug, diagnosis, changed_setting)
    SELECT :case_id, :lesson_slug, :diagnosis, :changed_setting
    WHERE NOT EXISTS (
        SELECT 1 FROM <%DATABASE%>.<%PRIVATE_SCHEMA%>.HW_CASE_FILES WHERE case_id = :case_id);

    IF (SQLROWCOUNT = 0) THEN
        RETURN OBJECT_CONSTRUCT(''status'', ''rejected'', ''reason'', ''row was saved concurrently; inspect it'', ''case_id'', case_id);
    END IF;
    RETURN OBJECT_CONSTRUCT(''status'', ''saved'', ''case_id'', case_id);
END;
';

-- @@ PRIVATE: LOOKUP_COURSE_CITATION(VARCHAR)
CREATE OR REPLACE PROCEDURE <%DATABASE%>.<%PRIVATE_SCHEMA%>.LOOKUP_COURSE_CITATION("SOURCE_ID" VARCHAR)
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS '
DECLARE
    matches ARRAY;
BEGIN
    IF (SOURCE_ID IS NULL OR TRIM(SOURCE_ID) = '''') THEN
        RETURN OBJECT_CONSTRUCT(''status'', ''invalid_input'');
    END IF;
    SELECT ARRAY_AGG(OBJECT_CONSTRUCT(''source_id'', c.source_id, ''source_type'', c.source_type,
        ''citation'', c.citation)) INTO :matches
    FROM <%DATABASE%>.<%LAB_SCHEMA%>.SEARCH_CORPUS c
    WHERE c.source_id = TRIM(:SOURCE_ID);
    RETURN OBJECT_CONSTRUCT(''status'', IFF(ARRAY_SIZE(matches) = 0, ''not_found'', ''ok''),
        ''matches'', matches);
END;
';

-- @@ PRIVATE: LOOKUP_COURSE_SLIDE(VARCHAR, NUMBER)
CREATE OR REPLACE PROCEDURE <%DATABASE%>.<%PRIVATE_SCHEMA%>.LOOKUP_COURSE_SLIDE("LESSON_SLUG" VARCHAR, "PAGE_NUMBER" NUMBER(38,0))
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS '
DECLARE
    matches ARRAY;
BEGIN
    IF (LESSON_SLUG IS NULL OR TRIM(LESSON_SLUG) = '''' OR PAGE_NUMBER IS NULL OR PAGE_NUMBER < 1) THEN
        RETURN OBJECT_CONSTRUCT(''status'', ''invalid_input'', ''message'',
            ''Provide a lesson slug and a 1-based slide page number.'');
    END IF;

    SELECT ARRAY_AGG(OBJECT_CONSTRUCT(
        ''source_id'', r.source_id,
        ''citation'', r.citation,
        ''page_number'', r.page_number,
        ''excerpt'', LEFT(r.search_text, 1500)
    )) WITHIN GROUP (ORDER BY r.source_id)
        INTO :matches
    FROM (
        SELECT c.source_id, c.citation, c.page_number, c.search_text
        FROM <%DATABASE%>.<%LAB_SCHEMA%>.SEARCH_CORPUS AS c
        WHERE c.source_type = ''slide''
          AND c.lesson_slug = TRIM(:LESSON_SLUG)
          AND c.page_number = :PAGE_NUMBER
        ORDER BY c.source_id
        LIMIT 4
    ) AS r;

    RETURN OBJECT_CONSTRUCT(''status'', IFF(ARRAY_SIZE(matches) = 0, ''not_found'', ''ok''),
        ''matches'', matches);
END;
';

-- @@ PRIVATE: LOOKUP_COURSE_SOURCE(VARCHAR)
CREATE OR REPLACE PROCEDURE <%DATABASE%>.<%PRIVATE_SCHEMA%>.LOOKUP_COURSE_SOURCE("SOURCE_ID" VARCHAR)
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS '
DECLARE
    matches ARRAY;
BEGIN
    IF (SOURCE_ID IS NULL OR TRIM(SOURCE_ID) = '''') THEN
        RETURN OBJECT_CONSTRUCT(''status'', ''invalid_input'', ''message'',
            ''Provide an exact source ID returned by a course tool.'');
    END IF;

    SELECT ARRAY_AGG(OBJECT_CONSTRUCT_KEEP_NULL(
        ''source_id'', c.source_id,
        ''source_type'', c.source_type,
        ''lesson_slug'', c.lesson_slug,
        ''citation'', c.citation,
        ''excerpt'', LEFT(c.search_text, 1500)
    ))
        INTO :matches
    FROM <%DATABASE%>.<%LAB_SCHEMA%>.SEARCH_CORPUS AS c
    WHERE c.source_id = TRIM(:SOURCE_ID);

    RETURN OBJECT_CONSTRUCT(''status'', IFF(ARRAY_SIZE(matches) = 0, ''not_found'', ''ok''),
        ''matches'', matches);
END;
';

-- @@ PRIVATE: LOOKUP_COURSE_TRANSCRIPT(VARCHAR, NUMBER)
CREATE OR REPLACE PROCEDURE <%DATABASE%>.<%PRIVATE_SCHEMA%>.LOOKUP_COURSE_TRANSCRIPT("LESSON_SLUG" VARCHAR, "AT_SECONDS" NUMBER(38,0))
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS '
DECLARE
    matches ARRAY;
BEGIN
    IF (LESSON_SLUG IS NULL OR TRIM(LESSON_SLUG) = '''' OR AT_SECONDS IS NULL OR AT_SECONDS < 0) THEN
        RETURN OBJECT_CONSTRUCT(''status'', ''invalid_input'', ''message'',
            ''Provide a lesson slug and elapsed whole seconds from the start of the recording.'');
    END IF;

    SELECT ARRAY_AGG(OBJECT_CONSTRUCT(
        ''source_id'', r.source_id,
        ''citation'', r.citation,
        ''start_seconds'', r.start_seconds,
        ''end_seconds'', r.end_seconds,
        ''excerpt'', LEFT(r.search_text, 1500)
    )) WITHIN GROUP (ORDER BY r.start_seconds, r.source_id)
        INTO :matches
    FROM (
        SELECT c.source_id, c.citation, c.start_seconds, c.end_seconds, c.search_text
        FROM <%DATABASE%>.<%LAB_SCHEMA%>.SEARCH_CORPUS AS c
        WHERE c.source_type = ''transcript''
          AND c.lesson_slug = TRIM(:LESSON_SLUG)
          AND :AT_SECONDS BETWEEN c.start_seconds AND c.end_seconds
        ORDER BY c.start_seconds, c.source_id
        LIMIT 4
    ) AS r;

    RETURN OBJECT_CONSTRUCT(''status'', IFF(ARRAY_SIZE(matches) = 0, ''not_found'', ''ok''),
        ''timestamps_are_estimated'', TRUE, ''matches'', matches);
END;
';
