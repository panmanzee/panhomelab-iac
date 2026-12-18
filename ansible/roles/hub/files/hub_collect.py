#!/usr/bin/env python3
"""Homelab Hub collector: gathers Proxmox host, CT, storage, URL, cron, skill, quota and CI status."""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
import copy
from datetime import datetime, timezone
import glob
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.request

SECRET_RE = re.compile(
    r"(?:ghp_|github_pat_|gh[opsur]_[A-Za-z0-9]{20,}|(?<![A-Za-z0-9])sk-|xox[bp]-|AKIA|tskey-|PVEAPIToken=|-----BEGIN|password|token=|secret=|api_key=|Bearer |://[^/\s:@]+:[^/\s@]+@)",
    re.IGNORECASE,
)
HOST_RE = re.compile(r"^[A-Za-z0-9.-]+$")
RESTIC_LOG_RE = re.compile(r"^\S+ (OK|FAIL)(?:\s|$)")
LV_VMID_RE = re.compile(r"^vm-(\d+)-disk-\d+$")
HEALTH_RE = re.compile(r"\((?:health:\s*)?(healthy|unhealthy|starting)\)")

CACHE_TTL_S = 1800

DEFAULT_CONFIG = {
    "tailnet_host": "workhub.example.ts.net",
    "pc_host": "100.64.0.20",
    "pc_port": 22,
    "public_extra_hosts": ["app.pandeploy.dev", "kanji.pandeploy.dev"],
    "github_user": "panmanzee",
    "ct_docker": 101,
    "ct_paas": 102,
    "links": [
        {"name": "Grafana", "url": "https://workhub.example.ts.net:8451"},
        {"name": "Portfolio", "url": "https://portfolio.pandeploy.dev"},
    ],
    "quota_cmd": ["python3", "/root/.hermes/scripts/feeds/ai_quota.py", "--json"],
    "creds_path": "/root/.git-credentials",
    "skills_dir": "/root/.hermes/skills",
    "cron_path": "/root/.hermes/cron/jobs.json",
    "offbox_last_run": "/var/lib/offbox-backup.last-run",
    "offbox_last_ok": "/var/lib/offbox-backup.last-ok",
    "offbox_log": "/var/log/offbox-backup.log",
}

CT101_SCRIPT = r"""
import glob, json, os, re, subprocess
out = {"containers": [], "backups": [], "offsite": None, "serve": []}
try:
    p = subprocess.run(["docker", "ps", "-a", "--format", "{{json .}}"], capture_output=True, text=True, timeout=8)
    if p.returncode == 0:
        for line in p.stdout.splitlines():
            if not line.strip():
                continue
            d = json.loads(line)
            out["containers"].append({
                "Names": d.get("Names", ""),
                "Image": d.get("Image", ""),
                "State": d.get("State", ""),
                "Status": d.get("Status", ""),
            })
except Exception:
    pass
for path in sorted(glob.glob("/home/pan/backups/homelab-*.tar.gz")):
    try:
        st = os.stat(path)
        out["backups"].append({"name": os.path.basename(path), "size": st.st_size, "mtime": st.st_mtime})
    except OSError:
        pass
try:
    with open("/home/pan/backups/backup.log", "r", encoding="utf-8", errors="replace") as f:
        last_line = None
        for line in f:
            if "off-box copy ->" in line:
                last_line = line.strip()
    if last_line:
        m = re.match(r"^(\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}[^\s]*)", last_line)
        ok = ("fail" not in last_line.lower()) and ("error" not in last_line.lower())
        out["offsite"] = {"at": m.group(1) if m else None, "ok": ok}
except OSError:
    pass
try:
    p = subprocess.run(["tailscale", "serve", "status", "--json"], capture_output=True, text=True, timeout=6)
    if p.returncode == 0 and p.stdout.strip():
        ts = json.loads(p.stdout)
        for hp, cfg in (ts.get("Web") or {}).items():
            port_s = hp.rsplit(":", 1)[-1]
            if not port_s.isdigit():
                continue
            proxies = [h.get("Proxy") for h in (cfg.get("Handlers") or {}).values() if isinstance(h, dict) and h.get("Proxy")]
            out["serve"].append({"port": int(port_s), "proxy": proxies[0] if proxies else None})
except Exception:
    pass
print(json.dumps(out))
"""

CT102_SCRIPT = r"""
import json, os, re, subprocess
out = {"containers": [], "newest_backup_dir": None}
host_fn = re.compile(r"Host\(([^)]+)\)")
host_arg = re.compile(r"[`'\"]([^`'\",\s]+)[`'\"]")
host_ok = re.compile(r"^[A-Za-z0-9.-]+$")
try:
    p = subprocess.run(["docker", "ps", "-a", "--format", "{{json .}}"], capture_output=True, text=True, timeout=8)
    if p.returncode == 0:
        for line in p.stdout.splitlines():
            if not line.strip():
                continue
            d = json.loads(line)
            labels = d.get("Labels") or ""
            hosts = []
            for m in host_fn.findall(labels):
                for h in host_arg.findall(m):
                    if host_ok.fullmatch(h) and h not in hosts:
                        hosts.append(h)
            out["containers"].append({
                "Names": d.get("Names", ""),
                "Image": d.get("Image", ""),
                "State": d.get("State", ""),
                "Status": d.get("Status", ""),
                "hosts": hosts,
            })
except Exception:
    pass
try:
    best = None
    for entry in os.scandir("/root/backups"):
        if entry.is_dir():
            mt = entry.stat().st_mtime
            if best is None or mt > best["mtime"]:
                best = {"name": entry.name, "mtime": mt}
    out["newest_backup_dir"] = best
except OSError:
    pass
print(json.dumps(out))
"""


def run(cmd: list[str], timeout: int = 15, input_text: str | None = None, errors: list[str] | None = None) -> str | None:
    """Run an external command safely; return stdout or None, appending only short error messages."""
    name = cmd[0] if cmd else "cmd"
    try:
        proc = subprocess.run(
            cmd,
            input=input_text,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except subprocess.TimeoutExpired:
        if errors is not None:
            errors.append(f"{name}: timeout")
        return None
    except OSError as exc:
        if errors is not None:
            errors.append(f"{name}: {type(exc).__name__}")
        return None
    if proc.returncode != 0:
        if errors is not None:
            errors.append(f"{name}: exit {proc.returncode}")
        return None
    return proc.stdout


def parse_pct_list(text: str) -> list[dict]:
    """Parse `pct list` text output into a list of LXC guest dicts."""
    guests = []
    for line in (text or "").splitlines():
        parts = line.split()
        if len(parts) < 3 or not parts[0].isdigit():
            continue
        guests.append({
            "vmid": int(parts[0]),
            "name": parts[-1],
            "status": parts[1],
            "type": "lxc",
        })
    return guests


def parse_pvesm(text: str) -> list[dict]:
    """Parse `pvesm status` text output (KiB columns converted to bytes)."""
    pools = []
    for line in (text or "").splitlines():
        parts = line.split()
        if len(parts) < 7 or parts[0] == "Name":
            continue
        try:
            total = int(parts[3]) * 1024
            used = int(parts[4]) * 1024
            avail = int(parts[5]) * 1024
            pct = float(parts[6].rstrip("%"))
        except ValueError:
            continue
        pools.append({
            "name": parts[0],
            "type": parts[1],
            "status": parts[2],
            "total": total,
            "used": used,
            "avail": avail,
            "pct": round(pct, 2),
        })
    return pools


def parse_lsblk(obj: dict) -> list[dict]:
    """Parse `lsblk -J -b` JSON dict into disks and their partitions (ignoring loop)."""
    disks = []
    for dev in obj.get("blockdevices") or []:
        name = str(dev.get("name") or "")
        if dev.get("type") != "disk" or name.startswith("loop"):
            continue
        parts = []
        for ch in dev.get("children") or []:
            if ch.get("type") != "part":
                continue
            parts.append({
                "name": ch.get("name"),
                "size": int(ch.get("size") or 0),
                "fstype": ch.get("fstype"),
                "mount": ch.get("mountpoint"),
            })
        model = dev.get("model")
        disks.append({
            "name": name,
            "size": int(dev.get("size") or 0),
            "model": model.strip() if isinstance(model, str) and model.strip() else None,
            "rota": bool(dev.get("rota")),
            "parts": parts,
        })
    return disks


def parse_pvs(obj: dict) -> list[dict]:
    """Parse `pvs --reportformat json --units b --nosuffix` output."""
    rows = []
    for rep in obj.get("report") or []:
        for pv in rep.get("pv") or []:
            rows.append({
                "pv": pv.get("pv_name"),
                "vg": pv.get("vg_name"),
                "size": int(float(pv.get("pv_size") or 0)),
                "free": int(float(pv.get("pv_free") or 0)),
            })
    return rows


def parse_lvs(obj: dict) -> list[dict]:
    """Parse `lvs --reportformat json --units b --nosuffix` output."""
    rows = []
    for rep in obj.get("report") or []:
        for lv in rep.get("lv") or []:
            lv_name = str(lv.get("lv_name") or "")
            m = LV_VMID_RE.match(lv_name)
            dp = lv.get("data_percent")
            mp = lv.get("metadata_percent")
            rows.append({
                "lv": lv_name,
                "vg": lv.get("vg_name"),
                "size": int(float(lv.get("lv_size") or 0)),
                "data_pct": float(dp) if dp not in (None, "") else None,
                "meta_pct": float(mp) if mp not in (None, "") else None,
                "pool": lv.get("pool_lv") or None,
                "vmid": int(m.group(1)) if m else None,
            })
    return rows


def parse_frontmatter(text: str) -> dict[str, str]:
    """Parse YAML frontmatter `name` and `description` without PyYAML."""
    lines = (text or "").splitlines()
    if not lines or lines[0].strip() != "---":
        return {}
    end_idx = None
    for idx in range(1, len(lines)):
        if lines[idx].strip() == "---":
            end_idx = idx
            break
    if end_idx is None:
        return {}
    fm: dict[str, str] = {}
    i = 1
    while i < end_idx:
        line = lines[i]
        if ":" in line and not line[0].isspace():
            key, val = line.split(":", 1)
            key = key.strip()
            val = val.strip()
            if val in (">", "|", ">-", "|-"):
                block = []
                i += 1
                while i < end_idx and (lines[i].startswith(" ") or lines[i].startswith("\t") or lines[i] == ""):
                    block.append(lines[i].strip())
                    i += 1
                fm[key] = " ".join(s for s in block if s).strip()
                continue
            if len(val) >= 2 and val[0] == val[-1] and val[0] in ("'", '"'):
                val = val[1:-1]
            fm[key] = val
        i += 1
    return fm


def reduce_cron(obj: dict | list) -> list[dict]:
    """Keep only safe display fields from Hermes cron jobs.json."""
    items = obj.get("jobs", []) if isinstance(obj, dict) else (obj if isinstance(obj, list) else [])
    out = []
    for j in items:
        if not isinstance(j, dict):
            continue
        sched = j.get("schedule_display")
        if sched is None and isinstance(j.get("schedule"), str):
            sched = j.get("schedule")
        out.append({
            "name": j.get("name"),
            "schedule": sched or "",
            "enabled": bool(j.get("enabled", True)),
            "state": j.get("state"),
            "last_run_at": j.get("last_run_at"),
            "last_status": j.get("last_status"),
            "next_run_at": j.get("next_run_at"),
            "failure_streak": int(j.get("failure_streak") or 0),
        })
    return out


def reduce_quota_rows(rows: list) -> list[dict]:
    """Keep only safe display fields from ai_quota.py rows."""
    out = []
    for row in rows or []:
        if not isinstance(row, dict):
            continue
        out.append({
            "plan": row.get("plan"),
            "label": row.get("label"),
            "used_pct": row.get("used_pct"),
            "resets_at": row.get("resets_at"),
        })
    return out


def redact(obj):
    """Recursively replace any secret-looking string with '[redacted]'."""
    if isinstance(obj, str):
        return "[redacted]" if SECRET_RE.search(obj) else obj
    if isinstance(obj, list):
        return [redact(v) for v in obj]
    if isinstance(obj, dict):
        return {k: redact(v) for k, v in obj.items()}
    return obj


def _read_text(path: str) -> str | None:
    try:
        return Path(path).read_text(encoding="utf-8", errors="replace")
    except OSError:
        return None


def _cpu_sample(proc_stat_path: str) -> tuple[int, int] | None:
    txt = _read_text(proc_stat_path)
    if not txt:
        return None
    for line in txt.splitlines():
        if line.startswith("cpu "):
            vals = [int(x) for x in line.split()[1:] if x.isdigit()]
            if len(vals) >= 4:
                idle = vals[3] + (vals[4] if len(vals) > 4 else 0)
                return sum(vals), idle
    return None


def _read_hwmon_temp(sys_hwmon_glob: str = "/sys/class/hwmon/*") -> float | None:
    core_temps: list[float] = []
    any_temps: list[float] = []
    for hw_dir in sorted(glob.glob(sys_hwmon_glob)):
        name = (_read_text(os.path.join(hw_dir, "name")) or "").strip()
        for tfile in sorted(glob.glob(os.path.join(hw_dir, "temp*_input"))):
            raw = (_read_text(tfile) or "").strip()
            if raw.lstrip("-").isdigit():
                val = int(raw) / 1000.0
                any_temps.append(val)
                if name == "coretemp":
                    core_temps.append(val)
    pool = core_temps or any_temps
    return round(max(pool), 1) if pool else None


def _collect_host(exec_fn, proc_root: str, sys_hwmon_glob: str, sample_delay: float) -> dict:
    uptime_txt = _read_text(os.path.join(proc_root, "uptime")) or "0"
    uptime_s = int(float(uptime_txt.split()[0]))
    load_txt = _read_text(os.path.join(proc_root, "loadavg")) or "0 0 0"
    load = [float(x) for x in load_txt.split()[:3]]

    meminfo = {}
    for line in (_read_text(os.path.join(proc_root, "meminfo")) or "").splitlines():
        if ":" in line:
            k, rest = line.split(":", 1)
            num = rest.strip().split()[0]
            if num.isdigit():
                meminfo[k] = int(num) * 1024

    mem_total = meminfo.get("MemTotal", 0)
    mem_avail = meminfo.get("MemAvailable", meminfo.get("MemFree", 0) + meminfo.get("Buffers", 0) + meminfo.get("Cached", 0))
    mem_used = max(0, mem_total - mem_avail)
    swap_total = meminfo.get("SwapTotal", 0)
    swap_used = max(0, swap_total - meminfo.get("SwapFree", 0))

    s1 = _cpu_sample(os.path.join(proc_root, "stat"))
    if s1 and sample_delay > 0:
        time.sleep(sample_delay)
    s2 = _cpu_sample(os.path.join(proc_root, "stat"))
    cpu_pct = 0.0
    if s1 and s2 and (s2[0] - s1[0]) > 0:
        dt = s2[0] - s1[0]
        di = s2[1] - s1[1]
        cpu_pct = round(100.0 * (dt - di) / dt, 1)

    pct_out = exec_fn(["pct", "list"], timeout=10)
    guests = parse_pct_list(pct_out or "")
    return {
        "hostname": socket.gethostname(),
        "uptime_s": uptime_s,
        "load": load,
        "cpu_pct": cpu_pct,
        "cpu_count": os.cpu_count() or 1,
        "mem": {"total": mem_total, "used": mem_used, "available": mem_avail},
        "swap": {"total": swap_total, "used": swap_used},
        "temp_c": _read_hwmon_temp(sys_hwmon_glob),
        "guests": guests,
    }


def _extract_health(status: str) -> str | None:
    m = HEALTH_RE.search(status or "")
    return m.group(1) if m else None


def _check_url(item: tuple[str, str, str]) -> dict:
    name, url, scope = item
    t0 = time.monotonic()
    if not url.startswith(("http://", "https://")):
        return {"name": name, "url": url, "scope": scope, "ok": False, "code": None, "ms": 0}
    req = urllib.request.Request(url, method="GET", headers={"User-Agent": "homelab-hub/1.0"})
    try:
        with urllib.request.urlopen(req, timeout=6) as resp:  # nosec B310 - scheme restricted to http/https above
            code = getattr(resp, "status", 200)
            ok = code < 400
    except urllib.error.HTTPError as exc:
        code = exc.code
        ok = code < 400
    except (urllib.error.URLError, OSError):
        code = None
        ok = False
    ms = int((time.monotonic() - t0) * 1000)
    return {"name": name, "url": url, "scope": scope, "ok": ok, "code": code, "ms": ms}


def _collect_skills(skills_dir: str) -> list[dict]:
    root = Path(skills_dir)
    if not root.is_dir():
        return []
    seen: set[str] = set()
    skills: list[dict] = []
    for path in sorted(root.rglob("SKILL.md")):
        rel = path.relative_to(root)
        if any(part.startswith(".") for part in rel.parts):
            continue  # .archive, .hub: not installed skills
        category = rel.parts[0] if len(rel.parts) >= 3 else "general"
        fm = parse_frontmatter(path.read_text(encoding="utf-8", errors="replace"))
        name = (fm.get("name") or path.parent.name).strip()
        if not name or name in seen:
            continue
        seen.add(name)
        skills.append({
            "name": name,
            "category": category,
            "description": fm.get("description", ""),
        })
    return skills


def _github_get(url: str, token: str | None) -> object:
    if not url.startswith("https://api.github.com/"):
        raise ValueError(f"disallowed GitHub API URL: {url}")
    headers = {"Accept": "application/vnd.github+json", "User-Agent": "homelab-hub/1.0"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=8) as resp:  # nosec B310 - restricted to https://api.github.com/ above
        return json.loads(resp.read().decode("utf-8"))


def _collect_github(creds_path: str, github_user: str, now_iso: str, errors: list[str]) -> dict | None:
    creds = _read_text(creds_path) or ""
    cred_re = re.compile(rf"https://{re.escape(github_user)}:([^@\s]+)@github\.com")
    m = cred_re.search(creds)
    token = m.group(1) if m else None
    repos_out: list[dict] = []
    try:
        repos = _github_get(f"https://api.github.com/users/{github_user}/repos?per_page=100", token)
    except Exception as exc:
        errors.append(f"github: {type(exc).__name__}")
        return None
    candidates = [r for r in (repos or []) if isinstance(r, dict) and not r.get("fork") and not r.get("archived")]

    def fetch_run(repo: dict) -> dict | None:
        rname = repo.get("name")
        try:
            data = _github_get(f"https://api.github.com/repos/{github_user}/{rname}/actions/runs?per_page=1", token)
        except Exception:
            return None
        runs = (data or {}).get("workflow_runs") or []
        if not runs:
            return None
        run0 = runs[0]
        return {
            "repo": rname,
            "url": repo.get("html_url"),
            "workflow": run0.get("name"),
            "status": run0.get("status"),
            "conclusion": run0.get("conclusion"),
            "branch": run0.get("head_branch"),
            "updated_at": run0.get("updated_at"),
            "run_url": run0.get("html_url"),
        }

    with ThreadPoolExecutor(max_workers=8) as pool:
        for item in pool.map(fetch_run, candidates):
            if item:
                repos_out.append(item)
    return {"fetched_at": now_iso, "repos": repos_out}


def _check_pc(host: str, port: int = 22) -> bool:
    try:
        with socket.create_connection((host, port), timeout=2):
            return True
    except OSError:
        return False


def _merge_config(overrides: dict | None) -> dict:
    cfg = copy.deepcopy(DEFAULT_CONFIG)
    if isinstance(overrides, dict):
        for k, v in overrides.items():
            if v is not None:
                cfg[k] = v
    return cfg


def load_config(path: str | None) -> dict:
    """Load JSON config from path, falling back to built-in defaults if missing."""
    if not path:
        return _merge_config(None)
    try:
        raw = Path(path).read_text(encoding="utf-8")
    except FileNotFoundError:
        return _merge_config(None)
    obj = json.loads(raw)
    if not isinstance(obj, dict):
        raise ValueError(f"Config must be a JSON object: {path}")
    return _merge_config(obj)


def _read_tail_text(path: str, max_bytes: int = 65536) -> str | None:
    try:
        with open(path, "rb") as f:
            f.seek(0, os.SEEK_END)
            size = f.tell()
            f.seek(max(0, size - max_bytes))
            return f.read().decode("utf-8", errors="replace")
    except OSError:
        return None


def _collect_restic(last_run_path: str, last_ok_path: str, log_path: str) -> dict:
    if not os.path.exists(last_run_path):
        return {"configured": False, "note": "no restic job found"}
    last_run_raw = _read_text(last_run_path)
    if last_run_raw is None:
        return {"configured": False, "note": "no restic job found"}
    last_run = last_run_raw.strip()
    last_ok_raw = _read_text(last_ok_path)
    last_ok = last_ok_raw.strip() if last_ok_raw is not None else None
    result = None
    log_tail = _read_tail_text(log_path, 65536)
    if log_tail:
        for line in log_tail.splitlines():
            m = RESTIC_LOG_RE.match(line)
            if m:
                result = m.group(1)
    return {
        "configured": True,
        "last_run": last_run,
        "last_ok": last_ok,
        "result": result,
        "ok": bool(last_run) and (last_ok == last_run),
    }


def _load_cache(path: str | None) -> dict:
    if not path:
        return {}
    raw = _read_text(path)
    if not raw:
        return {}
    try:
        obj = json.loads(raw)
        return obj if isinstance(obj, dict) else {}
    except json.JSONDecodeError:
        return {}


def _save_cache(path: str | None, cache: dict) -> None:
    if not path:
        return
    try:
        _atomic_write_json(path, redact(cache), mode=0o600)
    except OSError:
        pass


def _atomic_write_json(path: str, data: object, mode: int = 0o644) -> None:
    parent = os.path.dirname(os.path.abspath(path))
    if parent:
        os.makedirs(parent, exist_ok=True)
    tmp = f"{path}.tmp.{os.getpid()}"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, mode)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2)
        f.write("\n")
    os.chmod(tmp, mode)
    os.replace(tmp, path)


def build_data(
    runner=run,
    now: datetime | None = None,
    cache_path: str | None = None,
    proc_root: str = "/proc",
    sys_hwmon_glob: str = "/sys/class/hwmon/*",
    skills_dir: str | None = None,
    cron_path: str | None = None,
    creds_path: str | None = None,
    sample_delay: float = 0.5,
    url_checker=None,
    pc_checker=None,
    github_collector=None,
    config: dict | None = None,
) -> dict:
    """Collect and assemble the full Homelab Hub JSON payload."""
    t_start = time.monotonic()
    cfg = _merge_config(config)
    skills_dir = skills_dir if skills_dir is not None else cfg["skills_dir"]
    cron_path = cron_path if cron_path is not None else cfg["cron_path"]
    creds_path = creds_path if creds_path is not None else cfg["creds_path"]
    ct_docker = int(cfg.get("ct_docker") or 0)
    ct_paas = int(cfg.get("ct_paas") or 0)

    now_dt = now or datetime.now().astimezone()
    if now_dt.tzinfo is None:
        now_dt = now_dt.replace(tzinfo=timezone.utc)
    now_iso = now_dt.isoformat(timespec="seconds")
    now_ts = now_dt.timestamp()
    errors: list[str] = []

    def exec_cmd(cmd: list[str], timeout: int = 15, input_text: str | None = None) -> str | None:
        if runner is run:
            return run(cmd, timeout=timeout, input_text=input_text, errors=errors)
        try:
            res = runner(cmd, timeout=timeout, input_text=input_text) if input_text is not None else runner(cmd, timeout=timeout)
        except TypeError:
            res = runner(cmd, timeout)
        except Exception as exc:
            errors.append(f"{cmd[0]}: {type(exc).__name__}")
            return None
        if res is None:
            errors.append(f"{cmd[0]}: failed")
        return res

    def parse_json_cmd(cmd: list[str], fallback):
        raw = exec_cmd(cmd, timeout=15)
        if not raw:
            return fallback
        try:
            return json.loads(raw)
        except json.JSONDecodeError:
            errors.append(f"{cmd[0]}: bad json")
            return fallback

    host = _collect_host(exec_cmd, proc_root, sys_hwmon_glob, sample_delay)
    guest_names = {g["vmid"]: g["name"] for g in host["guests"]}
    guest_status = {g["vmid"]: g["status"] for g in host["guests"]}

    storage = {
        "disks": parse_lsblk(parse_json_cmd(["lsblk", "-J", "-b", "-o", "NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT,MODEL,ROTA"], {})),
        "pvesm": parse_pvesm(exec_cmd(["pvesm", "status"], timeout=10) or ""),
        "pvs": parse_pvs(parse_json_cmd(["pvs", "--reportformat", "json", "--units", "b", "--nosuffix"], {})),
        "lvs": parse_lvs(parse_json_cmd(["lvs", "--reportformat", "json", "--units", "b", "--nosuffix", "-o", "lv_name,vg_name,lv_size,data_percent,metadata_percent,pool_lv,lv_attr"], {})),
    }

    def parse_json_str(raw: str | None, label: str) -> dict:
        if not raw:
            return {}
        try:
            obj = json.loads(raw)
            return obj if isinstance(obj, dict) else {}
        except json.JSONDecodeError:
            errors.append(f"{label}: bad json")
            return {}

    def collect_ct(ctid: int, script: str) -> dict:
        if ctid <= 0:
            return {}
        if guest_status.get(ctid) != "running":
            errors.append(f"ct{ctid}: not running")
            return {}
        raw = exec_cmd(["pct", "exec", str(ctid), "--", "python3", "-"], timeout=15, input_text=script)
        return parse_json_str(raw, f"pct{ctid}")

    ct_docker_data = collect_ct(ct_docker, CT101_SCRIPT)
    ct_paas_data = collect_ct(ct_paas, CT102_SCRIPT)

    containers = []
    for ctid, ctdata in ((ct_docker, ct_docker_data), (ct_paas, ct_paas_data)):
        if ctid <= 0 or not ctdata:
            continue
        ctname = guest_names.get(ctid, f"ct-{ctid}")
        for c in ctdata.get("containers") or []:
            raw_name = c.get("Names", "")
            hosts = [h for h in (c.get("hosts") or []) if isinstance(h, str) and HOST_RE.fullmatch(h)]
            # coolify names containers by a random id; show the public host instead
            if hosts and re.match(r"^[a-z0-9]{24}(-|$)", raw_name):
                raw_name = hosts[0]
            containers.append({
                "ct": ctname,
                "name": raw_name,
                "image": c.get("Image", ""),
                "state": c.get("State", ""),
                "status": c.get("Status", ""),
                "health": _extract_health(c.get("Status", "")),
            })

    url_targets: list[tuple[str, str, str]] = []
    seen_urls: set[str] = set()
    public_hosts: list[str] = []
    for c in ct_paas_data.get("containers") or []:
        for h in c.get("hosts") or []:
            if isinstance(h, str) and HOST_RE.fullmatch(h) and h not in public_hosts:
                public_hosts.append(h)
    for h in cfg.get("public_extra_hosts") or []:
        if isinstance(h, str) and HOST_RE.fullmatch(h) and h not in public_hosts:
            public_hosts.append(h)
    for h in public_hosts:
        u = f"https://{h}"
        if u not in seen_urls:
            seen_urls.add(u)
            url_targets.append((h, u, "public"))

    tailnet_host = str(cfg.get("tailnet_host") or "").strip()
    docker_ct_name = guest_names.get(ct_docker, f"ct-{ct_docker}")
    for srv in ct_docker_data.get("serve") or []:
        port = srv.get("port")
        if not isinstance(port, int) or port in (443, 10000) or not tailnet_host:
            continue
        u = f"https://{tailnet_host}:{port}/"
        if u not in seen_urls:
            seen_urls.add(u)
            url_targets.append((f"{docker_ct_name}:{port}", u, "tailnet"))

    checker = url_checker or _check_url
    with ThreadPoolExecutor(max_workers=8) as pool:
        urls = list(pool.map(checker, url_targets))

    backup_items = []
    files_docker = sorted(ct_docker_data.get("backups") or [], key=lambda b: b.get("mtime", 0), reverse=True)
    if files_docker:
        newest = files_docker[0]
        mtime = float(newest["mtime"])
        age_h = round(max(0.0, (now_ts - mtime) / 3600.0), 1)
        off = ct_docker_data.get("offsite") or {}
        off_ok = bool(off.get("ok"))
        backup_items.append({
            "name": f"{guest_names.get(ct_docker, 'workhub')} nightly",
            "newest": newest["name"],
            "newest_at": datetime.fromtimestamp(mtime, tz=now_dt.tzinfo).isoformat(timespec="seconds"),
            "age_h": age_h,
            "size": int(newest.get("size") or 0),
            "offsite": off_ok,
            "offsite_at": off.get("at"),
            "ok": age_h < 30.0 and off_ok,
        })
    bdir_paas = ct_paas_data.get("newest_backup_dir")
    if isinstance(bdir_paas, dict) and bdir_paas.get("mtime"):
        mtime = float(bdir_paas["mtime"])
        age_h = round(max(0.0, (now_ts - mtime) / 3600.0), 1)
        backup_items.append({
            "name": f"{guest_names.get(ct_paas, 'cloudhost')} backups",
            "newest": bdir_paas.get("name"),
            "newest_at": datetime.fromtimestamp(mtime, tz=now_dt.tzinfo).isoformat(timespec="seconds"),
            "age_h": age_h,
            "size": None,
            "offsite": False,
            "offsite_at": None,
            "ok": age_h < 30.0,
        })

    restic = _collect_restic(cfg["offbox_last_run"], cfg["offbox_last_ok"], cfg["offbox_log"])

    cache = _load_cache(cache_path)
    cache_dirty = False

    def cached_or_fetch(key: str, fetcher):
        nonlocal cache_dirty
        entry = cache.get(key)
        if isinstance(entry, dict) and (now_ts - float(entry.get("ts") or 0)) < CACHE_TTL_S and "data" in entry:
            return entry["data"]
        val = fetcher()
        if val is not None:
            val = redact(val)
            cache[key] = {"ts": now_ts, "data": val}
            cache_dirty = True
            return val
        if isinstance(entry, dict) and "data" in entry:
            return entry["data"]
        return None

    quota_cmd = [str(x) for x in (cfg.get("quota_cmd") or []) if x]

    def fetch_quota():
        if not quota_cmd:
            return None
        raw = exec_cmd(quota_cmd, timeout=60)
        if not raw:
            return None
        try:
            q = json.loads(raw)
            rows = q.get("rows") if isinstance(q, dict) else []
            return {"fetched_at": now_iso, "rows": reduce_quota_rows(rows if isinstance(rows, list) else [])}
        except json.JSONDecodeError:
            errors.append("ai_quota: bad json")
            return None

    quota = cached_or_fetch("quota", fetch_quota) or {"fetched_at": now_iso, "rows": []}
    skills = cached_or_fetch("skills", lambda: _collect_skills(skills_dir)) or []
    github_user = str(cfg.get("github_user") or "").strip()
    if github_collector is not None:
        github = cached_or_fetch("github", github_collector) or {"fetched_at": now_iso, "repos": []}
    elif github_user:
        github = cached_or_fetch("github", lambda: _collect_github(creds_path, github_user, now_iso, errors)) or {"fetched_at": now_iso, "repos": []}
    else:
        github = {"fetched_at": None, "repos": []}
    if cache_dirty:
        _save_cache(cache_path, cache)

    cron_txt = _read_text(cron_path)
    cron = []
    if cron_txt:
        try:
            cron = reduce_cron(json.loads(cron_txt))
        except json.JSONDecodeError:
            errors.append("cron: bad json")

    pc_host = str(cfg.get("pc_host") or "").strip()
    pc_port = int(cfg.get("pc_port") or 22)
    if pc_checker is not None:
        pc_obj = {"online": bool(pc_checker()), "checked_at": now_iso}
    elif pc_host:
        pc_obj = {"online": _check_pc(pc_host, pc_port), "checked_at": now_iso}
    else:
        pc_obj = None

    links = [
        {"name": str(lnk["name"]), "url": str(lnk["url"])}
        for lnk in (cfg.get("links") or [])
        if isinstance(lnk, dict) and lnk.get("name") and lnk.get("url")
    ]

    payload = {
        "generated_at": now_iso,
        "collector": {"seconds": round(time.monotonic() - t_start, 2), "errors": errors},
        "host": host,
        "storage": storage,
        "services": {"containers": containers, "urls": urls},
        "backups": {
            "items": backup_items,
            "restic": restic,
        },
        "quota": quota,
        "cron": cron,
        "github": github,
        "skills": skills,
        "pc": pc_obj,
        "links": links,
    }
    return redact(payload)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Collect homelab hub status JSON.")
    ap.add_argument("--config", default="/etc/homelab-hub/config.json")
    ap.add_argument("--out", default="/var/lib/homelab-hub/data.json")
    ap.add_argument("--cache", default="/var/lib/homelab-hub/cache.json")
    ap.add_argument("--push-ct", type=int, default=None)
    ap.add_argument("--push-path", default=None)
    args = ap.parse_args(argv)

    cfg = load_config(args.config)
    data = build_data(cache_path=args.cache, config=cfg)
    _atomic_write_json(args.out, data)
    if args.push_ct is not None and args.push_path:
        push_errs: list[str] = []
        run(["pct", "push", str(args.push_ct), args.out, args.push_path, "--perms", "0644"], timeout=15, errors=push_errs)
        if push_errs:
            print("; ".join(push_errs), file=sys.stderr)
            return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
