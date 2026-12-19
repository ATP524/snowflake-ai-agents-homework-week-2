# Trusted service records for Sections C and D (question 5576)

## Source of these records

The rows below were written by Snowflake, not by me. They come from Snowflake's
Cortex Agent observability log for the agent that filed the homework,
`BOOTCAMP.ATP524_PRIVATE.BLOGGING_WRITER_AGENT_FOR_ANNA`. Each row is a span
Snowflake recorded when the agent called a tool.

`start_timestamp` is stored as TIMESTAMP_NTZ in UTC. Anyone with access can
rerun this query (query ID `01c8d907-010d-e4fc-0000-33eb09e1d522`):

```sql
SELECT e.start_timestamp::VARCHAR AS start_utc,
       e.trace:trace_id::VARCHAR AS trace_id,
       COALESCE(e.record_attributes:"snow.ai.observability.agent.tool.server_mcp.name",
                e.record_attributes:"snow.ai.observability.agent.tool.custom_tool.name")::VARCHAR AS tool,
       COALESCE(e.record_attributes:"snow.ai.observability.agent.tool.server_mcp.status",
                e.record_attributes:"snow.ai.observability.agent.tool.custom_tool.status")::VARCHAR AS status,
       COALESCE(e.record_attributes:"snow.ai.observability.agent.tool.server_mcp.request_id",
                e.record_attributes:"snow.ai.observability.agent.tool.custom_tool.request_id")::VARCHAR AS request_id
FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_OBSERVABILITY_EVENTS(
        'BOOTCAMP','ATP524_PRIVATE','BLOGGING_WRITER_AGENT_FOR_ANNA','CORTEX AGENT')) e
WHERE e.record_type = 'SPAN'
  AND (e.record:name::VARCHAR ILIKE 'ServerMCPTool%' OR e.record:name::VARCHAR ILIKE 'ToolCall-build%')
ORDER BY e.start_timestamp;
```

## Calls (2026-12-04, UTC)

Every call returned `SUCCESS` with code `200`. The MCP server is
`DataExpert Blog by Anna Patrick` (`BOOTCAMP.ATP524_PRIVATE.DATAEXPERT_MCP`).

| # | UTC | Trace (chat) | Tool | Request ID |
| --- | --- | --- | --- | --- |
| 1 | 03:36:14 | …1855eaff4bc3f885 | build_homework_packet | 22270eb3-0f11-4b34-971b-b9b8c9a37af0 |
| 2 | 03:36:21 | …1855eaff4bc3f885 | list_assignments | 22270eb3-… |
| 3 | 03:37:30 | …1855eaff4bc3f885 | **submit_homework** (filing 1: packet only) | 22270eb3-… |
| 4 | 03:41:43 | …8247a70856e59dcf | build_homework_packet | 1d073d3e-63c8-4330-ae7d-ad51ebca02f9 |
| 5 | 03:42:51 | …8247a70856e59dcf | **submit_homework** (identical retry: packet only) | 1d073d3e-… |
| 6 | 04:01:31 | …54bb7dec1a34c7d9 | build_homework_packet | c242ec79-3a13-43d3-9b27-a2422e96dbcd |
| 7 | 04:01:40 | …54bb7dec1a34c7d9 | list_assignments | c242ec79-… |
| 8 | 04:03:11 | …028374ff3c01455d | build_homework_packet | 7036fbe8-2066-459a-8a78-b39ef4c9b9b9 |
| 9 | 04:03:55 | …54bb7dec1a34c7d9 | **submit_homework** (packet + evidence files + notes) | c242ec79-… |
| 10 | 04:05:23 | …028374ff3c01455d | **submit_homework** (packet + evidence files + notes) | 7036fbe8-… |

## Attempt history

This history combines the calls above, the DataExpert submission record
(`attempts: 3`, `last_submitted_at: 2026-12-04T04:05:43Z`) and the Discord DMs.

| Attempt | Filed by | What happened |
| --- | --- | --- |
| #1 | Rows 3 and 5 | Row 3 filed the packet: `pending_approval`, attempt 1, `packet.json` 25,352 bytes, deadline 2026-12-05 03:37:32 UTC. Row 5 sent the same packet again before approval. It returned attempt 1 again and the same 25,352 bytes, and it replaced row 3's unanswered request (new deadline 03:42:54). I approved it. DataExpert recorded `attempts: 1`, last submitted 03:43:53 UTC. |
| #2 | Row 9 | Packet plus `EVIDENCE.md` and `05_packet_builder.md`, sent from a separate chat. Discord shows attempt #2 as Submitted. |
| #3 | Row 10 | Same files, sent from another chat: `pending_approval`, attempt 3, about 45,029 bytes in total. DataExpert's last submission is 04:05:43 UTC. |
| #4 | Later call, after this log was pulled | Packet plus `EVIDENCE.md`, `MCP_CALL_LOG.md`, `05_packet_builder.md` and the notes. Discord shows it as Submitted, 50.1 KB, 5 files, with the approval note (`discord.png`). |

**Correction.** An earlier version of this file said rows 9 and 10 were one
network-interrupted filing plus a resend. That was wrong. They are two separate
requests from two different chats, and they became attempts #2 and #3. The
earlier version also showed every time 8 hours late, because of a time-zone
conversion error. The times above are the stored UTC values.

## What this shows for the retry test

The retry test is rows 3 and 5, both made before any approval. They sent the
same packet (25,352 bytes), and the builder's output is deterministic: two
builds from the same rows give the same hash, `-3572683737670311000` (TEST 2).
The server returned attempt 1 both times, and after approval DataExpert recorded
a single attempt. Attempts #2 and #3 were later, deliberate resubmissions that
added evidence files. They were not retries of the identical packet.

The packet size varies slightly between filings (25,352 bytes for #1, about
25,119 bytes for #3). This is because the agent writes the JSON out itself each
time, and its spacing differs. The packet content comes from the same unchanged
evidence rows.

## Server vocabulary (pending_approval vs pending_review)

The tool schema the server publishes for `submit_homework` reads:

> "Returns immediately with outcome "pending_approval": nothing is submitted or
> graded until they press Approve within 24 hours. … A new request for the same
> assignment replaces any unanswered one."

The server returns no receipt ID or version. Its equivalents are
`pending_approval`, the attempt number, and the rule that an unanswered request
is replaced.

## Limits of these records

- Snowflake logs the tool name, status and request ID. It does not log the
  server's response body. The status and attempt values come from the agent's
  relay of each response. The trace screenshot `submit_homework.png` shows the `submit_homework` call
  succeeding and its request ID (`7036fbe8-…`, row 10). It does not show the
  response body, because Snowflake collapses or redacts it.
- Approval is recorded by Discord and DataExpert, not by Snowflake. See
  `discord.png`: the bot's DM for attempt #4 shows Submitted, the 5 files, a
  size of 50.1 KB and the approval note.
