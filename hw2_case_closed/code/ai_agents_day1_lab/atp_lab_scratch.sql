USE ROLE ALL_USERS_ROLE;
USE WAREHOUSE compute_wh;
USE DATABASE BOOTCAMP;
USE SCHEMA ATP524;


SELECT 
record['trace_id'], record['name']
--, record_attributes['snow.ai.observability.token_count.total']
,COUNT(*) AS count
FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
    'BOOTCAMP', 'ATP524', 'BLOGGING_AGENT_ATP', 'CORTEX AGENT'
)) AS e 
GROUP BY 1,2
ORDER BY 3 DESC;

--usage of token count and per token cost; cheaper but uses more "token hungry" models even those cheaper input $ or output $ per token price. 
-- all we are asking for is summary of our own content so don't use expensive models
-- create dataset to make sure agent isn't degrading overtime
SELECT 
record['trace_id'], record['name'] 
,record_attributes['snow.ai.observability.token_count.input'] AS input_token_count
,record_attributes['snow.ai.observability.token_count.input']*3/1000000 AS input_cost
,record_attributes['snow.ai.observability.token_count.output'] AS output_token_count
,record_attributes['snow.ai.observability.token_count.output']* 15/1000000 AS output_cost
,record_attributes['snow.ai.observability.token_count.total'] AS total_token_count
,record_attributes['snow.ai.observability.token_count.input']*3/1000000 + record_attributes['snow.ai.observability.token_count.output']* 15/1000000 AS total_cost
FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
    'BOOTCAMP', 'ATP524', 'BLOGGING_AGENT_ATP', 'CORTEX AGENT'
)) AS e 