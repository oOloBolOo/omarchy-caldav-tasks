#!/usr/bin/env python3
"""tasks_bridge.py — self-contained stdlib-only CalDAV JSON bridge + local cache for olo.tasks."""
from __future__ import annotations

import base64
import datetime
import json
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
import xml.etree.ElementTree as ET
from pathlib import Path

CACHE_DIR = Path.home() / ".cache" / "olo-tasks"
CACHE_FILE = CACHE_DIR / "tasks.json"
MUTED_FILE = CACHE_DIR / "muted"
ENV_CANDIDATES = [
    Path.home() / ".config" / "olo-tasks" / "config.env",
    Path.home() / ".hermes" / ".env",
]

PRI_TO_ICAL = {"p1": 1, "p2": 5, "p3": 7, "p4": 0}
ICAL_TO_PRI = {1: "p1", 2: "p1", 3: "p1", 4: "p2", 5: "p2", 6: "p3", 7: "p3", 8: "p3", 9: "p4", 0: "p4"}


def load_env() -> dict[str, str]:
    env = dict(os.environ)
    for path in ENV_CANDIDATES:
        if not path.is_file():
            continue
        for line in path.read_text(encoding="utf-8").splitlines():
            s = line.strip()
            if not s or s.startswith("#") or "=" not in s:
                continue
            k, v = s.split("=", 1)
            k = k.strip().removeprefix("export ").strip()
            v = v.strip().strip('"').strip("'")
            env.setdefault(k, v)
    return env


def get_config() -> tuple[str, str, str, list[str]]:
    env = load_env()
    url = env.get("CALDAV_URL", "").rstrip("/")
    user = env.get("CALDAV_USER", "")
    pwd = env.get("CALDAV_PASSWORD", "")
    cols_raw = env.get("CALDAV_COLLECTIONS", "inbox,opportunities")
    cols = [c.strip() for c in cols_raw.split(",") if c.strip()] or ["inbox"]
    if not url or not user or not pwd:
        raise RuntimeError(
            "Brak konfiguracji CalDAV. Ustaw CALDAV_URL, CALDAV_USER i CALDAV_PASSWORD "
            "w ~/.config/olo-tasks/config.env (lub ~/.hermes/.env)."
        )
    return url, user, pwd, cols


def dav_request(
    method: str,
    url: str,
    user: str,
    pwd: str,
    body: bytes | None = None,
    headers: dict[str, str] | None = None,
) -> tuple[int, bytes]:
    token = base64.b64encode(f"{user}:{pwd}".encode("utf-8")).decode("ascii")
    hdrs = {"Authorization": f"Basic {token}"}
    if headers:
        hdrs.update(headers)
    req = urllib.request.Request(url, data=body, headers=hdrs, method=method)
    try:
        with urllib.request.urlopen(req, timeout=20) as resp:
            return resp.status, resp.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()


def ical_escape(val: str) -> str:
    return (
        val.replace("\\", "\\\\")
        .replace("\r\n", "\n")
        .replace("\n", "\\n")
        .replace(";", "\\;")
        .replace(",", "\\,")
    )


def ical_unescape(val: str) -> str:
    out: list[str] = []
    i = 0
    while i < len(val):
        if val[i] == "\\" and i + 1 < len(val):
            nxt = val[i + 1]
            out.append("\n" if nxt in ("n", "N") else nxt)
            i += 2
        else:
            out.append(val[i])
            i += 1
    return "".join(out)


def unfold_ics(text: str) -> list[str]:
    lines: list[str] = []
    for raw in text.replace("\r\n", "\n").replace("\r", "\n").split("\n"):
        if raw.startswith((" ", "\t")) and lines:
            lines[-1] += raw[1:]
        else:
            lines.append(raw)
    return lines


def parse_vtodo(ics: str, href: str = "") -> dict | None:
    in_vtodo = False
    props: dict[str, list[tuple[str, str]]] = {}
    for line in unfold_ics(ics):
        if line == "BEGIN:VTODO":
            in_vtodo = True
            continue
        if line == "END:VTODO":
            break
        if not in_vtodo or ":" not in line:
            continue
        left, val = line.split(":", 1)
        parts = left.split(";", 1)
        name = parts[0].upper()
        params = parts[1] if len(parts) > 1 else ""
        props.setdefault(name, []).append((params, val))

    if not props:
        return None

    def first(name: str) -> str:
        return props[name][0][1] if name in props and props[name] else ""

    uid = first("UID")
    summary = ical_unescape(first("SUMMARY"))
    desc = ical_unescape(first("DESCRIPTION"))
    status = first("STATUS") or "NEEDS-ACTION"
    pri_raw = first("PRIORITY")
    pri_int = int(pri_raw) if pri_raw.isdigit() else 0
    priority = ICAL_TO_PRI.get(pri_int, "p4")

    due_raw = first("DUE")
    due_params = props["DUE"][0][0] if "DUE" in props and props["DUE"] else ""
    due_date = None
    due_time = None
    if due_raw:
        mt = re.match(r"^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})(Z?)$", due_raw)
        if mt:
            y, mo, da, hh, mm, ss, z = mt.groups()
            dt_obj = datetime.datetime(int(y), int(mo), int(da), int(hh), int(mm), int(ss))
            if z == "Z":
                dt_local = dt_obj.replace(tzinfo=datetime.timezone.utc).astimezone()
            else:
                tz_m = re.search(r"TZID=([^;:]+)", due_params, re.IGNORECASE)
                if tz_m:
                    try:
                        from zoneinfo import ZoneInfo
                        dt_local = dt_obj.replace(tzinfo=ZoneInfo(tz_m.group(1))).astimezone()
                    except Exception:
                        dt_local = dt_obj
                else:
                    dt_local = dt_obj
            due_date = dt_local.strftime("%Y-%m-%d")
            due_time = dt_local.strftime("%H:%M")
        else:
            m = re.match(r"^(\d{4})(\d{2})(\d{2})", due_raw)
            if m:
                due_date = f"{m.group(1)}-{m.group(2)}-{m.group(3)}"

    labels: list[str] = []
    for _, cval in props.get("CATEGORIES", []):
        for item in re.split(r"(?<!\\),", cval):
            lbl = ical_unescape(item).strip()
            if lbl and lbl not in labels:
                labels.append(lbl)

    parent_uid = None
    for params, rval in props.get("RELATED-TO", []):
        if not params or "PARENT" in params.upper():
            parent_uid = rval.strip()
            break

    created = first("CREATED") or first("DTSTAMP")
    completed_at = first("COMPLETED") or first("LAST-MODIFIED") or created
    return {
        "uid": uid,
        "href": href,
        "summary": summary,
        "description": desc,
        "status": status,
        "checked": status.upper() == "COMPLETED",
        "priority": priority,
        "dueDate": due_date,
        "dueTime": due_time,
        "labels": labels,
        "parentId": parent_uid,
        "created": created,
        "completedAt": completed_at,
    }


def build_vtodo(task: dict) -> str:
    now_utc = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    uid = task.get("uid") or str(uuid.uuid4())
    lines = [
        "BEGIN:VCALENDAR",
        "VERSION:2.0",
        "PRODID:-//Omarchy CalDAV Tasks//olo.tasks//EN",
        "BEGIN:VTODO",
        f"UID:{uid}",
        f"DTSTAMP:{now_utc}",
        f"CREATED:{task.get('created') or now_utc}",
        f"LAST-MODIFIED:{now_utc}",
        f"SUMMARY:{ical_escape(task['summary'])}",
    ]
    if task.get("description"):
        lines.append(f"DESCRIPTION:{ical_escape(task['description'])}")
    status = "COMPLETED" if task.get("checked") else (task.get("status") or "NEEDS-ACTION")
    lines.append(f"STATUS:{status}")
    if status == "COMPLETED":
        lines.append(f"COMPLETED:{now_utc}")
        lines.append("PERCENT-COMPLETE:100")
    pri_int = PRI_TO_ICAL.get(task.get("priority", "p4"), 0)
    if pri_int:
        lines.append(f"PRIORITY:{pri_int}")
    if task.get("dueDate"):
        due_time = (task.get("dueTime") or "").strip()
        if due_time and re.match(r"^\d{2}:\d{2}$", due_time):
            y, mo, da = (int(x) for x in task["dueDate"][:10].split("-"))
            hh, mm = (int(x) for x in due_time.split(":"))
            local_tz = datetime.datetime.now().astimezone().tzinfo
            dt_utc = datetime.datetime(y, mo, da, hh, mm, 0, tzinfo=local_tz).astimezone(datetime.timezone.utc)
            lines.append(f"DUE:{dt_utc.strftime('%Y%m%dT%H%M%SZ')}")
        else:
            d = task["dueDate"].replace("-", "")[:8]
            lines.append(f"DUE;VALUE=DATE:{d}")
    if task.get("labels"):
        cats = ",".join(ical_escape(x) for x in task["labels"] if x)
        if cats:
            lines.append(f"CATEGORIES:{cats}")
    if task.get("parentId"):
        lines.append(f"RELATED-TO;RELTYPE=PARENT:{task['parentId']}")
    lines.extend(["END:VTODO", "END:VCALENDAR", ""])
    return "\r\n".join(lines)


def ensure_collection(base_url: str, user: str, pwd: str, col: str) -> None:
    col_url = f"{base_url}/{urllib.parse.quote(col)}/"
    status, _ = dav_request("PROPFIND", col_url, user, pwd, headers={"Depth": "0"})
    if status in (200, 207):
        return
    body = f"""<?xml version="1.0" encoding="UTF-8"?>
<mkcol xmlns="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">
  <set>
    <prop>
      <resourcetype><collection/><C:calendar/></resourcetype>
      <displayname>{col.capitalize()}</displayname>
      <C:supported-calendar-component-set><C:comp name="VTODO"/></C:supported-calendar-component-set>
    </prop>
  </set>
</mkcol>""".encode("utf-8")
    st, resp = dav_request("MKCOL", col_url, user, pwd, body=body, headers={"Content-Type": "application/xml"})
    if st not in (200, 201, 204):
        raise RuntimeError(f"MKCOL {col_url} failed: HTTP {st} {resp[:200]!r}")


def fetch_collection(base_url: str, user: str, pwd: str, col: str) -> list[dict]:
    col_url = f"{base_url}/{urllib.parse.quote(col)}/"
    report = b"""<?xml version="1.0" encoding="utf-8"?>
<C:calendar-query xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">
  <D:prop><D:getetag/><C:calendar-data/></D:prop>
  <C:filter>
    <C:comp-filter name="VCALENDAR"><C:comp-filter name="VTODO"/></C:comp-filter>
  </C:filter>
</C:calendar-query>"""
    st, body = dav_request(
        "REPORT",
        col_url,
        user,
        pwd,
        body=report,
        headers={"Depth": "1", "Content-Type": "application/xml; charset=utf-8"},
    )
    if st == 404:
        return []
    if st not in (200, 207):
        raise RuntimeError(f"REPORT {col_url} failed: HTTP {st} {body[:200]!r}")
    root = ET.fromstring(body)
    ns = {"d": "DAV:", "c": "urn:ietf:params:xml:ns:caldav"}
    tasks: list[dict] = []
    for resp in root.findall("d:response", ns):
        href = resp.findtext("d:href", default="", namespaces=ns)
        cal_data = resp.findtext(".//c:calendar-data", default="", namespaces=ns)
        if cal_data:
            t = parse_vtodo(cal_data, href=href)
            if t:
                t["collection"] = col
                tasks.append(t)
    return tasks


def put_task(base_url: str, user: str, pwd: str, col: str, task: dict) -> str:
    uid = task.get("uid") or str(uuid.uuid4())
    task["uid"] = uid
    ics = build_vtodo(task).encode("utf-8")
    url = f"{base_url}/{urllib.parse.quote(col)}/{urllib.parse.quote(uid)}.ics"
    st, resp = dav_request("PUT", url, user, pwd, body=ics, headers={"Content-Type": "text/calendar; charset=utf-8"})
    if st not in (200, 201, 204):
        raise RuntimeError(f"PUT {url} failed: HTTP {st} {resp[:200]!r}")
    return uid


def atomic_write(path: Path, data: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=str(path.parent), prefix=".tmp-tasks-")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(data)
            f.flush()
        os.replace(tmp, path)
    except Exception:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def extract_agent_status(desc: str) -> str:
    """Return the latest 'Agent · ...' status line from task description, if any."""
    last = ""
    for line in (desc or "").splitlines():
        s = line.strip()
        if s.startswith("Agent · "):
            last = s[len("Agent · "):].strip()
        elif s.startswith("Agent: "):
            last = s[len("Agent: "):].strip()
    return last


def agent_state_for(labels: list[str]) -> str:
    s = set(labels or [])
    if "agent" in s:
        return "working"
    if "potrzebuje-info" in s:
        return "needs_info"
    if "gotowy-szkic" in s:
        return "ready"
    return ""


def _queue_path() -> Path | None:
    env = load_env()
    custom = env.get("CALDAV_QUEUE_FILE", "").strip()
    p = Path(custom).expanduser() if custom else (Path.home() / "truth" / "queue" / "inbox.yml")
    return p if p.is_file() else None


def enqueue_agent_job(col: str, task: dict) -> bool:
    """Optionally append a queued agent-task job to ~/truth/queue/inbox.yml (atomic, idempotent)."""
    qpath = _queue_path()
    if not qpath:
        return False
    try:
        import yaml  # optional; available on systems with truth/
    except ImportError:
        return False
    data = yaml.safe_load(qpath.read_text(encoding="utf-8")) or {}
    items = data.get("inbox")
    if not isinstance(items, list):
        items = []
    uid = task["uid"]
    # Avoid duplicate queued/running job for the same task
    for it in items:
        if isinstance(it, dict) and it.get("task_uid") == uid and it.get("status") in ("queued", "running"):
            return False
    now_iso = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
    slug = re.sub(r"[^a-z0-9]+", "-", uid.lower()).strip("-")[:28] or "task"
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M")
    summary = (task.get("summary") or "").strip()
    items.append({
        "id": f"agent-task-{slug}-{stamp}",
        "created": now_iso,
        "needs_host": "linux-laptop",
        "status": "queued",
        "kind": "agent-task",
        "deliver": "telegram",
        "task_collection": col,
        "task_uid": uid,
        "ask": (
            f"Przejmij zadanie CalDAV ({col}/{uid}): \"{summary}\". "
            "Przeczytaj pełny opis zadania i powiązane wpisy ~/truth/registry/project/. "
            "Wykonaj bezpieczne przygotowanie (research/kod/skrypty przez Mistral Vibe + agent-reach; "
            "szkic maila przez draft_reply.py; Agy TYLKO do ciężkiego PDF/DOCX/multimodal) "
            "ALBO jeśli brakuje konkretnego pliku/informacji, przygotuj 1 precyzyjne pytanie. "
            "Zaktualizuj zadanie przez caldav-tasks update: zdejmij etykietę agent, dodaj gotowy-szkic "
            "(lub potrzebuje-info) i dopisz przez --append-desc dokładnie 1 linię 'Agent · <krótki status>'. "
            "NIGDY nie wysyłaj maili, nie kupuj ani nie oznaczaj zadania jako ukończonego. "
            "Powiadom olo krótko na Telegramie."
        ),
    })
    data["inbox"] = items
    dumped = yaml.safe_dump(data, allow_unicode=True, sort_keys=False)
    if not dumped.endswith("\n"):
        dumped += "\n"
    atomic_write(qpath, dumped)
    return True


def cancel_queued_agent_job(uid: str) -> None:
    qpath = _queue_path()
    if not qpath:
        return
    try:
        import yaml
    except ImportError:
        return
    data = yaml.safe_load(qpath.read_text(encoding="utf-8")) or {}
    items = data.get("inbox")
    if not isinstance(items, list):
        return
    kept = [
        it for it in items
        if not (isinstance(it, dict) and it.get("task_uid") == uid and it.get("status") == "queued")
    ]
    if len(kept) != len(items):
        data["inbox"] = kept
        dumped = yaml.safe_dump(data, allow_unicode=True, sort_keys=False)
        if not dumped.endswith("\n"):
            dumped += "\n"
        atomic_write(qpath, dumped)


def _hermes_dir() -> Path:
    return Path.home() / ".hermes"


def _parse_iso_epoch(raw: str | None) -> int:
    if not raw:
        return 0
    try:
        dt = datetime.datetime.fromisoformat(str(raw).replace("Z", "+00:00"))
        return int(dt.timestamp())
    except Exception:
        return 0


def _short_model(model: str | None) -> str:
    s = str(model or "").strip()
    if not s:
        return ""
    if "/" in s:
        s = s.rsplit("/", 1)[-1]
    s = re.sub(r"-(?:1017|0813|0902|2512|2603|latest)$", "", s, flags=re.IGNORECASE)
    return s


def read_agent_runtime(agent_uids: set[str]) -> tuple[dict, dict[str, dict]]:
    """Read live Hermes drain schedule, truth/queue/inbox.yml status, and active/recent sessions (stdlib-only)."""
    meta = {
        "nextDrainEpoch": 0,
        "drainIntervalSec": 180,
        "drainJobId": "",
        "activeSessionId": "",
        "activeSteps": 0,
        "activeModel": "",
        "hasQueued": False,
        "hasRunning": False,
    }
    by_uid: dict[str, dict] = {}
    hdir = _hermes_dir()

    # 1. Next drain timestamp from ~/.hermes/cron/jobs.json
    jobs_file = hdir / "cron" / "jobs.json"
    if jobs_file.is_file():
        try:
            jdata = json.loads(jobs_file.read_text(encoding="utf-8"))
            jobs = jdata.get("jobs") if isinstance(jdata, dict) else (jdata if isinstance(jdata, list) else [])
            for job in jobs or []:
                if not isinstance(job, dict):
                    continue
                if job.get("name") == "truth-queue-drain" or job.get("id") == "85d17550c1e6":
                    meta["drainJobId"] = str(job.get("id") or "")
                    meta["nextDrainEpoch"] = _parse_iso_epoch(job.get("next_run_at"))
                    sched = job.get("schedule") or {}
                    mins = sched.get("minutes")
                    if isinstance(mins, (int, float)) and mins > 0:
                        meta["drainIntervalSec"] = int(mins * 60)
                    break
        except Exception:
            pass

    # 2. Live queue states from ~/truth/queue/inbox.yml
    qpath = _queue_path()
    if qpath and qpath.is_file():
        try:
            raw_q = qpath.read_text(encoding="utf-8")
            items = []
            try:
                import yaml
                parsed = yaml.safe_load(raw_q) or {}
                items = parsed.get("inbox") or []
            except Exception:
                # Minimal stdlib fallback when PyYAML is not installed
                cur: dict[str, str] = {}
                for line in raw_q.splitlines():
                    if line.startswith("- id:"):
                        if cur:
                            items.append(cur)
                        cur = {"id": line.split(":", 1)[1].strip().strip("'\"")}
                    elif cur and ":" in line:
                        k, v = line.strip().split(":", 1)
                        if k in ("status", "task_uid", "started", "needs_host"):
                            cur[k] = v.strip().strip("'\"")
                if cur:
                    items.append(cur)

            for it in items:
                if not isinstance(it, dict):
                    continue
                if it.get("needs_host") and it.get("needs_host") != "linux-laptop":
                    continue
                st = str(it.get("status") or "").strip().lower()
                tuid = str(it.get("task_uid") or "").strip()
                if st == "queued":
                    meta["hasQueued"] = True
                elif st == "running":
                    meta["hasRunning"] = True
                if tuid:
                    by_uid[tuid] = {
                        "queueStatus": st,
                        "startedAt": str(it.get("started") or ""),
                        "jobId": str(it.get("id") or ""),
                        "sessionId": "",
                        "steps": 0,
                        "model": "",
                    }
        except Exception:
            pass

    # 3. Live + recent cron sessions from ~/.hermes/state.db (read-only)
    db_file = hdir / "state.db"
    if db_file.is_file():
        conn = None
        try:
            conn = sqlite3.connect(f"file:{db_file}?mode=ro", uri=True, timeout=0.4)
            cur = conn.cursor()
            cur.execute(
                "SELECT id, model, message_count, started_at FROM sessions "
                "WHERE source = 'cron' AND ended_at IS NULL "
                "ORDER BY started_at DESC LIMIT 1"
            )
            active_row = cur.fetchone()
            if active_row:
                meta["activeSessionId"] = str(active_row[0] or "")
                meta["activeModel"] = _short_model(active_row[1])
                meta["activeSteps"] = int(active_row[2] or 0)

            lookup_uids = set(agent_uids) | set(by_uid.keys())
            for uid in lookup_uids:
                info = by_uid.setdefault(uid, {
                    "queueStatus": "",
                    "startedAt": "",
                    "jobId": "",
                    "sessionId": "",
                    "steps": 0,
                    "model": "",
                })
                # If this task is actively running right now and a cron session is live, bind it directly
                if info["queueStatus"] == "running" and meta["activeSessionId"]:
                    info["sessionId"] = meta["activeSessionId"]
                    info["steps"] = meta["activeSteps"]
                    info["model"] = meta["activeModel"]
                    continue
                # Find the real session that actually worked on this specific task UID:
                # restrict to user/assistant messages (content or tool_calls) so bulk
                # `caldav-tasks list` tool outputs never hijack unrelated tasks.
                # Prefer interactive tui/cli sessions (if user already continued the task),
                # then truth-queue-drain sessions, then other cron/local sessions.
                cur.execute(
                    "SELECT s.id, s.model, s.message_count, s.ended_at "
                    "FROM sessions s "
                    "WHERE s.source IN ('tui', 'cli', 'cron', 'local') AND EXISTS ("
                    "  SELECT 1 FROM messages m "
                    "  WHERE m.session_id = s.id "
                    "    AND m.role IN ('user', 'assistant') "
                    "    AND (instr(coalesce(m.content, ''), ?) > 0 "
                    "         OR instr(coalesce(m.tool_calls, ''), ?) > 0)"
                    ") "
                    "ORDER BY "
                    "  CASE "
                    "    WHEN s.source IN ('tui', 'cli') THEN 0 "
                    "    WHEN s.title LIKE 'truth-queue-drain%' THEN 1 "
                    "    WHEN s.title LIKE 'tasks-agent-morning-brief%' THEN 2 "
                    "    WHEN s.source = 'cron' THEN 3 "
                    "    ELSE 4 "
                    "  END, "
                    "  s.started_at DESC "
                    "LIMIT 1",
                    (uid, uid),
                )
                row = cur.fetchone()
                if row:
                    info["sessionId"] = str(row[0] or "")
                    info["model"] = _short_model(row[1])
                    info["steps"] = int(row[2] or 0)
                    if row[3] is None and not info["queueStatus"]:
                        info["queueStatus"] = "running"
                        meta["hasRunning"] = True
        except Exception:
            pass
        finally:
            if conn is not None:
                try:
                    conn.close()
                except Exception:
                    pass

    return meta, by_uid


def _launch_tui(title: str, inner_cmd: list[str]) -> dict:
    """Launch a lightweight terminal running Hermes TUI (saves RAM vs Electron Desktop)."""
    tui_launcher = shutil.which("omarchy-launch-tui") or "/usr/share/omarchy/bin/omarchy-launch-tui"
    term_exec = shutil.which("xdg-terminal-exec")
    safe_title = re.sub(r"[\r\n\t]+", " ", str(title or "Hermes TUI")).strip()[:64] or "Hermes TUI"
    if tui_launcher and Path(tui_launcher).is_file():
        cmd = [tui_launcher, "--app-id=org.omarchy.hermes-tui", f"--title={safe_title}", *inner_cmd]
    elif term_exec:
        cmd = [term_exec, *inner_cmd]
    else:
        return {"ok": False, "error": "no terminal launcher (omarchy-launch-tui / xdg-terminal-exec)"}
    try:
        subprocess.Popen(
            cmd,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        return {"ok": True, "mode": "tui", "cmd": cmd[:4]}
    except Exception as e:
        return {"ok": False, "error": str(e)}


def open_hermes_session(session_id: str, title: str = "") -> dict:
    sid = str(session_id or "").strip()
    if not sid or not re.match(r"^[A-Za-z0-9._:-]+$", sid):
        return {"ok": False, "error": "invalid session id"}
    hermes_bin = Path.home() / ".local" / "bin" / "hermes"
    exe = str(hermes_bin) if hermes_bin.is_file() else (shutil.which("hermes") or "hermes")
    label = str(title or "").strip()[:36] or sid[:18]
    return _launch_tui(
        f"Hermes · {label}",
        [exe, "chat", "--tui", "--resume", sid],
    )


def open_hermes_reply(uid: str, title: str, session_id: str = "", status: str = "") -> dict:
    """Open a fresh interactive Hermes TUI chat seeded with the CalDAV task context (no Electron RAM)."""
    uid_clean = str(uid or "").strip()
    title_clean = str(title or "").strip()[:140]
    sid_clean = str(session_id or "").strip()
    status_clean = str(status or "").strip()[:200]

    prompt_lines = [
        f"Kontekst zadania CalDAV: {title_clean or uid_clean}",
        f"- UID: {uid_clean}",
    ]
    if status_clean:
        prompt_lines.append(f"- Ostatni status agenta: {status_clean}")
    if sid_clean:
        prompt_lines.append(f"- Poprzednia sesja cron/agent: {sid_clean}")
    prompt_lines.append(
        "Wczytaj pełny opis tego zadania przez `caldav-tasks` (i ewentualny szkic w ~/truth/queue/proposals/), "
        "podsumuj krótko w 3 punktach co już jest gotowe i jakich informacji/decyzji potrzebujesz ode mnie, "
        "a potem poczekaj na moją odpowiedź."
    )

    prompt_dir = Path(os.environ.get("XDG_RUNTIME_DIR") or "/tmp") / "olo-tasks-tui"
    prompt_dir.mkdir(parents=True, exist_ok=True)
    safe_uid = re.sub(r"[^A-Za-z0-9._-]", "_", uid_clean or "task")[:48]
    prompt_file = prompt_dir / f"reply-{safe_uid}-{int(time.time())}.txt"
    prompt_file.write_text("\n".join(prompt_lines) + "\n", encoding="utf-8")
    try:
        os.chmod(prompt_file, 0o600)
    except OSError:
        pass

    hermes_bin = Path.home() / ".local" / "bin" / "hermes"
    exe = str(hermes_bin) if hermes_bin.is_file() else (shutil.which("hermes") or "hermes")
    return _launch_tui(
        f"Hermes · {title_clean[:36] or safe_uid}",
        [exe, "chat", "--tui", "--query-file", str(prompt_file)],
    )


def trigger_drain_now(job_id: str = "85d17550c1e6") -> bool:
    hermes_bin = Path.home() / ".local" / "bin" / "hermes"
    exe = str(hermes_bin) if hermes_bin.is_file() else (shutil.which("hermes") or "")
    if not exe:
        return False
    try:
        subprocess.run(
            [exe, "cron", "run", job_id],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=5,
            check=False,
        )
        return True
    except Exception:
        return False


def fetch_all() -> dict:
    base, user, pwd, cols = get_config()
    now_local = datetime.datetime.now()
    today = now_local.date().isoformat()
    now_hhmm = now_local.strftime("%H:%M")
    raw_all: list[dict] = []
    for col in cols:
        for t in fetch_collection(base, user, pwd, col):
            t["collection"] = col
            raw_all.append(t)

    agent_uids = {
        t["uid"]
        for t in raw_all
        if agent_state_for(t.get("labels") or []) != ""
    }
    agent_meta, agent_by_uid = read_agent_runtime(agent_uids)

    summary_by_uid = {t["uid"]: t.get("summary", "") for t in raw_all}
    out_tasks = []
    out_completed = []
    for t in raw_all:
        due = t.get("dueDate")
        due_t = t.get("dueTime")
        pid = t.get("parentId")
        is_overdue = bool(
            due and (
                due < today or (due == today and due_t and due_t < now_hhmm)
            )
        )
        labels = t.get("labels") or []
        desc = t.get("description", "")
        a_state = agent_state_for(labels)
        a_status = extract_agent_status(desc)
        rt = agent_by_uid.get(t["uid"]) or {}
        q_status = rt.get("queueStatus", "")
        sess_id = rt.get("sessionId", "")
        steps = int(rt.get("steps") or 0)
        model_short = rt.get("model", "")

        # Un-delegated task: no agent label and not actively running right now ->
        # old append-only "Agent ·" description lines must never resurrect agent state.
        if a_state == "" and q_status != "running":
            a_status = ""
            q_status = ""

        # Upgrade stale "W kolejce" line when Hermes has already started working on it
        if q_status == "running" and (not a_status or a_status.startswith("W kolejce")):
            if steps > 0 and model_short:
                a_status = f"Pracuje ({steps} kroków) · {model_short}"
            elif steps > 0:
                a_status = f"Pracuje ({steps} kroków)"
            else:
                a_status = "Pracuje w sesji Hermesa…"
        elif q_status == "blocked" and (not a_status or a_status.startswith("W kolejce")):
            a_status = "Zablokowane — sprawdź sesję"

        row = {
            "uid": t["uid"],
            "collection": t["collection"],
            "summary": t.get("summary", ""),
            "description": desc,
            "priority": t.get("priority", "p4"),
            "dueDate": due,
            "dueTime": due_t,
            "overdue": is_overdue,
            "dueToday": bool(due and due == today),
            "labels": labels,
            "agentState": a_state,
            "agentStatus": a_status,
            "agentQueueStatus": q_status,
            "agentSessionId": sess_id,
            "agentSteps": steps,
            "agentModel": model_short,
            "parentId": pid,
            "parentSummary": summary_by_uid.get(pid, "") if pid else "",
            "completedAt": t.get("completedAt", ""),
        }
        if t.get("checked"):
            out_completed.append(row)
        else:
            out_tasks.append(row)

    pri_rank = {"p1": 1, "p2": 2, "p3": 3, "p4": 4}
    out_tasks.sort(key=lambda x: (
        pri_rank.get(x["priority"], 4),
        x["dueDate"] or "9999-99-99",
        x["dueTime"] or "99:99",
        x["summary"].lower(),
    ))
    out_completed.sort(key=lambda x: x.get("completedAt") or "", reverse=True)
    payload = {
        "ok": True,
        "today": today,
        "updatedAt": datetime.datetime.now().strftime("%H:%M"),
        "muted": MUTED_FILE.exists(),
        "agentMeta": agent_meta,
        "tasks": out_tasks,
        "completed": out_completed[:25],
    }
    atomic_write(CACHE_FILE, json.dumps(payload, ensure_ascii=False))
    return payload


def main() -> int:
    cmd = sys.argv[1] if len(sys.argv) > 1 else "fetch"
    try:
        if cmd == "cached":
            if CACHE_FILE.exists():
                data = json.loads(CACHE_FILE.read_text(encoding="utf-8"))
                data["muted"] = MUTED_FILE.exists()
                print(json.dumps(data, ensure_ascii=False))
                return 0
            print(json.dumps(fetch_all(), ensure_ascii=False))
            return 0

        if cmd == "mute":
            val = sys.argv[2].lower() if len(sys.argv) > 2 else "toggle"
            CACHE_DIR.mkdir(parents=True, exist_ok=True)
            if val == "on" or (val == "toggle" and not MUTED_FILE.exists()):
                MUTED_FILE.write_text("1\n", encoding="utf-8")
            else:
                try:
                    MUTED_FILE.unlink()
                except FileNotFoundError:
                    pass
            print(json.dumps({"ok": True, "muted": MUTED_FILE.exists()}))
            return 0

        if cmd == "fetch":
            print(json.dumps(fetch_all(), ensure_ascii=False))
            return 0

        if cmd == "complete":
            col, uid = sys.argv[2], sys.argv[3]
            base, user, pwd, _ = get_config()
            match = next((t for t in fetch_collection(base, user, pwd, col) if t["uid"] == uid), None)
            if match:
                match["checked"] = True
                match["status"] = "COMPLETED"
                put_task(base, user, pwd, col, match)
            print(json.dumps(fetch_all(), ensure_ascii=False))
            return 0

        if cmd == "uncomplete":
            col, uid = sys.argv[2], sys.argv[3]
            base, user, pwd, _ = get_config()
            match = next((t for t in fetch_collection(base, user, pwd, col) if t["uid"] == uid), None)
            if match:
                match["checked"] = False
                match["status"] = "NEEDS-ACTION"
                put_task(base, user, pwd, col, match)
            print(json.dumps(fetch_all(), ensure_ascii=False))
            return 0

        if cmd == "open_session":
            sid = sys.argv[2] if len(sys.argv) > 2 else ""
            title = sys.argv[3] if len(sys.argv) > 3 else ""
            print(json.dumps(open_hermes_session(sid, title), ensure_ascii=False))
            return 0

        if cmd == "open_url":
            raw_url = sys.argv[2].strip() if len(sys.argv) > 2 else ""
            if raw_url.startswith(("https://", "http://", "file://", "mailto:", "tg://", "paseo://")):
                opener = shutil.which("xdg-open") or "/usr/bin/xdg-open"
                subprocess.Popen(
                    [opener, raw_url],
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                print(json.dumps({"ok": True}))
            else:
                print(json.dumps({"ok": False, "error": "unsupported url scheme"}))
            return 0

        if cmd == "reply_task":
            uid = sys.argv[2] if len(sys.argv) > 2 else ""
            title = sys.argv[3] if len(sys.argv) > 3 else ""
            sid = sys.argv[4] if len(sys.argv) > 4 else ""
            status = sys.argv[5] if len(sys.argv) > 5 else ""
            print(json.dumps(open_hermes_reply(uid, title, sid, status), ensure_ascii=False))
            return 0

        if cmd == "drain_now":
            jid = sys.argv[2] if len(sys.argv) > 2 and sys.argv[2] else "85d17550c1e6"
            triggered = trigger_drain_now(jid)
            out = fetch_all()
            out["drainTriggered"] = triggered
            print(json.dumps(out, ensure_ascii=False))
            return 0

        if cmd == "agent":
            col, uid = sys.argv[2], sys.argv[3]
            mode = sys.argv[4].lower() if len(sys.argv) > 4 else "toggle"
            base, user, pwd, _ = get_config()
            match = next((t for t in fetch_collection(base, user, pwd, col) if t["uid"] == uid), None)
            if match:
                labels = list(match.get("labels") or [])
                currently_working = "agent" in labels
                turn_on = (mode == "on") or (mode == "toggle" and not currently_working)
                if turn_on:
                    labels = [x for x in labels if x not in ("gotowy-szkic", "potrzebuje-info")]
                    if "agent" not in labels:
                        labels.append("agent")
                    match["labels"] = labels
                    cur_desc = (match.get("description") or "").rstrip()
                    status_line = "Agent · W kolejce — przekazano agentowi"
                    if not cur_desc.endswith(status_line):
                        match["description"] = f"{cur_desc}\n{status_line}" if cur_desc else status_line
                    put_task(base, user, pwd, col, match)
                    enqueue_agent_job(col, match)
                else:
                    match["labels"] = [x for x in labels if x not in ("agent", "gotowy-szkic", "potrzebuje-info")]
                    put_task(base, user, pwd, col, match)
                    cancel_queued_agent_job(uid)
            print(json.dumps(fetch_all(), ensure_ascii=False))
            return 0

        if cmd == "priority":
            col, uid, pri = sys.argv[2], sys.argv[3], sys.argv[4]
            base, user, pwd, _ = get_config()
            match = next((t for t in fetch_collection(base, user, pwd, col) if t["uid"] == uid), None)
            if match:
                match["priority"] = pri
                put_task(base, user, pwd, col, match)
            print(json.dumps(fetch_all(), ensure_ascii=False))
            return 0

        if cmd == "add":
            col = sys.argv[2]
            summary = sys.argv[3].strip()
            pri = sys.argv[4] if len(sys.argv) > 4 and sys.argv[4] else "p4"
            labels_raw = sys.argv[5] if len(sys.argv) > 5 else ""
            due = sys.argv[6].strip() if len(sys.argv) > 6 and sys.argv[6].strip() else None
            due_time = sys.argv[7].strip() if len(sys.argv) > 7 and sys.argv[7].strip() else None
            desc = sys.argv[8] if len(sys.argv) > 8 else ""
            if due_time and not due:
                due = datetime.date.today().isoformat()
            if summary:
                base, user, pwd, _ = get_config()
                ensure_collection(base, user, pwd, col)
                put_task(base, user, pwd, col, {
                    "summary": summary,
                    "description": desc,
                    "priority": pri,
                    "labels": [x.strip() for x in labels_raw.split(",") if x.strip()],
                    "dueDate": due,
                    "dueTime": due_time,
                    "checked": False,
                })
            print(json.dumps(fetch_all(), ensure_ascii=False))
            return 0

        if cmd == "edit":
            col, uid, payload_raw = sys.argv[2], sys.argv[3], sys.argv[4]
            patch = json.loads(payload_raw)
            base, user, pwd, _ = get_config()
            match = next((t for t in fetch_collection(base, user, pwd, col) if t["uid"] == uid), None)
            if match:
                if "summary" in patch and str(patch["summary"]).strip():
                    match["summary"] = str(patch["summary"]).strip()
                if "description" in patch:
                    match["description"] = str(patch["description"] or "")
                if "priority" in patch and patch["priority"] in ("p1", "p2", "p3", "p4"):
                    match["priority"] = patch["priority"]
                if "dueDate" in patch:
                    d = str(patch["dueDate"] or "").strip()
                    match["dueDate"] = d if d else None
                if "dueTime" in patch:
                    tm = str(patch["dueTime"] or "").strip()
                    match["dueTime"] = tm if tm else None
                    if match["dueTime"] and not match.get("dueDate"):
                        match["dueDate"] = datetime.date.today().isoformat()
                if not match.get("dueDate"):
                    match["dueTime"] = None
                if "labels" in patch and isinstance(patch["labels"], list):
                    clean_labels: list[str] = []
                    for x in patch["labels"]:
                        s = str(x).strip()
                        if s and s not in clean_labels:
                            clean_labels.append(s)
                    match["labels"] = clean_labels
                put_task(base, user, pwd, col, match)
            print(json.dumps(fetch_all(), ensure_ascii=False))
            return 0

        print(json.dumps({"ok": False, "error": f"unknown cmd {cmd}"}))
        return 1
    except Exception as e:
        print(json.dumps({"ok": False, "error": str(e)}))
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
