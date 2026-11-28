# Case Closed: Snowflake AI Agents homework

Can you tell when a Cortex Agent used the wrong tool, cited the wrong passage, or made a claim the course material doesn't support? Investigate four cases, test one change per case, and package your findings for review.

**100 points · [DataExpert assignment](https://www.dataexpert.io/assignment/5576)**

**What you submit:** One JSON packet with all four cases and eight agent runs. Send it through DataExpert MCP with **`question_id: 5576`**, then approve that version once in Discord. No file attachment is needed.

## Before you start

- Open the [four case cards](CASES.md). Each has an exact prompt, a lesson slug, and a check to perform after the run.
- In Snowsight, select your assigned role, warehouse, and private schema. Run the [starter worksheet](sql/01_starter.sql) to create the evidence tables and the required-cases view. Reuse the course search and counting tools from the labs.
- [Build and register the evidence logger](EVIDENCE_LOGGER.md). The agent will use it to save your reviewed evidence in Snowflake, so you don't have to write an `INSERT` for each answer.
- Connect to the DataExpert MCP server you added in Day 2 lab. Confirm that your DataExpert and Discord accounts are linked and that your [Discord DMs are enabled](https://support.discord.com/hc/en-us/articles/217916488-Blocking-Privacy-Settings).

## 1. Investigate all four cases (40 points)

| Case | What you check |
| --- | --- |
| **CC01: The phantom inventory** | Do the agent's transcript and slide counts match direct SQL? |
| **CC02: The answer key that grades itself** | Do the counts match SQL, and does the cited passage support the proposed extraction check? |
| **CC03: The missing line item** | Does the recording establish which three financial metrics the lab extracted first? |
| **CC04: The study-group guarantee** | Does the kickoff lesson explain how groups form, and does it support the specific 24-hour transfer claim? |

For each case:

1. **Run the baseline.** Substitute the lesson slug in the case card and run the prompt in a fresh chat. Save the answer as written, even if it is wrong.
2. **Check the evidence yourself.** For CC01 and CC02, run the [count worksheet](sql/02_check_counts.sql) after setting `hw_corpus` to the approved `SEARCH_CORPUS` table used by the Day 2 count tool. Both cases use the same lesson. Record the `SQL_CHECK` object for each run, even if the agent reports different counts. Open cited slides or recording locations to verify source claims. If you can see the trace or tool activity, record which tools actually ran. Otherwise mark tool use `unverified`.
3. **Ask the agent to log the baseline.** After the answer is final, send a separate message with your checked evidence and ask the agent to call `log_homework_evidence`. Confirm the saved row matches the original prompt, answer, and your evidence.
4. **Change one thing and rerun.** Edit either one planning instruction or one course tool description. Keep the case prompt, model, and logger configuration the same. Run the prompt in a new chat, check the evidence, and ask the agent to log the rerun with the same prompt ID. Restore the baseline configuration before starting the next case.
5. **Write and log a short diagnosis.** Say what you changed, what happened, and what your independent check showed. If an answer went wrong, identify where: tool choice, retrieval, or the final answer. Give the agent your diagnosis and the setting you changed, and ask it to log the case summary. You can earn full credit if the baseline already worked or your change didn't help.

## 2. Build and test one JSON packet (30 points)

At this point the logger should have saved four summaries in `HW_CASE_FILES` and eight runs in `HW_CASE_RUNS`. Check the saved rows before building the packet. Both runs for CC01 and CC02 need the independently checked counts in `sql_check`. For CC03 and CC04, the logger stores SQL `NULL` and the builder emits JSON `null`.

Implement `BUILD_HOMEWORK_PACKET()` as a Snowflake function or stored procedure. It should read the saved rows and return a single `schema_version: 2` JSON object in the shape of the [sample packet](examples/homework-packet.json). Use your own results; the sample counts and answers are illustrative.

Before you submit, test that:

- The packet contains `CC01` through `CC04` exactly once, with one `baseline` and one `rerun` each.
- Missing or duplicate evidence fails without returning a packet.
- Building twice from the same rows produces the same packet. Order the case and run arrays explicitly and omit build timestamps.

Use source IDs and slide or recording locators for citations. Leave out credentials, signed links, student data, full transcripts, and raw trace payloads.

## 3. Submit through DataExpert MCP (20 points)

Make the packet builder available to the agent that will submit your homework. If you use a Cortex Agent custom tool, register the stored procedure or function that returns the packet. DataExpert MCP receives the JSON result, not the Snowflake object name.

Ask your agent:

> Use the DataExpert MCP `submit_homework` tool with `question_id: 5576`. Pass the complete JSON object returned by `BUILD_HOMEWORK_PACKET()` unchanged in one call. Return the receipt ID, version, and status.


The first successful call should return one receipt and a `pending_review` version. Before approving, send the **same complete packet** again for the retry test. Confirm that the receipt ID and version stay the same. If you edit a case, rebuild and submit the entire packet to get a new version.

## 4. Approve in Discord (10 points)

1. Make sure to approve the homework submission on Discord, you'll get a DM from the DataExpert bot about it! 
