# Case Closed — builder, filing and approval evidence (question 5576)

Attempt 1 included only `packet.json`. This resubmission adds the evidence that
was missing for Sections B, C and D. All values below are taken from real
outputs; nothing was edited after it was returned.

## B. Packet builder

**Code:** `05_packet_builder.sql` (attached). It contains the stored procedure
`BOOTCAMP.ATP524_PRIVATE.BUILD_HOMEWORK_PACKET()` (LANGUAGE SQL, RETURNS VARIANT).

- It reads only the saved evidence rows in `HW_CASE_FILES` (4 summaries) and
  `HW_CASE_RUNS` (8 runs), checked against the `HW_REQUIRED_CASES` view.
- **STEP A** runs 8 validation checks:
  - a summary is missing, unknown or duplicated
  - the lesson_slug is wrong
  - a run is orphaned
  - a phase is invalid
  - a case does not have exactly 1 baseline and 1 rerun
  - the prompt_id or prompt differs between phases
- If any check fails, the procedure raises `BAD_EVIDENCE` (-20001) and returns
  **no packet**.
- **STEPS B and C** build the packet:
  - `OBJECT_CONSTRUCT_KEEP_NULL` keeps `sql_check: null` for CC03 and CC04.
  - Runs are ordered baseline then rerun.
  - Cases are ordered by case_id.
  - No timestamps are included.

**Test results** (all tests are in `05_packet_builder.sql`):

| Test | What it does | Result |
| --- | --- | --- |
| TEST 0 | Lists validation problems on the real data | `[]` (no problems) |
| TEST 1 | Shape check | schema_version 2; 4 cases CC01–CC04; 2 runs each; CC03 runs[0] = baseline; `sql_check` key present and null for CC03 |
| TEST 2 | Builds twice and compares | `HASH(build_1) = HASH(build_2) = -3572683737670311000`, so `identical = true` |
| TEST 3 | Missing evidence: inside `BEGIN`, delete the CC04 rerun, then `CALL` | `Uncaught exception of type 'BAD_EVIDENCE' on line 62 at position 8 : Homework evidence failed validation; no packet built.` TEST 0 inside the transaction showed `["need 1 baseline + 1 rerun: CC04"]`. Then `ROLLBACK`. |
| TEST 4 | Duplicate evidence: inside `BEGIN`, insert a second CC01 baseline, then `CALL` | `BAD_EVIDENCE` raised and no packet built. Then `ROLLBACK`. |
| TEST 5 | Checks the real data after the rollbacks | CC01–CC04 each have 1 baseline / 1 rerun / 1 prompt / summary present |

**Deterministic packet:** the attached `packet.json` was rebuilt from the same
unchanged rows.
- Compact JSON: 22,758 bytes.
- Pretty-printed: 25,352 bytes. That is the same size as the file filed in both
  MCP calls below.
- Determinism query ID: `01c8d645-010d-d580-0000-33eb09defe32`.

## C. DataExpert MCP filing

`BUILD_HOMEWORK_PACKET` is registered as a procedure custom tool on Cortex
Agent `BLOGGING_WRITER_AGENT_FOR_ANNA`:
- Version `VERSION$2`, which is both DEFAULT and PRODUCTION.
- The DataExpert MCP server `BOOTCAMP.ATP524_PRIVATE.DATAEXPERT_MCP` is attached.

Two filings were made:

| | Call 1 (first filing) | Call 2 (identical retry) |
| --- | --- | --- |
| Tool | `submit_homework`, question_id 5576 | same |
| Packet | `build_homework_packet` output passed unchanged | rebuilt, unchanged |
| Status | `pending_approval` | `pending_approval` |
| Attempt number | 1 | **1** (no second submission) |
| File | `packet.json`, 25,352 bytes | `packet.json`, 25,352 bytes |
| Approval deadline | 2026-12-05 03:37:32 UTC | 2026-12-05 03:42:54 UTC (replaced call 1) |

Note on receipt and version: this `submit_homework` tool returns
`pending_approval` and an attempt number. It does **not** return a receipt ID,
a version, or `pending_review`. So "same receipt and version" is shown here by
the attempt number staying at 1 and the identical file, and not by a receipt ID.

Later attempts. After attempt #1 was graded, I resubmitted twice from separate
chats to add evidence files: attempt #2 at 04:03:55 UTC and attempt #3 at
04:05:23 UTC. These were deliberate new submissions, not retries of the identical
packet. See `MCP_CALL_LOG.md` for the full call log and attempt history.

## D. Discord approval

- **Attempt #1:** I approved the newest DM, which was for call 2. DataExpert
  then recorded `attempts: 1` with `last_submitted_at: 2026-12-04T03:43:53Z`.
  That is one minute after the call-2 request, so the packet from the identical
  retry is the version I approved.
- **Attempts #2 and #3:** these were resubmissions with evidence files. Discord
  shows #2 as Submitted. DataExpert recorded `attempts: 3`, with
  `last_submitted_at: 2026-12-04T04:05:43Z`.
- **Attempt #4 (Discord record, `discord.png`):** this is a screenshot of the
  DataExpert TechCreator Bot DM. It shows:
  - Attempt **#4**, status **Submitted** ("being graded").
  - Size 50.1 KB.
  - 5 files: `packet.json`, `EVIDENCE.md`, `MCP_CALL_LOG.md`,
    `05_packet_builder.md` and `SUBMISSION_NOTES.md`.
  - The approval note below, shown by the bot under "Notes from your agent".

  This is the service's own record of an approved version with its note.
- **Attempt #1 had no note.** Its `submit_homework` calls were made with only
  `files`, `description` and `question_id`, with no `notes` argument (see
  `MCP_CALL_LOG.md`). So no approval note can appear on attempt #1. The note
  first appears in later attempts, and `discord.png` shows it on #4.
- **This submission:** a screenshot can only show an approval that has already
  happened, so this attempt cannot contain a record of its own approval.
  `discord.png` is the latest approval record available when this was filed.

Screenshots included:
- `discord.png`: Discord approval of attempt #4, with the note.
- `submit_homework.png`: Snowflake trace of a `submit_homework` call, request ID
  `7036fbe8-2066-459a-8a78-b39ef4c9b9b9` (row 10 in `MCP_CALL_LOG.md`, attempt
  #3). Server: DataExpert Blog by Anna Patrick. Status: Success. Arguments:
  description, question_id, notes, files. Snowflake redacts the argument values
  and the output.

**Approval note (one line):** I checked independently that CC01/CC02 counts
(35 transcript chunks, 33 slide pages) match direct SQL on
BOOTCAMP.ATP524.SEARCH_CORPUS, and that the CC03 figures match SEC_FACTS (assets
352,583M; revenue 383,285M).
