"""Unit tests for Homelab Hub collector parsers and build_data()."""

from datetime import datetime, timezone, timedelta
import json
import os
from pathlib import Path
import re
import stat
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SAMPLES = Path(__file__).resolve().parent / "samples"
COLLECTOR_DIR = ROOT / "ansible" / "roles" / "hub" / "files"
if str(COLLECTOR_DIR) not in sys.path:
    sys.path.insert(0, str(COLLECTOR_DIR))

import hub_collect as hc  # noqa: E402


SECRET_PATTERNS = (
    r"gh" + r"p_",
    r"github_" + r"pat_",
    r"gh[opsur]_[A-Za-z0-9]{20,}",
    r"(?<![A-Za-z0-9])sk-",
    r"xox" + r"[bp]-",
    r"AK" + r"IA",
    r"ts" + r"key-",
    r"PVEAPI" + r"Token=",
    r"-----" + r"BEGIN",
    r"pass" + r"word",
    r"tok" + r"en=",
    r"sec" + r"ret=",
    r"api_" + r"key=",
    r"Bea" + r"rer ",
    r"://[^/\s:@]+:[^/\s@]+@",
)


class TestParsers(unittest.TestCase):
    def test_parse_pct_list(self):
        text = (SAMPLES / "pct_list.txt").read_text(encoding="utf-8")
        guests = hc.parse_pct_list(text)
        self.assertEqual(len(guests), 3)
        self.assertEqual(guests[0], {"vmid": 100, "name": "hermes-agent", "status": "stopped", "type": "lxc"})
        self.assertEqual(guests[1], {"vmid": 101, "name": "workhub", "status": "running", "type": "lxc"})
        self.assertEqual(guests[2], {"vmid": 102, "name": "cloudhost", "status": "running", "type": "lxc"})

    def test_parse_pvesm(self):
        text = (SAMPLES / "pvesm.txt").read_text(encoding="utf-8")
        pools = hc.parse_pvesm(text)
        self.assertEqual(len(pools), 2)
        self.assertEqual(pools[0]["name"], "local")
        self.assertEqual(pools[0]["total"], 98497780 * 1024)
        self.assertEqual(pools[0]["pct"], 58.13)
        self.assertEqual(pools[1]["name"], "local-lvm")
        self.assertEqual(pools[1]["type"], "lvmthin")
        self.assertEqual(pools[1]["pct"], 16.31)

    def test_parse_lsblk_and_ignore_loop(self):
        obj = json.loads((SAMPLES / "lsblk.json").read_text(encoding="utf-8"))
        obj["blockdevices"].append({"name": "loop0", "size": 1048576, "type": "loop", "rota": False})
        disks = hc.parse_lsblk(obj)
        self.assertEqual([d["name"] for d in disks], ["sda", "zram0"])
        self.assertEqual(disks[0]["model"], "ST500LM021-1KJ152")
        self.assertTrue(disks[0]["rota"])
        self.assertEqual([p["name"] for p in disks[0]["parts"]], ["sda1", "sda2", "sda3"])
        self.assertEqual(disks[0]["parts"][1]["mount"], "/boot/efi")

    def test_parse_pvs(self):
        obj = json.loads((SAMPLES / "pvs.json").read_text(encoding="utf-8"))
        pvs = hc.parse_pvs(obj)
        self.assertEqual(pvs, [{"pv": "/dev/sda3", "vg": "pve", "size": 499029901312, "free": 17184063488}])

    def test_parse_lvs(self):
        obj = json.loads((SAMPLES / "lvs.json").read_text(encoding="utf-8"))
        lvs = hc.parse_lvs(obj)
        by_name = {row["lv"]: row for row in lvs}
        self.assertEqual(by_name["vm-101-disk-0"]["vmid"], 101)
        self.assertEqual(by_name["vm-101-disk-0"]["data_pct"], 56.77)
        self.assertEqual(by_name["vm-102-disk-0"]["vmid"], 102)
        self.assertEqual(by_name["data"]["meta_pct"], 1.05)
        self.assertIsNone(by_name["root"]["data_pct"])
        self.assertIsNone(by_name["root"]["vmid"])

    def test_parse_frontmatter(self):
        md = (
            "---\n"
            "name: watchers\n"
            "description: >\n"
            "  Poll RSS feeds\n"
            "  and status pages.\n"
            "---\n\n# Watchers\n"
        )
        fm = hc.parse_frontmatter(md)
        self.assertEqual(fm["name"], "watchers")
        self.assertEqual(fm["description"], "Poll RSS feeds and status pages.")

    def test_reduce_cron_strips_unsafe_fields(self):
        raw = {
            "jobs": [
                {
                    "id": "1",
                    "name": "homelab-hub",
                    "schedule_display": "every 5m",
                    "enabled": True,
                    "state": "scheduled",
                    "last_run_at": "2026-12-09T23:45:00+07:00",
                    "last_status": "ok",
                    "next_run_at": "2026-12-09T23:50:00+07:00",
                    "failure_streak": 0,
                    "prompt": "secret prompt with token=abc",
                    "last_error": "secret error",
                    "deliver": {"channel": "discord"},
                    "script": "/root/secret.sh",
                }
            ]
        }
        reduced = hc.reduce_cron(raw)
        self.assertEqual(len(reduced), 1)
        self.assertEqual(
            set(reduced[0].keys()),
            {"name", "schedule", "enabled", "state", "last_run_at", "last_status", "next_run_at", "failure_streak"},
        )
        self.assertEqual(reduced[0]["schedule"], "every 5m")

    def test_reduce_quota_rows_allowlist(self):
        rows = [
            {
                "plan": "Claude",
                "label": "Weekly",
                "used_pct": 78,
                "resets_at": "2026-12-14T00:00:00+07:00",
                "secret": "gh" + "p_should_be_dropped",
                "raw": {"token": "abc"},
            }
        ]
        reduced = hc.reduce_quota_rows(rows)
        self.assertEqual(len(reduced), 1)
        self.assertEqual(set(reduced[0].keys()), {"plan", "label", "used_pct", "resets_at"})

    def test_host_regex(self):
        self.assertIsNotNone(hc.HOST_RE.fullmatch("portfolio.pandeploy.dev"))
        self.assertIsNotNone(hc.HOST_RE.fullmatch("sub-1.example.com"))
        self.assertIsNone(hc.HOST_RE.fullmatch("evil.com/x"))
        self.assertIsNone(hc.HOST_RE.fullmatch("a:b@c"))
        self.assertIsNone(hc.HOST_RE.fullmatch("evil.com:8080"))

    def test_redact(self):
        sample = {
            "ok": "vm-101-disk-0",
            "ok_url": "https://portfolio.pandeploy.dev/path",
            "short_gh": "gho_short",
            "list": [
                "gh" + "p_1234567890",
                "github_" + "pat_abcdef",
                "gh" + "o_" + "A" * 20,
                "gh" + "s_" + "B" * 20,
                "sk-" + "proj-secret",
                "xox" + "b-123-456",
                "xox" + "p-123-456",
                "AK" + "IAIOSFODNN7EXAMPLE",
                "ts" + "key-auth-k12345",
                "PVEAPI" + "Token=user@pve!id=secret",
                "-----" + "BEGIN OPENSSH PRIVATE KEY-----",
                "my pass" + "word is 123",
                "url?tok" + "en=xyz",
                "url?sec" + "ret=xyz",
                "url?api_" + "key=xyz",
                "Bea" + "rer supersecret",
                "https://" + "alice:s3cr3t" + "@example.com/repo",
                "BEA" + "RER UPPERCASE",
                "PASS" + "WORD=mixed",
                "Sec" + "ret=case",
                "Api_" + "Key=case",
                "pveapi" + "token=lower",
                "TS" + "KEY-UPPER",
            ],
        }
        out = hc.redact(sample)
        self.assertEqual(out["ok"], "vm-101-disk-0")
        self.assertEqual(out["ok_url"], "https://portfolio.pandeploy.dev/path")
        self.assertEqual(out["short_gh"], "gho_short")
        for item in out["list"]:
            self.assertEqual(item, "[redacted]")


class TestBuildData(unittest.TestCase):
    def test_build_data_mocked_no_secrets(self):
        tz = timezone(timedelta(hours=7))
        fixed_now = datetime(2026, 12, 9, 23, 50, 0, tzinfo=tz)

        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            proc = tmp / "proc"
            proc.mkdir()
            (proc / "uptime").write_text("941000.5 1234.0\n", encoding="utf-8")
            (proc / "loadavg").write_text("0.42 0.55 0.61 1/120 999\n", encoding="utf-8")
            (proc / "meminfo").write_text(
                "MemTotal:        8000000 kB\n"
                "MemAvailable:    3200000 kB\n"
                "SwapTotal:      10000000 kB\n"
                "SwapFree:        7500000 kB\n",
                encoding="utf-8",
            )
            (proc / "stat").write_text("cpu  1000 0 500 8500 0 0 0 0 0 0\n", encoding="utf-8")

            for line in (SAMPLES / "hwmon.txt").read_text(encoding="utf-8").splitlines():
                parts = line.split()
                if len(parts) == 2:
                    hw_name = Path(parts[0]).parent.name
                    hw_dir = tmp / hw_name
                    hw_dir.mkdir()
                    (hw_dir / "name").write_text(parts[1] + "\n", encoding="utf-8")
                    (hw_dir / "temp1_input").write_text("51000\n" if parts[1] == "coretemp" else "62000\n", encoding="utf-8")

            skills_dir = tmp / "skills"
            (skills_dir / "devops" / "watchers").mkdir(parents=True)
            (skills_dir / "devops" / "watchers" / "SKILL.md").write_text(
                "---\nname: watchers\ndescription: Poll RSS feeds\n---\n",
                encoding="utf-8",
            )
            (skills_dir / "leaky").mkdir(parents=True)
            (skills_dir / "leaky" / "SKILL.md").write_text(
                "---\nname: leaky\ndescription: " + "gh" + "p_should_be_redacted\n---\n",
                encoding="utf-8",
            )

            cron_file = tmp / "jobs.json"
            cron_file.write_text(
                json.dumps({
                    "jobs": [{
                        "name": "homelab-hub",
                        "schedule_display": "every 5m",
                        "enabled": True,
                        "state": "scheduled",
                        "last_run_at": "2026-12-09T23:45:00+07:00",
                        "last_status": "ok",
                        "next_run_at": "2026-12-09T23:55:00+07:00",
                        "failure_streak": 0,
                        "prompt": "Bea" + "rer secret_should_not_appear",
                    }]
                }),
                encoding="utf-8",
            )

            creds_file = tmp / "git-credentials"
            creds_file.write_text("https://panmanzee:" + "gh" + "p_FakeTokenValue@github.com\n", encoding="utf-8")

            pct_text = (SAMPLES / "pct_list.txt").read_text(encoding="utf-8")
            pvesm_text = (SAMPLES / "pvesm.txt").read_text(encoding="utf-8")
            lsblk_text = (SAMPLES / "lsblk.json").read_text(encoding="utf-8")
            pvs_text = (SAMPLES / "pvs.json").read_text(encoding="utf-8")
            lvs_text = (SAMPLES / "lvs.json").read_text(encoding="utf-8")
            ct101_containers = [
                json.loads(line)
                for line in (SAMPLES / "docker101.jsonl").read_text(encoding="utf-8").splitlines()
                if line.strip()
            ]
            ct102_containers = [
                json.loads(line)
                for line in (SAMPLES / "docker102.jsonl").read_text(encoding="utf-8").splitlines()
                if line.strip()
            ]

            ct101_payload = {
                "containers": ct101_containers,
                "backups": [{"name": "homelab-20261209-030001.tar.gz", "size": 16000000, "mtime": fixed_now.timestamp() - 7200}],
                "offsite": {"at": "2026-12-09T03:04:19+07:00", "ok": True},
                "serve": [{"port": 8451, "proxy": "http://127.0.0.1:3000"}, {"port": 443, "proxy": "http://127.0.0.1:8080"}],
            }
            ct102_payload = {
                "containers": ct102_containers + [
                    {"Names": "bad-host", "Image": "example:1", "State": "running", "Status": "Up 1 hour", "hosts": ["evil.com/x", "a:b@c"]}
                ],
                "newest_backup_dir": {"name": "2026-12-09", "mtime": fixed_now.timestamp() - 3600},
            }

            pct_exec_calls = []

            def fake_runner(cmd, timeout=15, input_text=None):
                if cmd[:2] == ["pct", "list"]:
                    return pct_text
                if cmd[:2] == ["pvesm", "status"]:
                    return pvesm_text
                if cmd[0] == "lsblk":
                    return lsblk_text
                if cmd[0] == "pvs":
                    return pvs_text
                if cmd[0] == "lvs":
                    return lvs_text
                if cmd[:2] == ["pct", "exec"]:
                    pct_exec_calls.append(cmd[2])
                    if cmd[2] == "101":
                        return json.dumps(ct101_payload)
                    if cmd[2] == "102":
                        return json.dumps(ct102_payload)
                if cmd[0] == "python3" and "ai_quota.py" in cmd[1]:
                    return json.dumps({
                        "rows": [{
                            "plan": "Claude",
                            "label": "Weekly",
                            "used_pct": 78,
                            "resets_at": "2026-12-14T00:00:00+07:00",
                            "extra_secret": "sk-" + "should-be-stripped",
                        }]
                    })
                return None

            def fake_url_checker(item):
                name, url, scope = item
                return {"name": name, "url": url, "scope": scope, "ok": True, "code": 200, "ms": 42}

            def fake_github():
                return {
                    "fetched_at": fixed_now.isoformat(timespec="seconds"),
                    "repos": [{
                        "repo": "panhomelab-iac",
                        "url": "https://github.com/panmanzee/panhomelab-iac",
                        "workflow": "ci",
                        "status": "completed",
                        "conclusion": "success",
                        "branch": "main",
                        "updated_at": "2026-12-09T18:00:00+07:00",
                        "run_url": "https://github.com/panmanzee/panhomelab-iac/actions/runs/1",
                    }],
                }

            cache_file = tmp / "cache.json"
            data = hc.build_data(
                runner=fake_runner,
                now=fixed_now,
                cache_path=str(cache_file),
                proc_root=str(proc),
                sys_hwmon_glob=str(tmp / "hwmon*"),
                skills_dir=str(skills_dir),
                cron_path=str(cron_file),
                creds_path=str(creds_file),
                sample_delay=0,
                url_checker=fake_url_checker,
                pc_checker=lambda: True,
                github_collector=fake_github,
                config={
                    "offbox_last_run": str(tmp / "missing.last-run"),
                    "offbox_last_ok": str(tmp / "missing.last-ok"),
                    "offbox_log": str(tmp / "missing.log"),
                },
            )

            self.assertEqual(pct_exec_calls, ["101", "102"])
            self.assertEqual(data["generated_at"], "2026-12-09T23:50:00+07:00")
            self.assertEqual(data["host"]["temp_c"], 51.0)
            self.assertEqual(len(data["services"]["containers"]), len(ct101_containers) + len(ct102_containers) + 1)
            self.assertEqual(data["services"]["containers"][len(ct101_containers)]["name"], "portfolio.pandeploy.dev")
            checked_names = [u["name"] for u in data["services"]["urls"]]
            self.assertNotIn("evil.com/x", checked_names)
            self.assertNotIn("a:b@c", checked_names)
            # Tailnet port 443 must be excluded from URL checks; 8451 kept
            tailnet_urls = [u for u in data["services"]["urls"] if u["scope"] == "tailnet"]
            self.assertEqual(len(tailnet_urls), 1)
            self.assertIn(":8451/", tailnet_urls[0]["url"])
            self.assertTrue(data["pc"]["online"])
            self.assertEqual(data["skills"][0]["category"], "devops")
            self.assertEqual(data["skills"][1]["description"], "[redacted]")
            self.assertEqual(set(data["quota"]["rows"][0].keys()), {"plan", "label", "used_pct", "resets_at"})
            self.assertEqual(data["backups"]["restic"], {"configured": False, "note": "no restic job found"})
            self.assertEqual(stat.S_IMODE(os.stat(cache_file).st_mode), 0o600)
            cache_text = cache_file.read_text(encoding="utf-8")
            self.assertNotIn("should_be_redacted", cache_text)

            serialized = json.dumps(data)
            for pat in SECRET_PATTERNS:
                self.assertIsNone(re.search(pat, serialized, re.IGNORECASE), f"Secret pattern matched: {pat}")

    def test_stopped_ct_skips_pct_exec_and_restic_configured(self):
        tz = timezone(timedelta(hours=7))
        fixed_now = datetime(2026, 12, 10, 0, 10, 0, tzinfo=tz)

        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            proc = tmp / "proc"
            proc.mkdir()
            (proc / "uptime").write_text("100.0 50.0\n", encoding="utf-8")
            (proc / "loadavg").write_text("0.10 0.10 0.10 1/50 100\n", encoding="utf-8")
            (proc / "meminfo").write_text("MemTotal: 1000 kB\nMemAvailable: 500 kB\n", encoding="utf-8")
            (proc / "stat").write_text("cpu 100 0 50 850 0 0 0 0 0 0\n", encoding="utf-8")

            last_run = tmp / "offbox.last-run"
            last_ok = tmp / "offbox.last-ok"
            log_file = tmp / "offbox.log"
            last_run.write_text("2026-12-10T00:05:00Z\n", encoding="utf-8")
            last_ok.write_text("2026-12-10T00:05:00Z\n", encoding="utf-8")
            # Put an older FAIL outside the 64 KB tail, and OK inside the tail
            log_file.write_text(
                "2026-12-08T00:00:00Z FAIL old\n" + ("x" * 70000) + "\n2026-12-10T00:05:00Z OK done\n",
                encoding="utf-8",
            )

            pct_exec_calls = []

            def fake_runner(cmd, timeout=15, input_text=None):
                if cmd[:2] == ["pct", "list"]:
                    return "VMID Status Lock Name\n101 running workhub\n102 stopped cloudhost\n"
                if cmd[:2] == ["pct", "exec"]:
                    pct_exec_calls.append(cmd[2])
                    return json.dumps({"containers": [], "backups": [], "offsite": None, "serve": []})
                return "{}"

            data = hc.build_data(
                runner=fake_runner,
                now=fixed_now,
                proc_root=str(proc),
                sys_hwmon_glob=str(tmp / "hwmon*"),
                skills_dir=str(tmp / "no-skills"),
                cron_path=str(tmp / "no-cron.json"),
                creds_path=str(tmp / "no-creds"),
                sample_delay=0,
                url_checker=lambda item: {"name": item[0], "url": item[1], "scope": item[2], "ok": True, "code": 200, "ms": 1},
                pc_checker=lambda: False,
                github_collector=lambda: {"fetched_at": fixed_now.isoformat(), "repos": []},
                config={
                    "offbox_last_run": str(last_run),
                    "offbox_last_ok": str(last_ok),
                    "offbox_log": str(log_file),
                },
            )
            self.assertEqual(pct_exec_calls, ["101"])
            self.assertIn("ct102: not running", data["collector"]["errors"])
            self.assertEqual(
                data["backups"]["restic"],
                {
                    "configured": True,
                    "last_run": "2026-12-10T00:05:00Z",
                    "last_ok": "2026-12-10T00:05:00Z",
                    "result": "OK",
                    "ok": True,
                },
            )

            last_run.write_text("2026-12-10T01:05:00Z\n", encoding="utf-8")
            log_file.write_text("2026-12-10T01:05:00Z FAIL repo locked\n", encoding="utf-8")
            data_fail = hc.build_data(
                runner=fake_runner,
                now=fixed_now,
                proc_root=str(proc),
                sys_hwmon_glob=str(tmp / "hwmon*"),
                skills_dir=str(tmp / "no-skills"),
                cron_path=str(tmp / "no-cron.json"),
                creds_path=str(tmp / "no-creds"),
                sample_delay=0,
                url_checker=lambda item: {"name": item[0], "url": item[1], "scope": item[2], "ok": True, "code": 200, "ms": 1},
                pc_checker=lambda: False,
                github_collector=lambda: {"fetched_at": fixed_now.isoformat(), "repos": []},
                config={
                    "offbox_last_run": str(last_run),
                    "offbox_last_ok": str(last_ok),
                    "offbox_log": str(log_file),
                },
            )
            self.assertEqual(
                data_fail["backups"]["restic"],
                {
                    "configured": True,
                    "last_run": "2026-12-10T01:05:00Z",
                    "last_ok": "2026-12-10T00:05:00Z",
                    "result": "FAIL",
                    "ok": False,
                },
            )


if __name__ == "__main__":
    unittest.main()
