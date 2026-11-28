# Build the evidence logging tool

Implement `LOG_HOMEWORK_EVIDENCE(RECORD_KIND VARCHAR, EVIDENCE_JSON VARCHAR) RETURNS VARIANT` as a Snowflake stored procedure in your private schema. The starter worksheet creates the tables; you write the logger. Use `EXECUTE AS CALLER` and fixed SQL with bound values. The procedure should only write to your two homework tables. It should not accept SQL or table names from the agent.

## What the tool saves

`EVIDENCE_JSON` is a JSON string containing one object. Use the field names in the [sample packet](examples/homework-packet.json).

| `RECORD_KIND` | Fields to send | Where the row goes |
| --- | --- | --- |
| `run` | `case_id` plus all the fields from one `runs` entry | `HW_CASE_RUNS`, keyed by `case_id` and `phase` |
| `case` | `case_id`, `lesson_slug`, `diagnosis`, `changed_setting` | `HW_CASE_FILES`, keyed by `case_id` |

A run gets its own `case_id` in the logging call so the logger knows where it belongs. The packet builder uses it to group the runs and leaves it out of the nested run objects. A case logging call does not include `runs`. The logger must accept a baseline before the case summary exists; check its `case_id` against `HW_REQUIRED_CASES`, not `HW_CASE_FILES`.

For each call:

1. Parse the JSON. Reject malformed JSON, non-objects, missing or unexpected fields, and unknown cases. For case summaries, check that the slug matches `HW_REQUIRED_CASES`.
2. For runs, accept only `baseline` or `rerun` and `verified` or `unverified`. Require arrays for `observed_tools` (tool names) and `citations` (objects with `source_id` and `locator`). Use an empty `observed_tools` array if the student couldn't verify tool use. Require `sql_check` with nonnegative integer `transcript_chunks` and `slide_pages` for CC01 and CC02. Require JSON `null` for CC03 and CC04 and store it as SQL `NULL`. If the other phase is already saved, require the same `prompt_id` and exact prompt text.
3. Insert the row if its key is new and return `status: saved` with `case_id` and, for a run, `phase`. If an identical record is already saved, return `status: already_saved` and leave the table alone. Compare parsed field values, not JSON whitespace or object key order. If the key exists with different evidence, reject the call without changing the existing row. Run logging calls one at a time. To fix a bad row, inspect and correct that row yourself in Snowsight; don't let a tool retry overwrite it.

## Register it and use it

In Snowsight, open your Cortex Agent's **Configuration → Tools → Custom tools**, add a **Procedure**, and select `LOG_HOMEWORK_EVIDENCE(VARCHAR, VARCHAR)` and your assigned warehouse. Name the tool `log_homework_evidence`, make both arguments required, and keep the description the same for the baseline and rerun:

> Save one reviewed homework run or case summary in my private schema. Call only when I explicitly ask you to log a record. Use `RECORD_KIND` of `run` or `case` and pass one JSON object as a string in `EVIDENCE_JSON`. Preserve the exact prompt and answer. Use only the counts and tool activity I confirmed. Return the save status; do not submit anything.

Run the case-card prompt by itself in a fresh chat. Once the answer is final, check the citations, confirm any visible tool activity, and run the direct SQL count where required. Then send a separate follow-up in that chat. For example, after the CC01 baseline:

> Log the CC01 baseline with prompt ID `count`. Use the exact preceding case prompt and final answer, not this logging request. Tool use was unverified; use an empty observed-tools list. Use the SQL_CHECK object I'm pasting below. Save the answer as written even if it conflicts with the SQL check. Tell me the save status.

Paste your reviewed evidence with that request, including the actual `SQL_CHECK` object for CC01 or CC02, or specify `sql_check: null` for CC03 or CC04. Provide the citation IDs and locators, or confirm that the answer has none. When the trace is visible, provide the observed tool names and mark them `verified`. Don't count the logger call as part of the original run. If the agent can't preserve the prompt or answer exactly, paste the original text. Inspect the saved row before moving on. Repeat for the rerun with the same prompt ID and prompt text. After both runs, give the agent your diagnosis and the setting you changed and ask it to save the case summary.

## Smoke-test before logging real evidence

Use disposable rows in a test copy of the homework objects. Call your procedure in Snowsight with a valid run, then repeat the same call and verify there is still one row. Try a conflicting record for the same key and an unknown case ID; neither should change the tables. In the agent UI, test one explicit logging request and inspect the row to verify that the tool can write and that the prompt, answer, and checked evidence were saved verbatim. Switch back to your homework objects before logging real runs.
