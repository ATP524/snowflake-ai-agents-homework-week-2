# Prerequisites for a restore

| What | Needed |
| --- | --- |
| role | a role with CREATE SCHEMA / TABLE / VIEW / STAGE / PROCEDURE / CORTEX SEARCH SERVICE / SEMANTIC VIEW / AGENT / EXTERNAL MCP SERVER in the target database, plus the `SNOWFLAKE.CORTEX_USER` database role (source: AI_AGENTS_ATP524) |
| integrations | `CREATE INTEGRATION` on the account (usually ACCOUNTADMIN) for the 3 API integrations in `ddl/60_api_integrations.sql`; grant USAGE on them to your role |
| warehouse | any warehouse (source: COMPUTE_WH); used by the search service, agent tools and restore |
| secrets | DataExpert API key (`sk-de-...`) for the DataExpert MCP integration; GitHub OAuth app client ID + secret for each GitHub MCP integration. None are in this export. |
| Cortex features | Cortex Agents, Cortex Search, Cortex Analyst (semantic views), external MCP servers enabled in the account/region |
| media (optional) | slide PDFs / images listed in `stage_manifest.csv`, only needed for the slide-URL tools; upload with `snow stage copy ./media/<STAGE>/ @<db>.<lab_schema>.<STAGE>/ --recursive` |
