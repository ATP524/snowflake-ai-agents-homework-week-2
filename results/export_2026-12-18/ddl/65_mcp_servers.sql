-- @@ DataExpert Blog by Anna Patrick  (source: BOOTCAMP.ATP524_PRIVATE.DATAEXPERT_MCP)
CREATE EXTERNAL MCP SERVER IF NOT EXISTS <%DATABASE%>.<%PRIVATE_SCHEMA%>.DATAEXPERT_MCP
  WITH DISPLAY_NAME = 'DataExpert Blog by Anna Patrick'
  URL = 'https://www.dataexpert.io/api/v1/mcp'
  API_INTEGRATION = DATAEXPERT_MCP_INTEGRATION_ATP524;

-- @@ Personal GitHub MCP (ATP524)  (source: BOOTCAMP.ATP524_PRIVATE.GITHUB_ATP_MCP)
CREATE EXTERNAL MCP SERVER IF NOT EXISTS <%DATABASE%>.<%PRIVATE_SCHEMA%>.GITHUB_ATP_MCP
  WITH DISPLAY_NAME = 'Personal GitHub MCP (ATP524)'
  URL = 'https://api.githubcopilot.com/mcp'
  API_INTEGRATION = GITHUB_ATP_MCP_INTEGRATION_ATP524;

-- @@ GitHub Repositories (Read Only)  (source: BOOTCAMP.STUDENT_ZW.GITHUB_MCP, shared instructor server, recreated in your private schema)
CREATE EXTERNAL MCP SERVER IF NOT EXISTS <%DATABASE%>.<%PRIVATE_SCHEMA%>.GITHUB_MCP
  WITH DISPLAY_NAME = 'GitHub Repositories (Read Only)'
  URL = 'https://api.githubcopilot.com/mcp/x/repos/readonly'
  API_INTEGRATION = GITHUB_MCP_INTEGRATION;
