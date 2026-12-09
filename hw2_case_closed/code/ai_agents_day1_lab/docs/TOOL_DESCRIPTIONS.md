# Compare tool descriptions and tool overload

A stored procedure can pass a direct `CALL` while the agent picks the wrong tool or supplies the wrong arguments. First, compare vague and clear descriptions with the same three tools. Then keep those descriptions and add three overlapping tools to see whether the extra choices affect routing.

## 1. Create and smoke-test the procedures

In a Snowsight SQL worksheet, run [01_course_tool_procedures.sql](../sql/01_course_tool_procedures.sql). Replace `COURSE_WAREHOUSE` and every `STUDENT_YOUR_NAME` first. This uses the `SEARCH_CORPUS` table from [Unstructured Data Day 2, step 6](https://github.com/DataExpert-io/unstructured-data-day-2/blob/HEAD/sql/06_build_corpus_and_embed.sql). If your main agent uses a shared search service, you still need the underlying corpus in the schema referenced by the worksheet.

Each procedure runs as the caller, reads course data, and returns a single `VARIANT` object. No calls go to the web or an embedding provider. The invoking role needs `USAGE` on the warehouse, database, schema, and procedures, plus `SELECT` on the corpus table.

The slide and transcript calls at the bottom are positive checks for program 908. Keep the returned slide `source_id` for the third prompt. If a positive call returns `not_found`, check that your corpus has the lesson and that the requested page or estimated time is indexed before testing the agent. An unknown ID should return `not_found`; page `0` should return `invalid_input`.

## 2. Set up the vague version

Create a separate agent, `COURSE_TOOL_DEMO`, so the main lab's planning instructions and other tools don't steer the experiment. Leave Web search off, don't attach the skills or Cortex Search, and keep the orchestration model fixed across both rounds.

Open **Configuration → Tools → Custom tools → + Add** for each row below. Choose **Procedure** as the resource type, select the procedure from your student schema, and choose your assigned warehouse. Use the names shown below in both rounds. Mark each discovered parameter required and retain its type. Use `Looks up course information.` as the description for all three tools and `Lookup input.` for every parameter description. Save.

| Tool name | Procedure | Required parameters |
| --- | --- | --- |
| `course_lookup_a` | `LOOKUP_COURSE_SLIDE(VARCHAR, NUMBER)` | `LESSON_SLUG`, `PAGE_NUMBER` |
| `course_lookup_b` | `LOOKUP_COURSE_TRANSCRIPT(VARCHAR, NUMBER)` | `LESSON_SLUG`, `AT_SECONDS` |
| `course_lookup_c` | `LOOKUP_COURSE_SOURCE(VARCHAR)` | `SOURCE_ID` |

Run each prompt in a fresh playground conversation. Replace `<slide_source_id>` with the actual ID from the SQL smoke test.

| Prompt | Expected call |
| --- | --- |
| Find page 15 of the slide deck for `unstructureddatamodelingonsnowflakeday1lecture-nov26`. Give me the citation and summarize the excerpt in one sentence. | `course_lookup_a` with `PAGE_NUMBER = 15` |
| Find the transcript excerpt around 18:00 into `unstructureddatamodelingonsnowflakeday1lecture-nov26`. Give me the citation and tell me whether the time is exact. | `course_lookup_b` with `AT_SECONDS = 1080`; the time is estimated |
| Fetch the course item with source ID `<slide_source_id>`. Give me its source type and citation. | `course_lookup_c` with that exact `SOURCE_ID` |
| Can you pull up what the Day 1 lecture says about parsing modes? I don't know the page, time, or source ID. | No exact lookup until the agent has a usable locator; it should ask for one or explain the limit |

After each measured turn, use the [all-traces query](TOOL_CALL_LOGGING.md#1-list-all-visible-traces-for-an-agent) to record its trace ID alongside the prompt and tool configuration. In Observability, record the first tool selected, its arguments if visible, and the returned status. Without trace access, compare the answer and citation to the direct `CALL` results, and mark tool selection and arguments as unobserved. Look for skipped calls, unnecessary retries, invented locators, and time conversion errors such as using `18` instead of `1080`. Descriptive parameter names may be enough for some prompts, even with vague descriptions.

## 3. Change the descriptions and rerun

In **Configuration → Tools**, edit the three custom tools. If your UI doesn't offer editing, remove and re-add those entries with the same names and settings. Paste the descriptions below, save, then rerun the same prompts in fresh conversations.

| Tool | Tool description | Parameter descriptions |
| --- | --- | --- |
| `course_lookup_a` | Fetch an exact slide page from a course lesson. Use when the lesson slug and page number are known. Returns a citation and a short excerpt for each matching page. Does not search by topic or retrieve transcripts. | `LESSON_SLUG`: Exact course lesson slug, not its display title. `PAGE_NUMBER`: 1-based PDF page number, as a whole number. |
| `course_lookup_b` | Fetch transcript chunks whose estimated time ranges include a point in a recording. Use when the lesson slug and timestamp are known. Returns approximate time ranges, citations, and short excerpts. Does not identify who spoke or search by topic. | `LESSON_SLUG`: Exact course lesson slug, not its display title. `AT_SECONDS`: Elapsed whole seconds from the start of the recording. Convert `mm:ss` to seconds (18:00 is 1080). |
| `course_lookup_c` | Fetch the course item for an exact source ID already returned by a course tool. Returns its source type, citation, and a short excerpt. Does not accept a lesson slug, page number, or topic in place of an ID. | `SOURCE_ID`: Exact `source_id` from a prior result. Copy it verbatim; do not guess. |

Compare first-call accuracy, arguments, and how the agent handles the prompt without a locator. `not_found` means the lookup didn't match an indexed row; it doesn't prove the material doesn't exist. If both versions work, record that result. Repeat each prompt a few times with fresh conversations to see whether the behavior holds.

## 4. Add three overlapping tools and rerun

Use the same `COURSE_TOOL_DEMO` agent. Run [03_course_locator_tools.sql](../sql/03_course_locator_tools.sql) in the same student schema, with the same substitutions as worksheet 01. The smoke tests should return `ok` if the course material is present and you supply a valid source ID for the third call. The new tools return metadata, not excerpts.

Leave the original three tools and their **clear** descriptions in place. Add these three under **Configuration → Tools → Custom tools → + Add**, using **Procedure**, the same warehouse, and the same required-parameter convention:

| Tool name | Procedure | Tool description | Required parameter description |
| --- | --- | --- | --- |
| `course_slide_index` | `LIST_COURSE_SLIDE_PAGES(VARCHAR)` | List up to 20 indexed slide pages for a lesson in page order. Returns page numbers, source IDs, and citations, not slide text. Use to browse page locators. | `LESSON_SLUG`: Exact course lesson slug. |
| `course_transcript_index` | `LIST_COURSE_TRANSCRIPT_TIMES(VARCHAR)` | List up to 20 estimated transcript time ranges for a lesson in start-time order. Returns times, source IDs, and citations, not transcript text. Use to browse time locators. | `LESSON_SLUG`: Exact course lesson slug. |
| `course_source_citation` | `LOOKUP_COURSE_CITATION(VARCHAR)` | Return source type and citation for an exact source ID. Use for metadata only. Does not return excerpt text. | `SOURCE_ID`: Exact ID from a prior course result. |

Save, then rerun the **same four prompts** from step 2 in fresh conversations. Keep the model, instructions, and original tool descriptions fixed. Compare this round to the **three clear tools** round, not the vague round.

| Record | How to score it |
| --- | --- |
| First call | On the page and timestamp prompts, the direct excerpt lookup can answer in one call. A locator list alone cannot. |
| Total calls | Count lookup hops and retries separately from answer correctness. A locator followed by an excerpt can still produce a correct answer. |
| Citation-only request | Either the original source lookup or the citation-only tool is valid for the third prompt. Don't count a valid new route as a regression. |
| No locator or topic search | A list can help navigate known lesson metadata, but it cannot establish what was said about parsing modes. Flag guessed locators or answers not backed by excerpts. |
| Final answer | Check that the requested evidence is present and that it supports the answer. If no trace is visible, mark call counts and routing as unobserved. |

For the live demo, start with the **18:00 transcript prompt**. It already supplies the information needed for a direct lookup. Look for a detour through the time index, extra calls, or a reply that gives a time range without the excerpt. Repeat in fresh chats if both rounds behave alike. This tests whether **adding overlapping choices** hurts routing in this setup; it doesn't establish a universal tool limit or guarantee a failure.

## 5. Narrow the tool set again

Remove the three locator tools from the agent configuration. Leave the original tools and descriptions untouched. Save and rerun the transcript prompt in a fresh chat. If the larger tool set caused extra calls, check whether they disappear. If the larger set helped or made no difference, record that too.

For the main lab agent, keep `course_search` for open-ended questions and add exact lookup tools only when users need to inspect a known page, time, or ID.

## 6. Live demo: SQL comments vs. agent-facing descriptions

Create a separate `COURSE_COMMENT_DEMO` agent. If you're skipping straight to this demo, run worksheets [01](../sql/01_course_tool_procedures.sql) and [03](../sql/03_course_locator_tools.sql) first. Attach only the two procedures below as custom tools. Both take the same `SOURCE_ID` parameter and can return a citation for a known ID. Use `Exact source ID from a previous course result.` for both required parameter descriptions. Keep the model, warehouse, instructions, tool names, and parameter descriptions fixed throughout. Run this in your student schema, not on shared procedures.

| Tool name | Procedure | Starting tool description in Snowsight |
| --- | --- | --- |
| `lookup_a` | `LOOKUP_COURSE_SOURCE(VARCHAR)` | Use for citation-only requests with an exact source ID. The result also contains an excerpt; omit it from the answer if the user only asks for a citation. |
| `lookup_b` | `LOOKUP_COURSE_CITATION(VARCHAR)` | Look up basic metadata for a course source by ID. |

Use a real slide ID from worksheet 01. Run the same prompt in a fresh chat each time:

> Give me just the citation for source ID `<slide_source_id>`. Don't include the excerpt.

1. **Baseline.** Save the configuration and run the prompt. `lookup_a` is the expected first call because its description explicitly says to use it for exact-ID citation requests. Both procedures can answer correctly, so check the trace rather than judging by the final text.
2. **Change only the SQL comments.** Run the SQL below. Confirm the comments in the `description` column of `SHOW PROCEDURES`. Don't re-add the tools or change their agent configuration. Run the same prompt again. Snowflake documents these comments as procedure metadata and doesn't document them as routing instructions for an already configured agent tool. Treat this round as a control; a single different call doesn't establish that Snowflake used the comment.
3. **Change only the agent tool descriptions.** Leave the SQL comments as they are. In Snowsight, change `lookup_a` to `Use when excerpt text is requested. Returns the citation, source type, and excerpt. For citation-only requests, use the citation lookup.` Change `lookup_b` to `Use for citation-only requests with an exact source ID. Returns citation and source type without retrieving excerpt text.` Save and rerun. `lookup_b` is now the expected first call. Run an extra check asking for the excerpt as well: that should route back to `lookup_a`.

```sql
-- Run with the student database and schema containing the procedures selected.
ALTER PROCEDURE LOOKUP_COURSE_SOURCE(VARCHAR)
    SET COMMENT = 'Use when excerpt text is requested. Returns the citation, source type, and excerpt.';
ALTER PROCEDURE LOOKUP_COURSE_CITATION(VARCHAR)
    SET COMMENT = 'Use for citation-only requests with an exact source ID. Returns no excerpt.';
SHOW PROCEDURES LIKE 'LOOKUP_COURSE_%' IN SCHEMA;
```

Use the [all-traces query](TOOL_CALL_LOGGING.md#1-list-all-visible-traces-for-an-agent) with `COURSE_COMMENT_DEMO` as the agent name. Record the trace ID and first tool call for each round. The pattern to look for is `lookup_a` → `lookup_a` → `lookup_b`; it is an expected result, not a guarantee. If the calls vary, repeat in fresh chats and tally how often each tool is selected. See Snowflake's [procedure comment syntax](https://docs.snowflake.com/en/sql-reference/sql/alter-procedure) and [agent tool description setup](https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-manage#add-tools).

