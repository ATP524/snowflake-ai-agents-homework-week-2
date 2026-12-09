# Manual steps (cannot be exported)

1. **API integrations + secrets.** Run `ddl/60_api_integrations.sql` as ACCOUNTADMIN, pasting each secret at run time only. Grant USAGE on each integration to your role. (`restore.py` does this for you when `CREATE_INTEGRATIONS = True` and the secrets are set as env vars.)
2. **GitHub Repositories (Read Only).** In the source account this server belonged to the instructor (`BOOTCAMP.STUDENT_ZW.GITHUB_MCP`). The restore creates your own copy, `GITHUB_MCP`, in your private schema. It needs a GitHub OAuth app (callback URL from `DESCRIBE API INTEGRATION`).
3. **Connect each MCP server.** In Snowflake Intelligence / agent chat open Connectors, then for **DataExpert Blog by Anna Patrick**, **Personal GitHub MCP (ATP524)** and **GitHub Repositories (Read Only)** click Connect, complete the OAuth consent and confirm it shows Connected. OAuth tokens never carry over.
4. **Agent tool warehouses.** Custom tools whose spec had an empty warehouse use the session warehouse; set one in Agent Studio if a tool reports no warehouse.
5. **DataExpert / Discord.** The submission (`submit_homework`, question_id 5576) and the Discord approval happen outside Snowflake; nothing to restore.
6. **Media.** Optional, see `prerequisites.md`.
