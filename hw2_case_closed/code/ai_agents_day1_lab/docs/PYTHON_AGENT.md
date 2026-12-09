# Optional: run the Python agent

This version searches the Day 2 `COURSE_SEARCH` service and uses `AI_COMPLETE` to plan follow-up searches and write a blog pitch. It does not run the Snowsight agent's skills or Web search.

Finish [Day 2, step 7](https://github.com/DataExpert-io/unstructured-data-day-2/blob/HEAD/sql/07_cortex_search.sql), or use an instructor-shared service. Set up a [named Snowflake connection](https://docs.snowflake.com/en/developer-guide/python-connector/python-connector-connect#connecting-using-the-connections-toml-file) in `~/.snowflake/connections.toml` or the location your connector uses:

```toml
[bootcamp]
account = "your_org-your_account"
user = "your_username"
authenticator = "externalbrowser"
role = "ALL_USERS_ROLE"
warehouse = "YOUR_ASSIGNED_WAREHOUSE"
```

Use your account's authentication method. The connection role needs `USAGE` on the search service and its database and schema, warehouse access, and permission to call `AI_COMPLETE`. Keep credentials out of the lab folder.

From the lab root, with Python 3.11 or 3.12:

```sh
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
python python/blog_agent.py --connection bootcamp --schema STUDENT_YOUR_NAME
```

Use `--database`, `--service`, or `--model` to override `BOOTCAMP`, `COURSE_SEARCH`, or `claude-sonnet-4-5`. Use `--source-type slide`, `transcript`, or `faq` to restrict retrieval. `--top-k` changes the number of excerpts requested (default: 6).

Enter these one at a time:

```text
Pitch three blog posts about parsing PDFs in Snowflake for analytics engineers. Give each a working title, angle, and outline.
Take the second idea and turn it into one pitch for someone new to AI_PARSE_DOCUMENT. Include one practical example and flag anything the course sources don't establish.
/query
/save pdf-parsing-pitch
/quit
```

`/query` shows the search behind the latest successful response. In [the Python agent](../python/blog_agent.py), the first message goes straight to search. On follow-ups, a planning call uses recent chat history to rewrite the message into a standalone search query. The writing call receives that turn's excerpts, and Python appends the search metadata as citations. Citation numbers can change between turns, and a valid number does not guarantee the passage supports the claim.

Chat history is kept in memory. `/save` writes the latest successful response to `blog_candidates/` without overwriting an existing candidate. Live chat can incur Cortex and warehouse costs.

Run the offline tests from the lab root:

```sh
python -m unittest discover -s tests -v
```
