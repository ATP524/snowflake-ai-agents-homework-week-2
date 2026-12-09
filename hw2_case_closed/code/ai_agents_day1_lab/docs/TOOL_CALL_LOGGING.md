# Save a tool-call trace

Snowflake records agent tool executions in [Observability](https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-monitor). This exercise copies the span timeline for one completed turn into a lab table. It includes all tool spans that Snowflake exposes for that trace, along with planning and other spans. The procedure doesn't rely on the model to remember its calls, and the total span count is **not** a tool-call count.

## 1. List all visible traces for an agent

After a playground turn, run this read-only query in a Snowsight worksheet. Replace `STUDENT_YOUR_NAME` with your schema. You don't need to install the logger.

```sql
SELECT
    e.trace:trace_id::VARCHAR AS trace_id,
    MIN(e.start_timestamp) AS started_at_utc,
    MAX(e.timestamp) AS finished_at_utc,
    COUNT(*) AS span_count
FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
    'BOOTCAMP', 'STUDENT_YOUR_NAME', 'COURSE_TOOL_DEMO', 'CORTEX AGENT'
)) AS e
WHERE e.record_type = 'SPAN'
  AND e.trace:trace_id::VARCHAR IS NOT NULL
GROUP BY 1
ORDER BY finished_at_utc DESC;
```

The query returns one row per visible trace that has span records, with no row limit. Change `COURSE_TOOL_DEMO` to `COURSE_FACT_CHECKER` to query the main lab agent. Your role needs `SNOWFLAKE.CORTEX_USER` and `MONITOR` or ownership on the agent. If the turn hasn't appeared yet, wait briefly and rerun. On a shared agent, confirm the trace belongs to your turn before using it.

In **AI & ML → Agents → your agent → Observability**, open the turn to inspect individual tool executions. `SPAN_COUNT` includes planning and other spans, so don't use it as a count of tool calls.

## 2. Set up and test the procedure

Run [04_log_course_agent_tools.sql](../sql/04_log_course_agent_tools.sql) in Snowsight after replacing the student schema and warehouse placeholders. By default the procedure reads `COURSE_TOOL_DEMO` in that schema. The calling role needs `SNOWFLAKE.CORTEX_USER`, monitoring access (`MONITOR` or ownership) on the target agent, and permission to use the procedure and warehouse and to select from and insert into `COURSE_AGENT_SPAN_LOG`. Use a lab role authorized to see the target agent's monitoring data. No unredacted telemetry grant is needed; the table stores names, IDs, and timestamps, never prompts, tool arguments, or tool results.

Finish a turn in `COURSE_TOOL_DEMO`. Find that turn's trace ID in Observability or use the discovery query in the worksheet. On a shared agent, don't assume the latest trace is yours. Then run:

```sql
CALL LOG_COURSE_AGENT_TOOL_CALLS('<completed_trace_id>');
CALL LOG_COURSE_AGENT_TOOL_CALLS('<completed_trace_id>');
```

The first call should report `logged`; a sequential repeat should report `no_new_spans` unless additional spans have arrived. `no_new_spans` alone doesn't prove that a turn had no tool calls: events might not be visible yet, the trace ID might be wrong, or the spans might already be saved. Use the timeline query in the worksheet and compare tool executions with Observability.

## 3. Attach it as an agent tool

In **Configuration → Tools → Custom tools → + Add**, select **Procedure**, choose `LOG_COURSE_AGENT_TOOL_CALLS(VARCHAR)`, set the name to `log_tool_calls`, and select your assigned warehouse. Mark `TARGET_TRACE_ID` as required.

- **Tool description:** “Save observed span metadata for a completed `COURSE_TOOL_DEMO` turn. Writes to the lab span log. Use only when I ask to save a trace and supply its exact ID. Never guess an ID or try to log the current turn.”
- **Parameter description:** “The exact trace ID of a completed `COURSE_TOOL_DEMO` turn, copied from Observability or the worksheet.”

Save the configuration and ask: “Save the tool-call trace for `<completed_trace_id>`.” Check the table to confirm the write. The logger itself runs in a later turn; it can't automatically log the current turn or intercept every call as it happens.

For the [three-versus-six tool exercise](TOOL_DESCRIPTIONS.md), keep `log_tool_calls` out of the measured configurations. Run it from SQL after each measured turn or attach it to a separate monitoring agent with the same authorized role.
