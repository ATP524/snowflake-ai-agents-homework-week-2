-- Account-level objects: need CREATE INTEGRATION (usually ACCOUNTADMIN). Paste secrets at run time only.

-- @@ for MCP server BOOTCAMP.ATP524_PRIVATE.DATAEXPERT_MCP (DataExpert Blog by Anna Patrick)
CREATE API INTEGRATION IF NOT EXISTS DATAEXPERT_MCP_INTEGRATION_ATP524
  API_PROVIDER = external_mcp
  API_ALLOWED_PREFIXES = ('https://www.dataexpert.io/api/v1/mcp')
  API_USER_AUTHENTICATION = (
    TYPE = OAUTH2
    OAUTH_CLIENT_ID = 'snowflake-cortex'
    OAUTH_CLIENT_SECRET = '<PASTE_DATAEXPERT_MCP_INTEGRATION_ATP524_CLIENT_SECRET>'   -- never commit the real value
    OAUTH_AUTHORIZATION_ENDPOINT = 'https://www.dataexpert.io/api/v1/mcp-oauth/authorize'
    OAUTH_TOKEN_ENDPOINT = 'https://www.dataexpert.io/api/v1/mcp-oauth/token'
    OAUTH_CLIENT_AUTH_METHOD = CLIENT_SECRET_BASIC
    OAUTH_REFRESH_TOKEN_VALIDITY = 86400
  )
  ENABLED = TRUE;

-- @@ for MCP server BOOTCAMP.ATP524_PRIVATE.GITHUB_ATP_MCP (Personal GitHub MCP (ATP524))
CREATE API INTEGRATION IF NOT EXISTS GITHUB_ATP_MCP_INTEGRATION_ATP524
  API_PROVIDER = external_mcp
  API_ALLOWED_PREFIXES = ('https://api.githubcopilot.com/mcp')
  API_USER_AUTHENTICATION = (
    TYPE = OAUTH2
    OAUTH_CLIENT_ID = 'Iv23liUiMROb9IdeNHw6'
    OAUTH_CLIENT_SECRET = '<PASTE_GITHUB_ATP_MCP_INTEGRATION_ATP524_CLIENT_SECRET>'   -- never commit the real value
    OAUTH_AUTHORIZATION_ENDPOINT = 'https://github.com/login/oauth/authorize'
    OAUTH_TOKEN_ENDPOINT = 'https://github.com/login/oauth/access_token'
    OAUTH_CLIENT_AUTH_METHOD = CLIENT_SECRET_POST
    OAUTH_REFRESH_TOKEN_VALIDITY = 86400
  )
  ENABLED = TRUE;

-- @@ for MCP server BOOTCAMP.STUDENT_ZW.GITHUB_MCP (GitHub Repositories (Read Only))
CREATE API INTEGRATION IF NOT EXISTS GITHUB_MCP_INTEGRATION
  API_PROVIDER = external_mcp
  API_ALLOWED_PREFIXES = ('https://api.githubcopilot.com/mcp/x/repos/readonly')
  API_USER_AUTHENTICATION = (
    TYPE = OAUTH2
    OAUTH_CLIENT_ID = '<YOUR_GITHUB_OAUTH_APP_CLIENT_ID>'
    OAUTH_CLIENT_SECRET = '<PASTE_GITHUB_MCP_INTEGRATION_CLIENT_SECRET>'   -- never commit the real value
    OAUTH_AUTHORIZATION_ENDPOINT = 'https://github.com/login/oauth/authorize'
    OAUTH_TOKEN_ENDPOINT = 'https://github.com/login/oauth/access_token'
    OAUTH_CLIENT_AUTH_METHOD = CLIENT_SECRET_POST
    OAUTH_REFRESH_TOKEN_VALIDITY = 86400
  )
  ENABLED = TRUE;
