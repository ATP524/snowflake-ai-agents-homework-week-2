-- =============================================================================
-- 00_connectors.sql: rebuild the personal DataExpert MCP connector
-- =============================================================================
-- Run under your personal role, one block at a time (not the whole file).
--
-- What this rebuilds (same names, so attached agents keep working):
--   API integration : DATAEXPERT_MCP_INTEGRATION_ATP524
--   MCP server      : BOOTCAMP.ATP524_PRIVATE.DATAEXPERT_MCP
--   Display name    : DataExpert Blog by Anna Patrick
--   Used by         : BLOGGING_WRITER_AGENT_FOR_ANNA (homework submit_homework)
--
-- Not touched: both GitHub servers and integrations
--   BOOTCAMP.ATP524_PRIVATE.GITHUB_ATP_MCP  / GITHUB_ATP_MCP_INTEGRATION_ATP524
--   BOOTCAMP.STUDENT_ZW.GITHUB_MCP (instructor's shared server)
--
-- SECRETS: never save a real key in this file. Paste it into STEP 3 only
-- when you run it, then put the placeholder back before saving.
-- The old key that was saved here is exposed: rotate it in DataExpert.io
-- (API credentials) before running this script.
-- =============================================================================

USE ROLE AI_AGENTS_ATP524;
USE SECONDARY ROLES NONE;
USE WAREHOUSE COMPUTE_WH;
USE SCHEMA BOOTCAMP.ATP524_PRIVATE;   -- schema already exists; no CREATE SCHEMA

SELECT CURRENT_USER(), CURRENT_ROLE(), CURRENT_SECONDARY_ROLES();


-- -----------------------------------------------------------------------------
-- STEP 1. Look before dropping
-- -----------------------------------------------------------------------------
SHOW EXTERNAL MCP SERVERS IN SCHEMA BOOTCAMP.ATP524_PRIVATE;
DESCRIBE EXTERNAL MCP SERVER BOOTCAMP.ATP524_PRIVATE.DATAEXPERT_MCP;
DESCRIBE API INTEGRATION DATAEXPERT_MCP_INTEGRATION_ATP524;

-- Agents that attach this server (expect BLOGGING_WRITER_AGENT_FOR_ANNA):
SHOW AGENTS IN SCHEMA BOOTCAMP.ATP524_PRIVATE;
DESCRIBE AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_WRITER_AGENT_FOR_ANNA
->> SELECT PARSE_JSON("agent_spec"):mcp_servers AS mcp_servers FROM $1;
--OUTPUT:
/*
[
  {
    "server_spec": {
      "name": "BOOTCAMP.ATP524_PRIVATE.DATAEXPERT_MCP"
    }
  }
]
*/

-- -----------------------------------------------------------------------------
-- STEP 2. Drop the DataExpert server, then its integration
-- -----------------------------------------------------------------------------
-- Server first: it depends on the integration.
DROP EXTERNAL MCP SERVER IF EXISTS BOOTCAMP.ATP524_PRIVATE.DATAEXPERT_MCP;
DROP API INTEGRATION IF EXISTS DATAEXPERT_MCP_INTEGRATION_ATP524;


-- -----------------------------------------------------------------------------
-- STEP 3. Recreate the API integration with your NEW key
-- -----------------------------------------------------------------------------
-- Replace <PASTE_NEW_SK_DE_KEY> with the rotated key. Check there is no space
-- before the closing quote: the old key ended in 'e5 ' and that trailing
-- space was likely why authentication failed.
CREATE API INTEGRATION DATAEXPERT_MCP_INTEGRATION_ATP524
  API_PROVIDER = external_mcp
  API_ALLOWED_PREFIXES = ('https://www.dataexpert.io/api/v1/mcp')
  API_USER_AUTHENTICATION = (
    TYPE = OAUTH2
    OAUTH_CLIENT_ID = 'snowflake-cortex'
    OAUTH_CLIENT_SECRET = '<PASTE_NEW_SK_DE_KEY>'   -- no space before the closing quote
    OAUTH_AUTHORIZATION_ENDPOINT = 'https://www.dataexpert.io/api/v1/mcp-oauth/authorize'
    OAUTH_TOKEN_ENDPOINT = 'https://www.dataexpert.io/api/v1/mcp-oauth/token'
    OAUTH_CLIENT_AUTH_METHOD = CLIENT_SECRET_BASIC
    OAUTH_REFRESH_TOKEN_VALIDITY = 86400 --24 hours ; allows 3600 (1 hour) to 7776000 ( 90 days); Snowflake rec: 28800 (8 hours); 604800 ( 7 days)
  )
  ENABLED = TRUE;


-- -----------------------------------------------------------------------------
-- STEP 4. Recreate the MCP server (same name and display name)
-- -----------------------------------------------------------------------------
CREATE EXTERNAL MCP SERVER BOOTCAMP.ATP524_PRIVATE.DATAEXPERT_MCP
  WITH DISPLAY_NAME = 'DataExpert Blog by Anna Patrick'
  URL = 'https://www.dataexpert.io/api/v1/mcp'
  API_INTEGRATION = DATAEXPERT_MCP_INTEGRATION_ATP524;


-- -----------------------------------------------------------------------------
-- STEP 5. Verify
-- -----------------------------------------------------------------------------
SHOW EXTERNAL MCP SERVERS IN SCHEMA BOOTCAMP.ATP524_PRIVATE;
DESCRIBE EXTERNAL MCP SERVER BOOTCAMP.ATP524_PRIVATE.DATAEXPERT_MCP;
DESCRIBE API INTEGRATION DATAEXPERT_MCP_INTEGRATION_ATP524;

-- The writer agent should still list the server by the same name:
DESCRIBE AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_WRITER_AGENT_FOR_ANNA
->> SELECT PARSE_JSON("agent_spec"):mcp_servers AS mcp_servers FROM $1;

-- Only if the server is missing from the writer agent, re-attach it:
-- ALTER AGENT BOOTCAMP.ATP524_PRIVATE.BLOGGING_WRITER_AGENT_FOR_ANNA
--   ADD MCP_SERVER = 'BOOTCAMP.ATP524_PRIVATE.DATAEXPERT_MCP';

-- Then in the agent's chat (CoWork / Snowflake Intelligence): Connectors ->
-- DataExpert Blog by Anna Patrick -> Connect, complete consent with your own
-- DataExpert account, and check it shows Connected. A recreated integration
-- needs a fresh connection; the old one won't carry over.
-- Test in a fresh chat: "Using the DataExpert Blog connector, list the tools
-- you can call. Don't submit or publish anything."


-- =============================================================================
-- FIX ONLY THE SECRET (no drop needed): use this if Connect fails after a
-- rebuild, or after you rotate the DataExpert key. Paste the key with no
-- space before the closing quote, run, then put the placeholder back.
-- =============================================================================
ALTER API INTEGRATION DATAEXPERT_MCP_INTEGRATION_ATP524 SET
  API_USER_AUTHENTICATION = (
    TYPE = OAUTH2
    OAUTH_CLIENT_ID = 'snowflake-cortex'
    OAUTH_CLIENT_SECRET = '<PASTE_NEW_SK_DE_KEY>'
    OAUTH_AUTHORIZATION_ENDPOINT = 'https://www.dataexpert.io/api/v1/mcp-oauth/authorize'
    OAUTH_TOKEN_ENDPOINT = 'https://www.dataexpert.io/api/v1/mcp-oauth/token'
    OAUTH_CLIENT_AUTH_METHOD = CLIENT_SECRET_BASIC
    OAUTH_REFRESH_TOKEN_VALIDITY = 86400
  );


-- =============================================================================
-- REFERENCE ONLY: GitHub connectors (already created; do NOT rerun)
-- =============================================================================
-- Personal GitHub server, kept as is. Secret removed from this file; the old
-- one was exposed, so regenerate it in your GitHub OAuth app settings and
-- update the integration with ALTER API INTEGRATION if you keep using it.
/*
CREATE API INTEGRATION GITHUB_ATP_MCP_INTEGRATION_ATP524
  API_PROVIDER = external_mcp
  API_ALLOWED_PREFIXES = ('https://api.githubcopilot.com/mcp')
  API_USER_AUTHENTICATION = (
    TYPE = OAUTH2  
    OAUTH_CLIENT_ID = 'Iv23liUiMROb9IdeNHw6'  --'<PASTE_YOUR_GITHUB_CLIENT_ID>'
    OAUTH_CLIENT_SECRET = '<GITHUB_CLIENT_SECRET>'
    OAUTH_AUTHORIZATION_ENDPOINT = 'https://github.com/login/oauth/authorize'
    OAUTH_TOKEN_ENDPOINT = 'https://github.com/login/oauth/access_token'
    OAUTH_CLIENT_AUTH_METHOD = CLIENT_SECRET_POST --GitHub prefers CLIENT_SECRET_POST over CLIENT_SECRET_BASIC
    OAUTH_REFRESH_TOKEN_VALIDITY = 86400 --28800 --8 hours
  )
  ENABLED = TRUE;

CREATE EXTERNAL MCP SERVER BOOTCAMP.ATP524_PRIVATE.GITHUB_ATP_MCP
  WITH DISPLAY_NAME = 'Personal GitHub MCP (ATP524)'
  URL = 'https://api.githubcopilot.com/mcp'
  API_INTEGRATION = GITHUB_ATP_MCP_INTEGRATION_ATP524;
*/

-- Instructor's shared read-only GitHub server (the README's intended one):
--   BOOTCAMP.STUDENT_ZW.GITHUB_MCP
