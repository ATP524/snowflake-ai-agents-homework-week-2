# HW2 "Case Closed": Snowflake AI Agents (week 2 homework)

Investigates four cases where a Cortex Agent may use the wrong tool, cite the wrong passage or claim something the course material does not support. Logs reviewed evidence with `LOG_HOMEWORK_EVIDENCE`, builds the submission with `BUILD_HOMEWORK_PACKET()` and submits through the DataExpert MCP server.

| Path | What |
| --- | --- |
| `code/homework_week2/` | the homework: README, CASES, EVIDENCE_LOGGER, `sql/01-06`, examples, submission (EVIDENCE.md, packet.json, MCP call log), grader feedback |
| `code/ai_agents_day1_lab/` | course tool procedures, semantic view, locator tools, tool-call logging, agent skills, Python agent |
| `code/ai_agents_day2_lab/` | MCP connectors (`sql/00_connectors.sql`), student access, agents, slide URL tools, agent delegation |
| `results/export_2026-12-09/ddl/` | ordered DDL: tables, stages, functions, views, procedures, search service, semantic view, API integrations, MCP servers, agents |
| `results/export_2026-12-09/tables/`, `views/` | every table and view as CSV (`\N` = NULL, JSON for VARIANT/ARRAY/VECTOR) |
| `results/export_2026-12-09/` | `column_types.json`, `verify.csv`, `inventory.csv`, `stage_manifest.csv`, `SUMMARY.md`, `prerequisites.md`, `manual_steps.md` |
| `export/build_export.py` | rebuilds this zip from the source account |
| `export/restore.py` | rebuilds everything in your own account |

## Restore in your own account
1. Read `results/export_2026-12-09/prerequisites.md`.
2. Put this folder in a Snowflake workspace (or a git-backed workspace from your repo), or run locally with a Snowpark connection.
3. Edit the settings block at the top of `export/restore.py` (role, warehouse, database, the two schema names, `EXPORT_DATE = "2026-12-09"`).
4. `python export/restore.py`. It creates schemas, stages, tables and loads the data (checked against `verify.csv`), functions, views, procedures, the search service, semantic view, API integrations (optional), MCP servers and agents, then runs `CALL BUILD_HOMEWORK_PACKET()` as a smoke test.
5. Do `manual_steps.md` (OAuth connect for each MCP server).

No credentials, OAuth secrets, signed URLs or raw trace payloads are included; every text file was secret-scanned before zipping (see `MANIFEST.md`).
