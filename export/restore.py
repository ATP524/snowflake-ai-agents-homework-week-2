"""Restore the HW2 "Case Closed" project into your own Snowflake account from results/export_<date>/.

Order: schemas -> stages -> tables + data (checked against verify.csv) -> functions -> views (retried until all
compile) -> procedures -> Cortex Search service (waits for ACTIVE) -> semantic view -> API integrations (optional)
-> external MCP servers -> agents (dependency order) -> smoke test CALL BUILD_HOMEWORK_PACKET().
Refuses to load into schemas that already hold tables. No AI calls except building the search index.

Run from the project root:  python export/restore.py
"""
import json
import os
import re
import time
from pathlib import Path

import pandas as pd

# ----------------------------------------------------------------------------- settings: replace every <...>
TARGET_ROLE = "<YOUR_ROLE>"
TARGET_WAREHOUSE = "<YOUR_WAREHOUSE>"
TARGET_DATABASE = "<YOUR_DATABASE>"
PRIVATE_SCHEMA = "<YOUR_PRIVATE_SCHEMA>"   # homework tables, tools, agents, MCP servers (source ATP524_PRIVATE)
LAB_SCHEMA = "<YOUR_LAB_SCHEMA>"           # course corpus, search service, semantic view (source ATP524)
EXPORT_DATE = None                         # None = newest results/export_<date>/ folder
BUILD_SEARCH_SERVICE = True                # indexing credits; it then refreshes daily and bills serving while it exists
CREATE_INTEGRATIONS = False                # True needs CREATE INTEGRATION (ACCOUNTADMIN) and the secrets below as env vars:
#   PASTE_DATAEXPERT_MCP_INTEGRATION_ATP524_CLIENT_SECRET, PASTE_GITHUB_ATP_MCP_INTEGRATION_ATP524_CLIENT_SECRET,
#   PASTE_GITHUB_MCP_INTEGRATION_CLIENT_SECRET, YOUR_GITHUB_OAUTH_APP_CLIENT_ID (env var name = placeholder without < >)
SKIP_MISSING_MCP = True                    # create agents without MCP servers that do not exist yet (re-add with ALTER AGENT)

ROOT = Path(__file__).resolve().parents[1]
NULL = "\\N"
TS_FMT, TS_TZ_FMT = "YYYY-MM-DD HH24:MI:SS.FF9", "YYYY-MM-DD HH24:MI:SS.FF9 TZH:TZM"


def get_session():
    try:
        from snowflake.snowpark.context import get_active_session
        return get_active_session()
    except Exception:
        from snowflake.snowpark import Session
        return Session.builder.getOrCreate()          # uses ~/.snowflake/connections.toml default connection


def q(name):
    return '"' + name.replace('"', '""') + '"'


def fill(text):
    return (text.replace("<%DATABASE%>", TARGET_DATABASE).replace("<%PRIVATE_SCHEMA%>", PRIVATE_SCHEMA)
                .replace("<%LAB_SCHEMA%>", LAB_SCHEMA).replace("<%WAREHOUSE%>", TARGET_WAREHOUSE))


def statements(path):
    """Split an exported DDL file on the blank-line-separated '-- ' headers the export writes."""
    text = path.read_text()
    return [b.strip() for b in re.split(r"\n\n(?=-- @@ )", text) if b.strip().startswith("-- @@ ")]


def restore_expr(col, dtype):
    c, t = q(col), dtype.upper()
    if t.startswith("VARIANT"):
        e = f"PARSE_JSON({c})"
    elif t.startswith(("OBJECT", "ARRAY")):
        e = f"PARSE_JSON({c})::{t}"
    elif t.startswith("VECTOR"):
        e = f"PARSE_JSON({c})::ARRAY::{t}"
    elif t.startswith("TIMESTAMP_TZ"):
        e = f"TO_TIMESTAMP_TZ({c}, '{TS_TZ_FMT}')"
    elif t.startswith("TIMESTAMP_LTZ"):
        e = f"TO_TIMESTAMP_LTZ({c}, '{TS_TZ_FMT}')"
    elif t.startswith(("TIMESTAMP", "DATETIME")):
        e = f"TO_TIMESTAMP_NTZ({c}, '{TS_FMT}')"
    elif t.startswith("BINARY"):
        e = f"TO_BINARY({c}, 'HEX')"
    else:
        e = f"{c}::{t}"
    return f"IFF({c} = '\\\\N', NULL, {e})"


def load_csv(s, path, fq, types):
    df = pd.read_csv(path, dtype=str, keep_default_na=False)
    if df.empty:
        return 0
    tmp = "RESTORE_LOAD_TMP"
    s.write_pandas(df, tmp, auto_create_table=True, table_type="temporary", overwrite=True, quote_identifiers=True)
    s.sql(f"INSERT INTO {fq} ({', '.join(q(c) for c, _ in types)}) "
          f"SELECT {', '.join(restore_expr(c, t) for c, t in types)} FROM {q(tmp)}").collect()
    s.sql(f"DROP TABLE IF EXISTS {q(tmp)}").collect()
    return len(df)


def run_all(s, stmts, label, retries=1):
    """Run statements; retry failures (dependency order) up to `retries` passes. Returns [(stmt head, error)]."""
    pending, errors = list(stmts), {}
    for _ in range(max(retries, 1)):
        failed = []
        for st in pending:
            try:
                s.sql(fill(st)).collect()
                errors.pop(st, None)
            except Exception as exc:
                failed.append(st)
                errors[st] = str(exc)[:200]
        if not failed or len(failed) == len(pending):
            break
        pending = failed
    print(f"{label}: {len(stmts) - len(errors)} of {len(stmts)} ok")
    for st, e in errors.items():
        print(f"   FAILED {st.splitlines()[0]} -> {e}")
    return errors


def main():
    unset = [k for k, v in dict(TARGET_ROLE=TARGET_ROLE, TARGET_WAREHOUSE=TARGET_WAREHOUSE, TARGET_DATABASE=TARGET_DATABASE,
                                PRIVATE_SCHEMA=PRIVATE_SCHEMA, LAB_SCHEMA=LAB_SCHEMA).items() if "<" in v]
    if unset:
        raise SystemExit(f"Set these first in export/restore.py: {', '.join(unset)}")
    exports = sorted((ROOT / "results").glob("export_*"))
    res = ROOT / "results" / f"export_{EXPORT_DATE}" if EXPORT_DATE else exports[-1]
    ddl = res / "ddl"
    types = json.loads((ddl / "column_types.json").read_text())
    verify = pd.read_csv(res / "verify.csv")

    s = get_session()
    s.sql(f"USE ROLE {TARGET_ROLE}").collect()
    s.sql(f"USE WAREHOUSE {TARGET_WAREHOUSE}").collect()
    s.sql(f"CREATE DATABASE IF NOT EXISTS {TARGET_DATABASE}").collect()
    for sch in (LAB_SCHEMA, PRIVATE_SCHEMA):
        s.sql(f"CREATE SCHEMA IF NOT EXISTS {TARGET_DATABASE}.{sch}").collect()
        n = s.sql(f"SELECT COUNT(*) FROM {TARGET_DATABASE}.information_schema.tables "
                  f"WHERE table_schema = '{sch.upper()}'").collect()[0][0]
        if n:
            raise SystemExit(f"{TARGET_DATABASE}.{sch} already holds {n} tables/views. Restore into empty schemas.")
    print(f"Restoring {res.name} into {TARGET_DATABASE}.{LAB_SCHEMA} + {TARGET_DATABASE}.{PRIVATE_SCHEMA}")

    # stages (lab schema: unqualified names)
    s.sql(f"USE SCHEMA {TARGET_DATABASE}.{LAB_SCHEMA}").collect()
    run_all(s, statements(ddl / "20_stages.sql"), "stages")

    # tables + data
    run_all(s, statements(ddl / "10_tables.sql"), "tables")
    checks = []
    for stem, t in types.items():
        if t["kind"] != "table":
            continue
        sch = PRIVATE_SCHEMA if t["schema"] == "PRIVATE" else LAB_SCHEMA
        fq = f"{TARGET_DATABASE}.{sch}.{q(t['name'])}"
        loaded = sum(load_csv(s, res / "tables" / f, fq, t["columns"]) for f in t["files"])
        got = s.sql(f"SELECT COUNT(*) FROM {fq}").collect()[0][0]
        want = verify[(verify["schema"] == t["schema"]) & (verify["table"] == t["name"])]["rows"]
        checks.append({"table": f"{t['schema']}.{t['name']}", "csv_rows": loaded, "table_rows": got,
                       "source_rows": int(want.iloc[0]) if len(want) else None,
                       "ok": got == loaded and (len(want) == 0 or got == int(want.iloc[0]))})
    checks = pd.DataFrame(checks)
    print(checks.to_string(index=False))
    if not checks.ok.all():
        raise SystemExit("row counts differ from the export; stopping")

    run_all(s, statements(ddl / "25_functions.sql"), "functions")
    run_all(s, statements(ddl / "30_views.sql"), "views", retries=10)
    run_all(s, statements(ddl / "40_procedures.sql"), "procedures")

    if BUILD_SEARCH_SERVICE:
        s.sql(f"USE SCHEMA {TARGET_DATABASE}.{LAB_SCHEMA}").collect()
        if not run_all(s, statements(ddl / "50_search_services.sql"), "search services"):
            for _ in range(60):
                svc = [r.as_dict() for r in s.sql(f"SHOW CORTEX SEARCH SERVICES IN SCHEMA {TARGET_DATABASE}.{LAB_SCHEMA}").collect()]
                if all(v["indexing_state"] == "ACTIVE" and v["serving_state"] == "ACTIVE" for v in svc):
                    break
                time.sleep(10)
            print("search services:", [(v["name"], v["indexing_state"], v["serving_state"], v["source_data_num_rows"]) for v in svc])
    run_all(s, statements(ddl / "55_semantic_views.sql"), "semantic views")

    if CREATE_INTEGRATIONS:
        ints = []
        for st in statements(ddl / "60_api_integrations.sql"):
            for ph in re.findall(r"<((?:PASTE|YOUR)_[A-Z0-9_]+)>", st):
                val = os.environ.get(ph)
                if not val:
                    raise SystemExit(f"set env var {ph} or set CREATE_INTEGRATIONS = False")
                st = st.replace(f"<{ph}>", val.strip().replace("'", "''"))
            ints.append(st)
        run_all(s, ints, "API integrations")
    s.sql(f"USE SCHEMA {TARGET_DATABASE}.{PRIVATE_SCHEMA}").collect()
    mcp_errors = run_all(s, statements(ddl / "65_mcp_servers.sql"), "external MCP servers")
    have_mcp = {r["name"].upper() for r in s.sql(f"SHOW EXTERNAL MCP SERVERS IN SCHEMA {TARGET_DATABASE}.{PRIVATE_SCHEMA}").collect()}

    # agents: from the JSON specs, in dependency order
    order = json.loads((ddl / "agent_order.json").read_text())
    skipped = []
    for name in order:
        a = json.loads(fill((ddl / "agents" / f"{name}.json").read_text()))
        spec = a["agent_spec"]
        if SKIP_MISSING_MCP and spec.get("mcp_servers"):
            keep = [m for m in spec["mcp_servers"] if m["server_spec"]["name"].split(".")[-1].upper() in have_mcp]
            skipped += [f"{name}: {m['server_spec']['name']}" for m in spec["mcp_servers"] if m not in keep]
            spec["mcp_servers"] = keep
        parts = [f"CREATE AGENT IF NOT EXISTS {TARGET_DATABASE}.{PRIVATE_SCHEMA}.{name}"]
        if a.get("comment") and a["comment"] != "None":
            parts.append(f"COMMENT = '{a['comment'].replace(chr(39), chr(39) * 2)}'")
        if a.get("profile"):
            parts.append(f"PROFILE = '{a['profile'].replace(chr(39), chr(39) * 2)}'")
        parts.append(f"FROM SPECIFICATION $$\n{json.dumps(spec, indent=2)}\n$$")
        try:
            s.sql("\n".join(parts)).collect()
            print(f"agent {name}: ok")
        except Exception as exc:
            print(f"agent {name}: FAILED {str(exc)[:200]}")
    if skipped:
        print("MCP servers left off agents (create the server, then ALTER AGENT ... ADD MCP_SERVER):", skipped)

    # smoke test: the packet builder reads the restored evidence rows
    try:
        pkt = s.sql(f"CALL {TARGET_DATABASE}.{PRIVATE_SCHEMA}.BUILD_HOMEWORK_PACKET()").collect()[0][0]
        p = json.loads(pkt)
        print(f"BUILD_HOMEWORK_PACKET: schema_version {p.get('schema_version')}, {len(p.get('cases', []))} cases")
    except Exception as exc:
        print(f"BUILD_HOMEWORK_PACKET smoke test FAILED: {str(exc)[:200]}")
    print("Done. Next: manual_steps.md (OAuth Connect for each MCP server).")


if __name__ == "__main__":
    main()
