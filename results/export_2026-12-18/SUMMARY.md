# HW2 "Case Closed": export 2026-12-18

Source: `BOOTCAMP.ATP524_PRIVATE` (homework schema) and the objects it uses in `BOOTCAMP.ATP524` (course lab schema).
Scope was found by walking references from every procedure, agent, view, search service and semantic view in the homework schema.

## Object counts
| schema | kind | count |
| --- | --- | --- |
| LAB | cortex_search_service | 1 |
| LAB | semantic_view | 1 |
| LAB | stage | 2 |
| LAB | table | 6 |
| LAB | view | 2 |
| PRIVATE | agent | 3 |
| PRIVATE | external_mcp_server | 2 |
| PRIVATE | procedure | 13 |
| PRIVATE | table | 3 |
| PRIVATE | view | 1 |
| STUDENT_ZW | external_mcp_server | 1 |

## Every object
| schema | kind | name | rows |
| --- | --- | --- | --- |
| PRIVATE | table | COURSE_AGENT_SPAN_LOG | 17.0 |
| PRIVATE | table | HW_CASE_FILES | 4.0 |
| PRIVATE | table | HW_CASE_RUNS | 8.0 |
| PRIVATE | view | HW_REQUIRED_CASES | 4.0 |
| LAB | table | API_RESPONSES | 75.0 |
| LAB | table | COURSE_AGENT_SPAN_LOG | 13.0 |
| LAB | table | SEARCH_CORPUS | 1183.0 |
| LAB | table | SLIDE_DECKS | 8.0 |
| LAB | table | SLIDE_PAGES | 193.0 |
| LAB | table | TRANSCRIPT_CHUNKS | 981.0 |
| LAB | view | LATEST_API_RESPONSES | 3.0 |
| LAB | view | LESSONS | 184.0 |
| LAB | stage | LESSON_SLIDES | 8.0 |
| LAB | stage | SLIDE_IMAGES | 107.0 |
| PRIVATE | procedure | BUILD_HOMEWORK_PACKET() |  |
| PRIVATE | procedure | COUNT_COURSE_ITEMS(VARCHAR) |  |
| PRIVATE | procedure | FETCH_COURSE_CONTEXT(VARCHAR) |  |
| PRIVATE | procedure | GET_SLIDE_IMAGE_URL(VARCHAR, NUMBER) |  |
| PRIVATE | procedure | GET_SLIDE_URL(VARCHAR) |  |
| PRIVATE | procedure | LIST_COURSE_SLIDE_PAGES(VARCHAR) |  |
| PRIVATE | procedure | LIST_COURSE_TRANSCRIPT_TIMES(VARCHAR) |  |
| PRIVATE | procedure | LOG_COURSE_AGENT_TOOL_CALLS(VARCHAR) |  |
| PRIVATE | procedure | LOG_HOMEWORK_EVIDENCE(VARCHAR, VARCHAR) |  |
| PRIVATE | procedure | LOOKUP_COURSE_CITATION(VARCHAR) |  |
| PRIVATE | procedure | LOOKUP_COURSE_SLIDE(VARCHAR, NUMBER) |  |
| PRIVATE | procedure | LOOKUP_COURSE_SOURCE(VARCHAR) |  |
| PRIVATE | procedure | LOOKUP_COURSE_TRANSCRIPT(VARCHAR, NUMBER) |  |
| LAB | cortex_search_service | COURSE_SEARCH | 1183.0 |
| LAB | semantic_view | COURSE_CORPUS_METRICS |  |
| PRIVATE | external_mcp_server | DATAEXPERT_MCP |  |
| PRIVATE | external_mcp_server | GITHUB_ATP_MCP |  |
| STUDENT_ZW | external_mcp_server | GITHUB_MCP |  |
| PRIVATE | agent | BLOGGING_AGENT_FOR_ANNA |  |
| PRIVATE | agent | BLOGGING_WRITER_AGENT_FOR_ANNA |  |
| PRIVATE | agent | COURSE_SOURCE_SCOUT |  |

## Table checks (`verify.csv`: row count and HASH_AGG(*) at export)
| schema | table | rows | hash_agg |
| --- | --- | --- | --- |
| PRIVATE | COURSE_AGENT_SPAN_LOG | 17 | 3898260556135223872 |
| PRIVATE | HW_CASE_FILES | 4 | 812698597799080887 |
| PRIVATE | HW_CASE_RUNS | 8 | 1543187690330225846 |
| LAB | API_RESPONSES | 75 | 3335900063414423847 |
| LAB | COURSE_AGENT_SPAN_LOG | 13 | -7046561977462662508 |
| LAB | SEARCH_CORPUS | 1183 | -2640227006842382752 |
| LAB | SLIDE_DECKS | 8 | 2455174212023021503 |
| LAB | SLIDE_PAGES | 193 | -8238137072291016921 |
| LAB | TRANSCRIPT_CHUNKS | 981 | -2869271206314951618 |

## MCP servers
| source | target_name | display_name | url | integration | shared_in_source |
| --- | --- | --- | --- | --- | --- |
| BOOTCAMP.ATP524_PRIVATE.DATAEXPERT_MCP | DATAEXPERT_MCP | DataExpert Blog by Anna Patrick | https://www.dataexpert.io/api/v1/mcp | DATAEXPERT_MCP_INTEGRATION_ATP524 | False |
| BOOTCAMP.ATP524_PRIVATE.GITHUB_ATP_MCP | GITHUB_ATP_MCP | Personal GitHub MCP (ATP524) | https://api.githubcopilot.com/mcp | GITHUB_ATP_MCP_INTEGRATION_ATP524 | False |
| BOOTCAMP.STUDENT_ZW.GITHUB_MCP | GITHUB_MCP | GitHub Repositories (Read Only) | https://api.githubcopilot.com/mcp/x/repos/readonly | GITHUB_MCP_INTEGRATION | True |

Agent creation order: BLOGGING_AGENT_FOR_ANNA -> BLOGGING_WRITER_AGENT_FOR_ANNA -> COURSE_SOURCE_SCOUT

## Notes found during export
- could not copy `homework_week2/.temp/uploads/feedback_ai_agents_homework_submission3`: get: 2 items @ snow://workspace/USER$ATP524.PUBLIC."snowflake-ai-agents-homework-week-2-anna"/versions/head/.temp/upload

## Code included
| workspace folder | files |
| --- | --- |
| homework_week2 | 20 |
| ai_agents_day1_lab | 17 |
| ai_agents_day2_lab | 7 |

Stage media: 115 files listed in `stage_manifest.csv` (not in the zip).
