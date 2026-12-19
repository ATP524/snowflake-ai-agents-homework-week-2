"""Build one reposync-ready zip per workspace (= per GitHub repo), plus the outer download zip.

reposync (your README) unzips a zip, removes a top-level .snowflake/, deletes everything in the repo except .git
and copies the zip's top level into the repo root. So every inner zip:
  * has the workspace's files at the zip root (no wrapper folder)
  * is COMPLETE: anything left out would be deleted from the repo
  * keeps Snowflake Intelligence chat outputs (.snowflake/si/threads/) as si_threads/, because reposync strips .snowflake
The outer zip holds the inner zips + COVERAGE.md + HOW_TO_SYNC.md + CHECKSUMS.md at its root.

Workspace files are fetched server side (COPY FILES workspace -> stage) and streamed into the zip. Every file gets a
coverage row (included / moved / excluded + reason). The build fails if any workspace file is unaccounted for.
Run: python export/build_bundle.py   (Snowpark session; role that owns the workspaces' schemas)
"""
import csv
import datetime as dt
import hashlib
import io
import json
import os
import re
import subprocess
import zipfile
from pathlib import Path

DATE = dt.date.today().isoformat()
STAGE = "BOOTCAMP.ATP524_PRIVATE.BOOTCAMP_EXPORT_STAGE"
OUT = Path("/tmp/bundle")
# workspace -> (inner zip name = default repo name in reposync, GitHub repo or None)
WORKSPACES = {
    "snowflake-unstructured-data-day-1-lab-anna": ("snowflake-unstructured-data-day-1-lab-anna", "ATP524/snowflake-unstructured-data-day-1-lab-anna"),
    "snowflake-unstructured-data-day-2-lab-anna": ("snowflake-unstructured-data-day-2-lab-anna", "ATP524/snowflake-unstructured-data-day-2-lab-anna"),
    "snowflake-ai-agents-day-1-lab-anna": ("snowflake-ai-agents-day-1-lab", None),
    "snowflake-ai-agents-day-2-lab-anna": ("snowflake-ai-agents-day-2-lab", "ATP524/snowflake-ai-agents-day-2-lab"),
    "snowflake-ai-agents-homework-week-2-anna": ("snowflake-ai-agents-homework-week-2", "ATP524/snowflake-ai-agents-homework-week-2"),
    "DEFAULT$": ("my-workspace", None),
}
EMPTY_OK = {"ai-bootcamp-anna"}          # listed in COVERAGE.md; holds only an empty folder
# Stage folders a repo already contains (reposync would delete them otherwise): workspace -> [(stage, zip folder)]
STAGE_EXTRAS = {
    "snowflake-unstructured-data-day-2-lab-anna": [("BOOTCAMP.ATP524.LESSON_SLIDES", "LESSON_SLIDES"),
                                                   ("BOOTCAMP.ATP524.SLIDE_IMAGES", "SLIDE_IMAGES")],
}
STORE = {".png", ".jpg", ".jpeg", ".pdf", ".zip", ".gz", ".mp4", ".pb", ".pyc"}
TEXT = {".sql", ".md", ".py", ".json", ".ipynb", ".csv", ".txt", ".yml", ".yaml", ".toml", ".html", ".cfg", ".ini"}
SECRET_PATTERNS = [
    (re.compile(r"(OAUTH_CLIENT_SECRET\s*=\s*')(?!<)(?!☺)[^']{6,}(')", re.I), r"\1<REDACTED_CLIENT_SECRET>\2"),
    (re.compile(r"sk-de-[A-Za-z0-9_\-]{8,}"), "<REDACTED_DATAEXPERT_KEY>"),
    (re.compile(r"\b(ghp|gho|ghu|ghs|github_pat)_[A-Za-z0-9_]{20,}"), "<REDACTED_GITHUB_TOKEN>"),
    (re.compile(r"\bsk-[A-Za-z0-9]{32,}"), "<REDACTED_API_KEY>"),
    (re.compile(r"(?i)(password\s*[=:]\s*['\"])[^'\"<]{4,}(['\"])"), r"\1<REDACTED_PASSWORD>\2"),
]
GITHUB_LIMIT, GITHUB_WARN = 100_000_000, 50_000_000


def session():
    try:
        from snowflake.snowpark.context import get_active_session
        return get_active_session()
    except Exception:
        import sys
        sys.path.insert(0, "/tmp/work")
        import sess
        return sess.get()


def ws_fq(ws):
    return f'USER$ATP524.PUBLIC."{ws}"'


def ws_listing(ws):
    """Every file the workspace shows (cortex ws ls), path relative to the workspace root."""
    out = subprocess.run(["cortex", "ws", "ls", f"{ws_fq(ws)}:/"], capture_output=True, text=True).stdout
    files = []
    for line in out.splitlines():
        m = re.match(r"^/versions/live/(.*?)\s+(\d+)\s+[0-9a-f]{32}(?:-\d+)?\s", line)
        if m and not m.group(1).endswith("/.folder") and m.group(1) != ".folder":
            files.append(m.group(1))
    return files


def target_path(ws, rel):
    """(zip path or None, status, reason) for one workspace file."""
    if rel == ".folder" or rel.endswith("/.folder"):
        return None, "excluded", "Snowsight empty-folder marker (16 bytes, not a user file)"
    if rel.startswith(".snowflake/si/threads/"):
        return "si_threads/" + rel[len(".snowflake/si/threads/"):], "moved", "reposync strips .snowflake/; kept as si_threads/"
    if rel.startswith(".snowflake/"):
        return None, "excluded", "Snowsight internal state (.snowflake/cache, usage); reposync strips .snowflake/ anyway"
    if ws == "snowflake-ai-agents-homework-week-2-anna" and re.match(r"export/(hw2_case_closed|bootcamp_export)_.*\.zip$", rel):
        return None, "excluded", "export output zip (would nest the export inside itself)"
    return rel, "included", ""


def redact(data, name):
    if Path(name).suffix.lower() not in TEXT:
        return data, 0
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        return data, 0
    hits = 0
    for pat, rep in SECRET_PATTERNS:
        text, n = pat.subn(rep, text)
        hits += n
    return (text.encode("utf-8"), hits) if hits else (data, 0)


def build_inner(s, ws, zip_name, coverage):
    raw = f"@{STAGE}/raw/{zip_name}/"
    s.sql(f"REMOVE {raw}").collect()
    s.sql(f"COPY FILES INTO {raw} FROM 'snow://workspace/{ws_fq(ws)}/versions/live/'").collect()
    staged = {r["name"].split(f"raw/{zip_name}/", 1)[1]: r["size"] for r in s.sql(f"LIST {raw}").collect()}
    listed = ws_listing(ws)
    missing_from_copy = sorted(set(listed) - set(staged))
    if missing_from_copy:
        raise RuntimeError(f"{ws}: COPY FILES missed {missing_from_copy[:5]}")
    zpath = OUT / f"{zip_name}.zip"
    seen_md5 = {}
    with zipfile.ZipFile(zpath, "w", zipfile.ZIP_DEFLATED, allowZip64=True) as z:
        for rel in sorted(staged):
            arc, status, reason = target_path(ws, rel)
            size = staged[rel]
            md5 = ""
            if arc:
                with s.file.get_stream(f"{raw}{rel}") as f:
                    data = f.read()
                if len(data) != size:
                    raise RuntimeError(f"{ws}/{rel}: read {len(data)} bytes, stage has {size}")
                md5 = hashlib.md5(data).hexdigest()
                if status == "moved" and "/uploaded_files/" in rel and md5 in seen_md5:
                    arc, status, reason = None, "excluded", f"duplicate upload (same content as {seen_md5[md5]})"
                else:
                    seen_md5.setdefault(md5, arc)
                    data, hits = redact(data, rel)
                    if hits:
                        reason = (reason + "; " if reason else "") + f"{hits} secret(s) redacted"
                    if len(data) >= GITHUB_LIMIT:
                        raise RuntimeError(f"{ws}/{rel} is {len(data)} bytes: over GitHub's 100 MB file limit")
                    if len(data) >= GITHUB_WARN:
                        reason = (reason + "; " if reason else "") + "over 50 MB (GitHub warns)"
                    z.writestr(arc, data, compress_type=zipfile.ZIP_STORED if Path(rel).suffix.lower() in STORE else zipfile.ZIP_DEFLATED)
            coverage.append({"workspace": ws, "zip": f"{zip_name}.zip", "source": rel, "zip_path": arc or "",
                             "bytes": size, "md5": md5, "status": status, "reason": reason})
        for stage, folder in STAGE_EXTRAS.get(ws, []):
            s.sql(f"ALTER STAGE {stage} REFRESH").collect()
            for r in s.sql(f"SELECT relative_path, size FROM DIRECTORY(@{stage}) ORDER BY 1").collect():
                with s.file.get_stream(f"@{stage}/{r['RELATIVE_PATH']}") as f:
                    data = f.read()
                if len(data) != r["SIZE"]:
                    raise RuntimeError(f"@{stage}/{r['RELATIVE_PATH']}: size mismatch")
                arc = f"{folder}/{r['RELATIVE_PATH']}"
                z.writestr(arc, data, compress_type=zipfile.ZIP_STORED if Path(arc).suffix.lower() in STORE else zipfile.ZIP_DEFLATED)
                coverage.append({"workspace": ws, "zip": f"{zip_name}.zip", "source": f"@{stage}/{r['RELATIVE_PATH']}",
                                 "zip_path": arc, "bytes": r["SIZE"], "md5": hashlib.md5(data).hexdigest(),
                                 "status": "added", "reason": "stage file the repo already holds (not in the workspace)"})
    assert zipfile.ZipFile(zpath).testzip() is None
    s.sql(f"REMOVE {raw}").collect()
    s.file.put(str(zpath), f"@{STAGE}/{DATE}/inner/", auto_compress=False, overwrite=True)
    return zpath, len(listed)


def md(rows, cols):
    return "\n".join(["| " + " | ".join(cols) + " |", "| " + " | ".join("---" for _ in cols) + " |"]
                     + ["| " + " | ".join(str(r.get(c, "")).replace("|", "/") for c in cols) + " |" for r in rows])


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    s = session()
    coverage, summary = [], []
    for ws, (zip_name, repo) in WORKSPACES.items():
        zpath, n_listed = build_inner(s, ws, zip_name, coverage)
        rows = [c for c in coverage if c["workspace"] == ws]
        summary.append({"zip": zpath.name, "workspace": ws, "repo": repo or "new repo (you create it)",
                        "workspace_files": n_listed,
                        "in_zip": sum(1 for c in rows if c["zip_path"]),
                        "excluded": sum(1 for c in rows if c["status"] == "excluded"),
                        "zip_MB": round(zpath.stat().st_size / 1e6, 1),
                        "md5": hashlib.md5(zpath.read_bytes()).hexdigest()})
        print(json.dumps(summary[-1]))
    for ws in EMPTY_OK:
        coverage.append({"workspace": ws, "zip": "", "source": "(whole workspace)", "zip_path": "", "bytes": 0,
                         "md5": "", "status": "excluded", "reason": f"no files ({', '.join(ws_listing(ws)) or 'only empty folders'})"})
    with open(OUT / "coverage.csv", "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(coverage[0]))
        w.writeheader()
        w.writerows(coverage)
    json.dump(summary, open(OUT / "summary.json", "w"), indent=1)


if __name__ == "__main__":
    main()
