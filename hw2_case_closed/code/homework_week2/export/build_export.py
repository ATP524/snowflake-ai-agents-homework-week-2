"""HW2 "Case Closed" project export.

Packages everything needed to rebuild the Snowflake AI Agents week 2 homework in another account into ONE zip:
  * code from the three agent workspaces (homework, AI agents day 1 lab, AI agents day 2 lab)
  * every Snowflake object the homework uses, found by walking references from BOOTCAMP.ATP524_PRIVATE:
    tables (+ data), views, stages (definition + file manifest), procedures, the Cortex Search service,
    the semantic view, external MCP servers + their API integrations (secrets never exported), and agents
  * checks: column_types.json (exact types), verify.csv (row count + HASH_AGG per table), MANIFEST.md (md5 per file)
  * restore.py, prerequisites.md, manual_steps.md, SUMMARY.md

Follows the day 2 lab / HW1 export (export_lib.py, hw1_export.ipynb): all-text CSV with \\N for NULL and JSON for
semi-structured / VECTOR columns, CSVs split above 20 MB for GitHub, zip built in /tmp, PUT to a dated stage folder
and checked by size + MD5. Adds: agents, MCP servers, API integrations, semantic view, two-schema retargeting, a
secret scan of every text file in the zip. No AI calls.

Run: python export/build_export.py   (Snowsight workspace sandbox / notebook, or locally with a Snowpark connection)
"""
import csv
import datetime as dt
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import zipfile
from pathlib import Path

import pandas as pd

# ----------------------------------------------------------------------------- settings
PROJECT = "hw2_case_closed"
EXPORT_DATE = dt.date.today().isoformat()
DATABASE = "BOOTCAMP"
PRIVATE_SCHEMA = "ATP524_PRIVATE"       # homework schema: evidence tables, tools, agents, MCP servers
LAB_SCHEMA = "ATP524"                   # course lab schema: corpus, search service, semantic view, stages
ROLE, WAREHOUSE = "AI_AGENTS_ATP524", "COMPUTE_WH"
EXPORT_STAGE = "HW2_EXPORT_STAGE"       # created in PRIVATE_SCHEMA
# Workspaces whose files go in code/<folder>/ (folder name -> workspace FQN)
WORKSPACES = {
    "homework_week2": 'USER$ATP524.PUBLIC."snowflake-ai-agents-homework-week-2-anna"',
    "ai_agents_day1_lab": 'USER$ATP524.PUBLIC."snowflake-ai-agents-day-1-lab-anna"',
    "ai_agents_day2_lab": 'USER$ATP524.PUBLIC."snowflake-ai-agents-day-2-lab-anna"',
}
# Where the finished zip is also copied for one-click download (workspace path)
DELIVER_TO = ('USER$ATP524.PUBLIC."snowflake-ai-agents-homework-week-2-anna"', "/export/")
SKIP_CODE = re.compile(r"(^|/)(\.git/|\.ipynb_checkpoints/|__pycache__/|export/hw2_case_closed_.*\.zip$)")
SPLIT_OVER_BYTES = 20_000_000
NULL = "\\N"
TS_FMT, TS_TZ_FMT = "YYYY-MM-DD HH24:MI:SS.FF9", "YYYY-MM-DD HH24:MI:SS.FF9 TZH:TZM"
# Secret patterns: anything matching is replaced with a placeholder before it enters the zip
SECRET_PATTERNS = [
    (re.compile(r"(OAUTH_CLIENT_SECRET\s*=\s*')(?!<)[^']+(')", re.I), r"\1<REDACTED_CLIENT_SECRET>\2"),
    (re.compile(r"sk-de-[A-Za-z0-9_\-]{8,}"), "<REDACTED_DATAEXPERT_KEY>"),
    (re.compile(r"\b(ghp|gho|ghu|ghs|github_pat)_[A-Za-z0-9_]{20,}"), "<REDACTED_GITHUB_TOKEN>"),
    (re.compile(r"(?i)(password\s*=\s*')[^'<]+(')"), r"\1<REDACTED_PASSWORD>\2"),
]


# ----------------------------------------------------------------------------- session
def get_session():
    try:
        from snowflake.snowpark.context import get_active_session
        return get_active_session()
    except Exception:
        from snowflake.snowpark import Session
        tok = os.environ.get("SNOWFLAKE_TOKEN_FILE_PATH", "/snowflake/session/token")
        return Session.builder.configs(dict(
            account=os.environ["SNOWFLAKE_ACCOUNT"], host=os.environ.get("SNOWFLAKE_HOST"),
            authenticator="oauth", token=open(tok).read().strip(),
            role=ROLE, warehouse=WAREHOUSE, database=DATABASE)).create()


def rows(s, sql):
    return [r.as_dict() for r in s.sql(sql).collect()]


def q(name):
    return '"' + name.replace('"', '""') + '"'


# ----------------------------------------------------------------------------- data export (same format as export_lib.py)
def column_types(s, fq, kind="table"):
    return [(r["name"], r["type"]) for r in rows(s, f"DESCRIBE {'VIEW' if kind == 'view' else 'TABLE'} {fq}")
            if r.get("kind", "COLUMN") == "COLUMN"]


def export_expr(col, dtype):
    c, t = q(col), dtype.upper()
    if t.startswith(("VARIANT", "OBJECT", "ARRAY")):
        e = f"TO_JSON({c})"
    elif t.startswith("VECTOR"):
        e = f"TO_JSON({c}::ARRAY)"
    elif t.startswith(("TIMESTAMP_TZ", "TIMESTAMP_LTZ")):
        e = f"TO_VARCHAR({c}, '{TS_TZ_FMT}')"
    elif t.startswith(("TIMESTAMP", "DATETIME")):
        e = f"TO_VARCHAR({c}, '{TS_FMT}')"
    elif t.startswith("BINARY"):
        e = f"TO_VARCHAR({c}, 'HEX')"
    elif t.startswith(("FLOAT", "DOUBLE", "REAL")):
        e = f"TO_VARCHAR({c}, 'TM9')"
    else:
        e = f"{c}::VARCHAR"
    return f"IFF({c} IS NULL, '\\\\N', {e}) AS {c}"


def export_relation(s, fq, kind, out_dir, file_stem):
    types = column_types(s, fq, kind)
    df = s.sql(f"SELECT {', '.join(export_expr(c, t) for c, t in types)} FROM {fq}").to_pandas()
    path = out_dir / f"{file_stem}.csv"
    df.to_csv(path, index=False, quoting=csv.QUOTE_ALL)
    names = [path.name]
    if path.stat().st_size > SPLIT_OVER_BYTES:
        parts = -(-path.stat().st_size // SPLIT_OVER_BYTES)
        path.unlink()
        step, names = -(-len(df) // parts), []
        for i in range(parts):
            p = out_dir / f"{file_stem}.part{i + 1:02d}.csv"
            df.iloc[i * step:(i + 1) * step].to_csv(p, index=False, quoting=csv.QUOTE_ALL)
            names.append(p.name)
    return len(df), types, names


def ddl(s, kind, fq):
    return s.sql(f"SELECT GET_DDL('{kind}', '{fq}', TRUE)").collect()[0][0].rstrip().rstrip(";") + ";"


# ----------------------------------------------------------------------------- scope: walk references from the homework schema
def discover(s):
    """Return {schema: {kind: set(names)}} for everything the homework schema uses, plus raw texts for reference scans."""
    scope = {PRIVATE_SCHEMA: {}, LAB_SCHEMA: {}}
    add = lambda sch, kind, name: scope.setdefault(sch, {}).setdefault(kind, set()).add(name.upper())
    texts = {}

    for r in rows(s, f"SHOW OBJECTS IN SCHEMA {DATABASE}.{PRIVATE_SCHEMA}"):
        add(PRIVATE_SCHEMA, "view" if r["kind"] == "VIEW" else "table", r["name"])
    procs = {}
    for r in rows(s, f"SHOW USER PROCEDURES IN SCHEMA {DATABASE}.{PRIVATE_SCHEMA}"):
        sig = re.sub(r"\s+RETURN.*$", "", re.sub(r"DEFAULT\s+", "", r["arguments"]))
        procs[sig] = ddl(s, "PROCEDURE", f"{DATABASE}.{PRIVATE_SCHEMA}.{sig}")
        texts[f"procedure {sig}"] = procs[sig]
    agents = {}
    for r in rows(s, f"SHOW AGENTS IN SCHEMA {DATABASE}.{PRIVATE_SCHEMA}"):
        d = rows(s, f"DESCRIBE AGENT {DATABASE}.{PRIVATE_SCHEMA}.{q(r['name'])}")[0]
        agents[r["name"]] = d
        texts[f"agent {r['name']}"] = json.dumps(d, default=str)
    mcp = {}
    for r in rows(s, f"SHOW EXTERNAL MCP SERVERS IN SCHEMA {DATABASE}.{PRIVATE_SCHEMA}"):
        mcp[f"{DATABASE}.{PRIVATE_SCHEMA}.{r['name']}"] = r

    # MCP servers attached by agents but living elsewhere (e.g. the instructor's shared GitHub server)
    for name, d in agents.items():
        for m in (json.loads(d.get("agent_spec") or "{}").get("mcp_servers") or []):
            fq = m.get("server_spec", {}).get("name", "").upper()
            if fq and fq not in mcp:
                db_, sch_, n_ = fq.split(".")
                try:
                    mcp[fq] = rows(s, f"SHOW EXTERNAL MCP SERVERS LIKE '{n_}' IN SCHEMA {db_}.{sch_}")[0]
                except Exception:
                    mcp[fq] = {"name": n_, "database_name": db_, "schema_name": sch_, "missing": True}

    # Lab-schema objects named in procedures / agents, then recurse through view and semantic-view references
    lab_objs = {r["name"].upper(): r["kind"] for r in rows(s, f"SHOW OBJECTS IN SCHEMA {DATABASE}.{LAB_SCHEMA}")}
    lab_svcs = {r["name"].upper() for r in rows(s, f"SHOW CORTEX SEARCH SERVICES IN SCHEMA {DATABASE}.{LAB_SCHEMA}")}
    lab_sems = {r["name"].upper() for r in rows(s, f"SHOW SEMANTIC VIEWS IN SCHEMA {DATABASE}.{LAB_SCHEMA}")}
    lab_stages = {r["name"].upper() for r in rows(s, f"SHOW STAGES IN SCHEMA {DATABASE}.{LAB_SCHEMA}")}
    lab_funcs = {r["name"].upper() for r in rows(s, f"SHOW USER FUNCTIONS IN SCHEMA {DATABASE}.{LAB_SCHEMA}")}

    def scan(text):
        found = set()
        for name in lab_objs.keys() | lab_svcs | lab_sems | lab_stages | lab_funcs:
            if re.search(rf"(?<![A-Za-z0-9_$]){re.escape(name)}(?![A-Za-z0-9_$])", text, re.I):
                found.add(name)
        return found

    pending = set()
    for t in texts.values():
        pending |= scan(t)
    seen = set()
    while pending:
        n = pending.pop()
        if n in seen:
            continue
        seen.add(n)
        if n in lab_sems:
            add(LAB_SCHEMA, "semantic_view", n)
            text = ddl(s, "SEMANTIC_VIEW", f"{DATABASE}.{LAB_SCHEMA}.{n}")
        elif n in lab_svcs:
            add(LAB_SCHEMA, "search_service", n)
            text = rows(s, f"SHOW CORTEX SEARCH SERVICES LIKE '{n}' IN SCHEMA {DATABASE}.{LAB_SCHEMA}")[0]["definition"]
        elif n in lab_stages:
            add(LAB_SCHEMA, "stage", n)
            continue
        elif n in lab_funcs:
            add(LAB_SCHEMA, "function", n)
            continue
        elif lab_objs.get(n) == "VIEW":
            add(LAB_SCHEMA, "view", n)
            text = ddl(s, "VIEW", f"{DATABASE}.{LAB_SCHEMA}.{n}")
        elif lab_objs.get(n) == "TABLE":
            add(LAB_SCHEMA, "table", n)
            continue
        else:
            continue
        texts[f"lab {n}"] = text
        pending |= scan(text) - seen
    return scope, procs, agents, mcp, texts


# ----------------------------------------------------------------------------- DDL builders for objects GET_DDL does not cover
def stage_ddl(r):
    enc = "SNOWFLAKE_SSE" if "NO CSE" in (r.get("type") or "") else "SNOWFLAKE_FULL"
    d = "TRUE" if r.get("directory_enabled") == "Y" else "FALSE"
    return f"CREATE STAGE IF NOT EXISTS {r['name']}\n    DIRECTORY = (ENABLE = {d})\n    ENCRYPTION = (TYPE = '{enc}');"


def search_ddl(d):
    return (f"CREATE OR REPLACE CORTEX SEARCH SERVICE {d['name']}\n    ON {d['search_column']}\n"
            f"    ATTRIBUTES {d['attribute_columns']}\n    WAREHOUSE = <%WAREHOUSE%>\n"
            f"    TARGET_LAG = '{d['target_lag']}'\n    EMBEDDING_MODEL = '{d['embedding_model']}'\nAS\n{d['definition']};")


def integration_ddl(s, name):
    """CREATE API INTEGRATION text from DESCRIBE, with the client secret left as a placeholder."""
    props = {r["property"]: r["property_value"] for r in rows(s, f"DESCRIBE API INTEGRATION {name}")}
    auth = dict(kv.split("=", 1) for kv in re.findall(r"([A-Z_]+=[^,}]*)", props.get("API_USER_AUTHENTICATION", "")))
    lines = [f"CREATE API INTEGRATION IF NOT EXISTS {name}",
             f"  API_PROVIDER = {props.get('API_PROVIDER', 'EXTERNAL_MCP').lower()}",
             f"  API_ALLOWED_PREFIXES = ('{props.get('API_ALLOWED_PREFIXES', '')}')"]
    if auth:
        lines += ["  API_USER_AUTHENTICATION = (", "    TYPE = OAUTH2",
                  f"    OAUTH_CLIENT_ID = '{auth.get('OAUTH_CLIENT_ID', '<CLIENT_ID>')}'",
                  f"    OAUTH_CLIENT_SECRET = '<PASTE_{name}_CLIENT_SECRET>'   -- never commit the real value"]
        for k in ("OAUTH_AUTHORIZATION_ENDPOINT", "OAUTH_TOKEN_ENDPOINT"):
            if auth.get(k, "null") != "null":
                lines.append(f"    {k} = '{auth[k]}'")
        if auth.get("OAUTH_CLIENT_AUTH_METHOD", "null") != "null":
            lines.append(f"    OAUTH_CLIENT_AUTH_METHOD = {auth['OAUTH_CLIENT_AUTH_METHOD']}")
        if auth.get("OAUTH_REFRESH_TOKEN_VALIDITY", "null") != "null":
            lines.append(f"    OAUTH_REFRESH_TOKEN_VALIDITY = {auth['OAUTH_REFRESH_TOKEN_VALIDITY']}")
        lines.append("  )")
    lines.append("  ENABLED = TRUE;")
    return "\n".join(lines), props


def agent_ddl(name, d):
    profile = (d.get("profile") or "").replace("'", "''")
    comment = (d.get("comment") or "")
    spec = json.dumps(json.loads(d.get("agent_spec") or "{}"), indent=2)
    out = [f"CREATE AGENT IF NOT EXISTS {name}"]
    if comment and comment != "None":
        out.append(f"  COMMENT = '{comment.replace(chr(39), chr(39) * 2)}'")
    if profile:
        out.append(f"  PROFILE = '{profile}'")
    out.append(f"  FROM SPECIFICATION\n$$\n{spec}\n$$;")
    return "\n".join(out)


def agent_order(agents):
    """Agents called by another agent's tools (DATA_AGENT_RUN, agent tool resources) are created first."""
    deps = {n: {m for m in agents if m != n and re.search(rf"\b{m}\b", json.dumps(d, default=str), re.I)}
            for n, d in agents.items()}
    order = []
    while deps:
        ready = sorted(n for n, ds in deps.items() if not (ds - set(order)))
        ready = ready or sorted(deps)[:1]          # cycle: break it deterministically
        order += ready
        for n in ready:
            deps.pop(n)
    return order


# ----------------------------------------------------------------------------- placeholders / secrets
def templatize(text):
    """Replace account-specific names with placeholders that restore.py fills in."""
    text = re.sub(rf"\b{DATABASE}\s*\.\s*{PRIVATE_SCHEMA}\s*\.", "<%DATABASE%>.<%PRIVATE_SCHEMA%>.", text, flags=re.I)
    text = re.sub(rf"\b{DATABASE}\s*\.\s*{LAB_SCHEMA}\s*\.", "<%DATABASE%>.<%LAB_SCHEMA%>.", text, flags=re.I)
    text = re.sub(r"\bBOOTCAMP\s*\.\s*STUDENT_ZW\s*\.GITHUB_MCP\b", "<%DATABASE%>.<%PRIVATE_SCHEMA%>.GITHUB_MCP", text, flags=re.I)
    text = re.sub(rf"(['\"]warehouse['\"]\s*:\s*['\"]){WAREHOUSE}(['\"])", r"\1<%WAREHOUSE%>\2", text, flags=re.I)
    return text


def redact(text):
    hits = 0
    for pat, rep in SECRET_PATTERNS:
        text, n = pat.subn(rep, text)
        hits += n
    return text, hits


# ----------------------------------------------------------------------------- main
def main():
    s = get_session()
    s.sql(f"USE ROLE {ROLE}").collect()
    s.sql(f"USE WAREHOUSE {WAREHOUSE}").collect()
    root = Path("/tmp") / f"{PROJECT}_{EXPORT_DATE}"
    shutil.rmtree(root, ignore_errors=True)
    out = root / "results" / f"export_{EXPORT_DATE}"
    for sub in ("tables", "views", "ddl", "ddl/agents"):
        (out / sub).mkdir(parents=True, exist_ok=True)

    scope, procs, agents, mcp, texts = discover(s)
    inventory, types, verify, files, notes = [], {}, [], [], []

    # 1. Tables (data) and views (definition + what they showed at export)
    table_ddl, view_ddl = [], {PRIVATE_SCHEMA: [], LAB_SCHEMA: []}
    for sch in (PRIVATE_SCHEMA, LAB_SCHEMA):
        key = "PRIVATE" if sch == PRIVATE_SCHEMA else "LAB"
        for kind in ("table", "view"):
            for name in sorted(scope[sch].get(kind, ())):
                fq = f"{DATABASE}.{sch}.{name}"
                stem = f"{key}__{name}"
                n, cols, fnames = export_relation(s, fq, kind, out / f"{kind}s", stem)
                types[stem] = {"schema": key, "name": name, "kind": kind, "columns": cols, "files": fnames}
                text = ddl(s, kind.upper(), fq)
                (table_ddl if kind == "table" else view_ddl[sch]).append(f"-- @@ {key}: {name}\n{templatize(text)}")
                if kind == "table":
                    h = s.sql(f"SELECT COUNT(*), HASH_AGG(*) FROM {fq}").collect()[0]
                    verify.append({"schema": key, "table": name, "rows": h[0], "hash_agg": str(h[1])})
                inventory.append({"schema": key, "kind": kind, "name": name, "rows": n})
                files.append({"file": ", ".join(f"{kind}s/{f}" for f in fnames), "rows": n})
    (out / "ddl" / "10_tables.sql").write_text("\n\n".join(table_ddl) + "\n")
    # lab views first (private views and procedures may read them); restore retries until all compile
    (out / "ddl" / "30_views.sql").write_text("\n\n".join(view_ddl[LAB_SCHEMA] + view_ddl[PRIVATE_SCHEMA]) + "\n")

    # 2. Stages: definition + file manifest (binary media are not in the zip; see manual_steps.md)
    stage_sql, manifest = [], []
    for name in sorted(scope[LAB_SCHEMA].get("stage", ())):
        r = rows(s, f"SHOW STAGES LIKE '{name}' IN SCHEMA {DATABASE}.{LAB_SCHEMA}")[0]
        stage_sql.append(f"-- @@ LAB: {name}\n{stage_ddl(r)}")
        if r.get("directory_enabled") == "Y":
            s.sql(f"ALTER STAGE {DATABASE}.{LAB_SCHEMA}.{name} REFRESH").collect()
            for f in rows(s, f"SELECT relative_path, size, md5 FROM DIRECTORY(@{DATABASE}.{LAB_SCHEMA}.{name}) ORDER BY 1"):
                manifest.append({"stage": name, "relative_path": f["RELATIVE_PATH"], "size": f["SIZE"], "md5": f["MD5"]})
        inventory.append({"schema": "LAB", "kind": "stage", "name": name,
                          "rows": sum(1 for m in manifest if m["stage"] == name)})
    (out / "ddl" / "20_stages.sql").write_text("\n\n".join(stage_sql) + "\n")
    pd.DataFrame(manifest, columns=["stage", "relative_path", "size", "md5"]).to_csv(out / "stage_manifest.csv", index=False)

    # 3. Functions in the lab schema that are referenced
    funcs = []
    for name in sorted(scope[LAB_SCHEMA].get("function", ())):
        for r in rows(s, f"SHOW USER FUNCTIONS LIKE '{name}' IN SCHEMA {DATABASE}.{LAB_SCHEMA}"):
            sig = re.sub(r"\s+RETURN.*$", "", r["arguments"])
            funcs.append(f"-- @@ LAB: {sig}\n{templatize(ddl(s, 'FUNCTION', f'{DATABASE}.{LAB_SCHEMA}.{sig}'))}")
            inventory.append({"schema": "LAB", "kind": "function", "name": sig, "rows": None})
    (out / "ddl" / "25_functions.sql").write_text("\n\n".join(funcs) + "\n")

    # 4. Procedures (homework tools)
    psql = []
    for sig, text in sorted(procs.items()):
        psql.append(f"-- @@ PRIVATE: {sig}\n{templatize(text)}")
        inventory.append({"schema": "PRIVATE", "kind": "procedure", "name": sig, "rows": None})
        # Dangling references: a DATABASE.<schema>.<object> the source account does not have either
        known = {(PRIVATE_SCHEMA, n.upper()) for k in scope[PRIVATE_SCHEMA].values() for n in k}
        known |= {(PRIVATE_SCHEMA, a.upper()) for a in agents} | {(PRIVATE_SCHEMA, p.split("(")[0]) for p in procs}
        known |= {(PRIVATE_SCHEMA, f.split(".")[-1]) for f in mcp}
        known |= {(LAB_SCHEMA, r["name"].upper()) for r in rows(s, f"SHOW OBJECTS IN SCHEMA {DATABASE}.{LAB_SCHEMA}")}
        known |= {(LAB_SCHEMA, n) for k in scope[LAB_SCHEMA].values() for n in k}
        for sch, obj in sorted({(a.upper(), b.upper()) for a, b in re.findall(rf"\b{DATABASE}\.(\w+)\.(\w+)", text, re.I)}):
            if (sch, obj) not in known and sch.startswith("ATP"):
                hint = f" (the other tools read `{LAB_SCHEMA}.{obj}`)" if (LAB_SCHEMA, obj) in known else ""
                notes.append(f"`{sig}` reads `{DATABASE}.{sch}.{obj}`, which does not exist in the source account; "
                             f"the procedure fails when called until it points at a real object{hint}. Exported as is.")
    (out / "ddl" / "40_procedures.sql").write_text("\n\n".join(psql) + "\n")

    # 5. Cortex Search service + semantic view (lab schema)
    sv = []
    for name in sorted(scope[LAB_SCHEMA].get("search_service", ())):
        d = rows(s, f"SHOW CORTEX SEARCH SERVICES LIKE '{name}' IN SCHEMA {DATABASE}.{LAB_SCHEMA}")[0]
        sv.append(f"-- @@ LAB: {name} (source rows at export: {d['source_data_num_rows']})\n{templatize(search_ddl(d))}")
        inventory.append({"schema": "LAB", "kind": "cortex_search_service", "name": name, "rows": d["source_data_num_rows"]})
    (out / "ddl" / "50_search_services.sql").write_text("\n\n".join(sv) + "\n")
    sem = []
    for name in sorted(scope[LAB_SCHEMA].get("semantic_view", ())):
        sem.append(f"-- @@ LAB: {name}\n{templatize(ddl(s, 'SEMANTIC_VIEW', f'{DATABASE}.{LAB_SCHEMA}.{name}'))}")
        inventory.append({"schema": "LAB", "kind": "semantic_view", "name": name, "rows": None})
    (out / "ddl" / "55_semantic_views.sql").write_text("\n\n".join(sem) + "\n")

    # 6. External MCP servers + API integrations (secret is a placeholder; restore asks for it)
    integ, servers, mcp_meta = [], [], []
    for fq, r in sorted(mcp.items()):
        if r.get("missing"):
            notes.append(f"MCP server `{fq}` is attached to an agent but could not be read; recreate it by hand.")
            continue
        d = rows(s, f"DESCRIBE EXTERNAL MCP SERVER {fq}")[0]
        shared = r["schema_name"].upper() != PRIVATE_SCHEMA
        iname = d["integration"]
        try:
            itext, props = integration_ddl(s, iname)
            if shared:   # someone else's OAuth app: you need your own client ID as well as the secret
                itext = re.sub(r"OAUTH_CLIENT_ID = '[^']*'", "OAUTH_CLIENT_ID = '<YOUR_GITHUB_OAUTH_APP_CLIENT_ID>'", itext)
        except Exception as exc:          # e.g. instructor's integration owned by ACCOUNTADMIN
            itext = (f"-- {iname}: not readable with {ROLE} ({str(exc)[:80]}).\n"
                     f"-- Recreate from the server URL below; for a read-only GitHub server use a GitHub OAuth app.\n"
                     f"CREATE API INTEGRATION IF NOT EXISTS {iname}\n  API_PROVIDER = external_mcp\n"
                     f"  API_ALLOWED_PREFIXES = ('{d['url']}')\n  API_USER_AUTHENTICATION = (\n    TYPE = OAUTH2\n"
                     f"    OAUTH_CLIENT_ID = '<GITHUB_OAUTH_APP_CLIENT_ID>'\n    OAUTH_CLIENT_SECRET = '<PASTE_{iname}_CLIENT_SECRET>'\n"
                     f"    OAUTH_AUTHORIZATION_ENDPOINT = 'https://github.com/login/oauth/authorize'\n"
                     f"    OAUTH_TOKEN_ENDPOINT = 'https://github.com/login/oauth/access_token'\n"
                     f"    OAUTH_CLIENT_AUTH_METHOD = CLIENT_SECRET_POST\n  )\n  ENABLED = TRUE;")
        integ.append(f"-- @@ for MCP server {fq} ({d['display_name']})\n{itext}")
        target = f"<%DATABASE%>.<%PRIVATE_SCHEMA%>.{d['name']}"
        servers.append(f"-- @@ {d['display_name']}  (source: {fq}{', shared instructor server, recreated in your private schema' if shared else ''})\n"
                       f"CREATE EXTERNAL MCP SERVER IF NOT EXISTS {target}\n  WITH DISPLAY_NAME = '{d['display_name']}'\n"
                       f"  URL = '{d['url']}'\n  API_INTEGRATION = {iname};")
        mcp_meta.append({"source": fq, "target_name": d["name"], "display_name": d["display_name"], "url": d["url"],
                         "integration": iname, "shared_in_source": shared})
        inventory.append({"schema": "PRIVATE" if not shared else r["schema_name"], "kind": "external_mcp_server",
                          "name": d["name"], "rows": None})
    (out / "ddl" / "60_api_integrations.sql").write_text(
        "-- Account-level objects: need CREATE INTEGRATION (usually ACCOUNTADMIN). Paste secrets at run time only.\n\n"
        + "\n\n".join(integ) + "\n")
    (out / "ddl" / "65_mcp_servers.sql").write_text("\n\n".join(servers) + "\n")
    (out / "ddl" / "mcp_servers.json").write_text(json.dumps(mcp_meta, indent=1))

    # 7. Agents, in dependency order (a delegated agent before the one that calls it)
    order = agent_order(agents)
    asql = []
    for name in order:
        d = agents[name]
        spec = json.loads(d.get("agent_spec") or "{}")
        (out / "ddl" / "agents" / f"{name}.json").write_text(templatize(json.dumps(
            {"name": name, "profile": d.get("profile"), "comment": d.get("comment"), "agent_spec": spec}, indent=2)))
        asql.append(f"-- @@ PRIVATE agent: {name}\n{templatize(agent_ddl(name, d))}")
        inventory.append({"schema": "PRIVATE", "kind": "agent", "name": name, "rows": None})
    (out / "ddl" / "70_agents.sql").write_text("\n\n".join(asql) + "\n")
    (out / "ddl" / "agent_order.json").write_text(json.dumps(order))

    (out / "ddl" / "column_types.json").write_text(json.dumps(types, indent=1))
    pd.DataFrame(verify).to_csv(out / "verify.csv", index=False)
    pd.DataFrame(inventory).to_csv(out / "inventory.csv", index=False)

    # 8. Code from the three workspaces
    code_counts = {}
    for folder, ws in WORKSPACES.items():
        dest = root / "code" / folder
        dest.mkdir(parents=True, exist_ok=True)
        listing = subprocess.run(["cortex", "ws", "ls", f"{ws}:/"], capture_output=True, text=True).stdout
        paths = [l.split()[0].replace("/versions/live", "", 1) for l in listing.splitlines() if l.startswith("/versions/live/")]
        n = 0
        for p in paths:
            if p.endswith("/.folder") or SKIP_CODE.search(p.lstrip("/")):
                continue
            tgt = dest / p.lstrip("/")
            tgt.parent.mkdir(parents=True, exist_ok=True)
            r = subprocess.run(["cortex", "ws", "cp", f"{ws}:{p}", str(tgt.parent) + "/"], capture_output=True, text=True)
            if r.returncode != 0 or not tgt.exists():
                notes.append(f"could not copy `{folder}{p}`: {(r.stderr or r.stdout)[:120]}")
                continue
            n += 1
        code_counts[folder] = n

    # 9. Docs
    write_docs(root, out, inventory, verify, mcp_meta, order, notes, code_counts, len(manifest))
    (root / "export").mkdir(exist_ok=True)
    shutil.copy(Path(__file__), root / "export" / "build_export.py")
    shutil.copy(Path(__file__).with_name("restore.py"), root / "export" / "restore.py")

    # 10. Secret scan of every text file, then zip + manifest
    redactions = []
    for p in sorted(root.rglob("*")):
        if p.is_file() and p.suffix.lower() in (".sql", ".md", ".py", ".json", ".ipynb", ".csv", ".txt", ".yml", ".yaml", ".toml"):
            try:
                t = p.read_text(encoding="utf-8")
            except UnicodeDecodeError:
                continue
            t2, hits = redact(t)
            if hits:
                p.write_text(t2, encoding="utf-8")
                redactions.append(f"{p.relative_to(root)} ({hits})")
    zip_path = Path("/tmp") / f"{PROJECT}_{EXPORT_DATE}.zip"
    zip_path.unlink(missing_ok=True)
    entries = []
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED) as z:
        for p in sorted(root.rglob("*")):
            if p.is_file():
                data = p.read_bytes()
                arc = f"{PROJECT}/{p.relative_to(root).as_posix()}"
                z.writestr(arc, data)
                entries.append((arc, len(data), hashlib.md5(data).hexdigest()))
        man = "\n".join([f"# {zip_path.name}", "",
                         f"Built {dt.datetime.now(dt.timezone.utc):%Y-%m-%d %H:%M} UTC from `{DATABASE}.{PRIVATE_SCHEMA}` + "
                         f"`{DATABASE}.{LAB_SCHEMA}`; {len(entries)} files. Secret-scan redactions: "
                         f"{', '.join(redactions) if redactions else 'none'}.", "",
                         "| file | bytes | md5 |", "| --- | --- | --- |"] + [f"| `{a}` | {n} | `{m}` |" for a, n, m in entries]) + "\n"
        z.writestr(f"{PROJECT}/MANIFEST.md", man)
    assert zipfile.ZipFile(zip_path).testzip() is None
    zmd5, zbytes = hashlib.md5(zip_path.read_bytes()).hexdigest(), zip_path.stat().st_size

    # 11. Deliver: stage (dated folder, size + MD5 check) and the homework workspace for one-click download
    es = f"{DATABASE}.{PRIVATE_SCHEMA}.{EXPORT_STAGE}"
    s.sql(f"CREATE STAGE IF NOT EXISTS {es} DIRECTORY = (ENABLE = TRUE) ENCRYPTION = (TYPE = 'SNOWFLAKE_SSE') "
          f"COMMENT = '{PROJECT} export (export/build_export.py)'").collect()
    s.file.put(str(zip_path), f"@{es}/{EXPORT_DATE}/", auto_compress=False, overwrite=True)
    s.sql(f"ALTER STAGE {es} REFRESH").collect()
    st = rows(s, f"SELECT size, md5 FROM DIRECTORY(@{es}) WHERE relative_path = '{EXPORT_DATE}/{zip_path.name}'")
    stage_ok = len(st) == 1 and int(st[0]["SIZE"]) == zbytes and st[0]["MD5"] == zmd5
    ws, folder = DELIVER_TO
    r = subprocess.run(["cortex", "ws", "cp", str(zip_path), f"{ws}:{folder}"], capture_output=True, text=True)
    print(json.dumps({"zip": str(zip_path), "bytes": zbytes, "md5": zmd5, "files": len(entries) + 1,
                      "stage": f"@{es}/{EXPORT_DATE}/{zip_path.name}", "stage_verified": stage_ok,
                      "workspace_copy": f"{ws}:{folder}{zip_path.name}", "workspace_copy_ok": r.returncode == 0,
                      "redactions": redactions, "notes": notes, "code_files": code_counts}, indent=1))
    if not stage_ok:
        raise RuntimeError("stage copy does not match the built zip")


def known_issues_md(notes):
    """Step 7 of manual_steps.md, only when there are object issues (file-copy notes are listed in SUMMARY.md)."""
    issues = [n for n in notes if "could not copy" not in n]
    if not issues:
        return ""
    return "7. **Known issues (exported as is):**\n" + "\n".join(f"   - {n}" for n in issues) + "\n"


def write_docs(root, out, inventory, verify, mcp_meta, order, notes, code_counts, n_media):
    inv = pd.DataFrame(inventory)
    counts = inv.groupby(["schema", "kind"]).size().reset_index(name="count")
    md = lambda df: "\n".join(["| " + " | ".join(map(str, df.columns)) + " |", "| " + " | ".join("---" for _ in df.columns) + " |"]
                              + ["| " + " | ".join("" if pd.isna(v) else str(v) for v in r) + " |" for r in df.itertuples(index=False)])
    (out / "SUMMARY.md").write_text(f"""# HW2 "Case Closed": export {EXPORT_DATE}

Source: `{DATABASE}.{PRIVATE_SCHEMA}` (homework schema) and the objects it uses in `{DATABASE}.{LAB_SCHEMA}` (course lab schema).
Scope was found by walking references from every procedure, agent, view, search service and semantic view in the homework schema.

## Object counts
{md(counts)}

## Every object
{md(inv)}

## Table checks (`verify.csv`: row count and HASH_AGG(*) at export)
{md(pd.DataFrame(verify))}

## MCP servers
{md(pd.DataFrame(mcp_meta))}

Agent creation order: {' -> '.join(order)}

## Notes found during export
{chr(10).join('- ' + n for n in notes) if notes else '- none'}

## Code included
{md(pd.DataFrame(list(code_counts.items()), columns=['workspace folder', 'files']))}

Stage media: {n_media} files listed in `stage_manifest.csv` (not in the zip).
""")
    (out / "prerequisites.md").write_text(f"""# Prerequisites for a restore

| What | Needed |
| --- | --- |
| role | a role with CREATE SCHEMA / TABLE / VIEW / STAGE / PROCEDURE / CORTEX SEARCH SERVICE / SEMANTIC VIEW / AGENT / EXTERNAL MCP SERVER in the target database, plus the `SNOWFLAKE.CORTEX_USER` database role (source: {ROLE}) |
| integrations | `CREATE INTEGRATION` on the account (usually ACCOUNTADMIN) for the {len(mcp_meta)} API integrations in `ddl/60_api_integrations.sql`; grant USAGE on them to your role |
| warehouse | any warehouse (source: {WAREHOUSE}); used by the search service, agent tools and restore |
| secrets | DataExpert API key (`sk-de-...`) for the DataExpert MCP integration; GitHub OAuth app client ID + secret for each GitHub MCP integration. None are in this export. |
| Cortex features | Cortex Agents, Cortex Search, Cortex Analyst (semantic views), external MCP servers enabled in the account/region |
| media (optional) | slide PDFs / images listed in `stage_manifest.csv`, only needed for the slide-URL tools; upload with `snow stage copy ./media/<STAGE>/ @<db>.<lab_schema>.<STAGE>/ --recursive` |
""")
    (out / "manual_steps.md").write_text(f"""# Manual steps (cannot be exported)

1. **API integrations + secrets.** Run `ddl/60_api_integrations.sql` as ACCOUNTADMIN, pasting each secret at run time only. Grant USAGE on each integration to your role. (`restore.py` does this for you when `CREATE_INTEGRATIONS = True` and the secrets are set as env vars.)
2. **GitHub Repositories (Read Only).** In the source account this server belonged to the instructor (`BOOTCAMP.STUDENT_ZW.GITHUB_MCP`). The restore creates your own copy, `GITHUB_MCP`, in your private schema. It needs a GitHub OAuth app (callback URL from `DESCRIBE API INTEGRATION`).
3. **Connect each MCP server.** In Snowflake Intelligence / agent chat open Connectors, then for **DataExpert Blog by Anna Patrick**, **Personal GitHub MCP (ATP524)** and **GitHub Repositories (Read Only)** click Connect, complete the OAuth consent and confirm it shows Connected. OAuth tokens never carry over.
4. **Agent tool warehouses.** Custom tools whose spec had an empty warehouse use the session warehouse; set one in Agent Studio if a tool reports no warehouse.
5. **DataExpert / Discord.** The submission (`submit_homework`, question_id 5576) and the Discord approval happen outside Snowflake; nothing to restore.
6. **Media.** Optional, see `prerequisites.md`.
{known_issues_md(notes)}""")
    (root / "README.md").write_text(f"""# HW2 "Case Closed": Snowflake AI Agents (week 2 homework)

Investigates four cases where a Cortex Agent may use the wrong tool, cite the wrong passage or claim something the course material does not support. Logs reviewed evidence with `LOG_HOMEWORK_EVIDENCE`, builds the submission with `BUILD_HOMEWORK_PACKET()` and submits through the DataExpert MCP server.

| Path | What |
| --- | --- |
| `code/homework_week2/` | the homework: README, CASES, EVIDENCE_LOGGER, `sql/01-06`, examples, submission (EVIDENCE.md, packet.json, MCP call log), grader feedback |
| `code/ai_agents_day1_lab/` | course tool procedures, semantic view, locator tools, tool-call logging, agent skills, Python agent |
| `code/ai_agents_day2_lab/` | MCP connectors (`sql/00_connectors.sql`), student access, agents, slide URL tools, agent delegation |
| `results/export_{EXPORT_DATE}/ddl/` | ordered DDL: tables, stages, functions, views, procedures, search service, semantic view, API integrations, MCP servers, agents |
| `results/export_{EXPORT_DATE}/tables/`, `views/` | every table and view as CSV (`\\N` = NULL, JSON for VARIANT/ARRAY/VECTOR) |
| `results/export_{EXPORT_DATE}/` | `column_types.json`, `verify.csv`, `inventory.csv`, `stage_manifest.csv`, `SUMMARY.md`, `prerequisites.md`, `manual_steps.md` |
| `export/build_export.py` | rebuilds this zip from the source account |
| `export/restore.py` | rebuilds everything in your own account |

## Restore in your own account
1. Read `results/export_{EXPORT_DATE}/prerequisites.md`.
2. Put this folder in a Snowflake workspace (or a git-backed workspace from your repo), or run locally with a Snowpark connection.
3. Edit the settings block at the top of `export/restore.py` (role, warehouse, database, the two schema names, `EXPORT_DATE = "{EXPORT_DATE}"`).
4. `python export/restore.py`. It creates schemas, stages, tables and loads the data (checked against `verify.csv`), functions, views, procedures, the search service, semantic view, API integrations (optional), MCP servers and agents, then runs `CALL BUILD_HOMEWORK_PACKET()` as a smoke test.
5. Do `manual_steps.md` (OAuth connect for each MCP server).

No credentials, OAuth secrets, signed URLs or raw trace payloads are included; every text file was secret-scanned before zipping (see `MANIFEST.md`).
""")


if __name__ == "__main__":
    main()
