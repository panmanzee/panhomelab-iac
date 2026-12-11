# Demo Recording Notes

Recorded on **2026-12-10** inside WSL2 Ubuntu (`6.6.87.2-microsoft-standard-WSL2`, Docker `29.1.3`) using `vhs v2.0.0` (`dda4e9d`), headless Chromium (`1410x898`, Playwright `chromium-1255`) over the Tailscale tailnet, `node v22.12.0`, and `ffmpeg 6.1.1`.

## Output Artifacts

- `docs/demo/homelab.gif`: `1200x800`, `35.01 s` (`8 fps`), `3,917,309` bytes (`3.7 MiB`); `docs/demo/homelab.mp4` has the same frames (`1.5 MB`), `max_colors=192`, infinite loop (`-loop 0`).
- `docs/demo/record-demo.sh`: end-to-end runner that initializes Terraform offline (`-backend=false`), records the three VHS terminal scenes, captures live Homelab Hub screenshots over Tailscale, and builds the GIF.
- `docs/demo/scene-01-terraform.tape`, `scene-02-ansible.tape`, `scene-03-tests.tape`: VHS terminal recordings of offline Terraform, Ansible, and test-suite checks.
- `docs/demo/capture-hub.mjs`: headless Chromium capture script; the hub URL comes from the `HUB_URL` environment variable (a tailnet URL, shown here as the placeholder `https://workhub.example.ts.net:8448/`; the script exits with a message if it is unset).
- `docs/demo/build-gif.sh`: normalizes terminal MP4s, live Homelab Hub PNGs, and the cropped Grafana host overview (`docs/img/homelab-dashboard.png`, `1500x820`) to `1200x800` and encodes `docs/demo/homelab.gif` via 2-pass `palettegen`/`paletteuse`.

## Prerequisites for a re-run

`vhs`, `ffmpeg`, Node 22 and Playwright with Chromium, plus `HUB_URL` exported (`export HUB_URL=https://workhub.example.ts.net:8448/`, replace with your own hub URL). The capture script loads Playwright from `PW_MODULE_PATH` and Chromium from `CHROME_PATH` (defaults point at the cache used for this recording); install with `npm i playwright && npx playwright install chromium` and set both variables.

## Exact Commands Run

```bash
# 1. Full offline CI suite (8m7s, exit code 0)
bash scripts/check-all.sh

# 2. Record terminal checks, capture live Homelab Hub, and stitch GIF
bash docs/demo/record-demo.sh

# 3. Inspect output GIF dimensions, duration, and byte size
ffprobe -v error -show_entries stream=width,height -show_entries format=duration,size docs/demo/homelab.gif
```

## Measured Numbers & Timestamps (UTC, 2026-12-10)

### Offline Verification (`scripts/check-all.sh`, `14:40:02Z`–`14:48:09Z`, `8m7s`)
- **Terraform (`v1.9.8`) & TFLint (`0.55.1`):**
  - `terraform fmt -check -recursive terraform`: clean (exit `0`).
  - `terraform -chdir=terraform/envs/sandbox validate` & `terraform/envs/prod validate`: `Success!` (retains the known `timeout_start` deprecation warning documented in `README.md`).
  - `tflint` on `terraform/modules/lxc`, `terraform/envs/sandbox`, `terraform/envs/prod`: `0` issues.
  - `terraform -chdir=terraform/modules/lxc test` (mocked provider): **`9 passed, 0 failed`**.
- **YAML & Ansible (`yamllint 1.38.0`, `ansible-lint 26.11.1`, `ansible-core 2.21.7`):**
  - `yamllint -s .`: clean (exit `0`).
  - `ansible-lint`: `Passed: 0 failure(s), 0 warning(s) in 61 files processed of 69 encountered. Profile 'production' was required, and it passed.`
  - `ansible-playbook site.yml --syntax-check` across all 4 inventories (`sandbox`, `prod-pct`, `workhub-local`, `host-local`): all `4` passed (`playbook: site.yml`).
- **Test suites (`tests/*.test.sh`):**
  - `tests/state-backup.test.sh` (`age v1.4.0`): **`passed 20, failed 0`** (`1.307s` standalone).
  - `tests/hub.test.sh`: **`12` collector unit tests `OK` (`0.018s`)**, rendered compose/nginx/systemd/config, pinned digest, `127.0.0.1:8010:8080`, `read_only: true`, CSP (`2` locations), `node --check app.js`, and static site/secret scan all `ok` (`6.222s` standalone).
  - `tests/monitoring.test.sh`: `3` Grafana dashboards valid, `docker compose config`, `promtool check config` (`SUCCESS`), `6/6` images pinned by digest, `6/6` services with `mem_limit`, loopback port checks (+ `6` negative controls), container hardening (`cap_drop ALL`, `no-new-privileges`, `pids_limit`/`cpus`/`mem_limit`, log rotation), Grafana anonymous access off, and no secret in compose all `ok` (`3.869s` standalone).
  - `tests/ansible-base.test.sh` (inside `ubuntu:24.04` container): **`ANSIBLE BASE TEST PASSED`** (`ok=6 changed=2` without keys; `ok=7 changed=3` with key + sudoers; `ok=7 changed=0` idempotent; `ok=6 changed=0` with `base_admin_sudo_nopasswd=false`).
- **Security scan (`aquasec/trivy:0.77.0`):**
  - `trivy fs --scanners misconfig,secret --severity HIGH,CRITICAL --exit-code 1`: `0` misconfigurations (`terraform/envs/prod`, `terraform/envs/sandbox`), `0` secrets, **`ALL CHECKS PASSED`**.

### Demo Recording & Live Captures (`14:55:08Z`–`14:58:55Z`)
- **VHS scenes:**
  - `01-terraform.mp4`: `7.52s` raw -> capped to `6.0s` in GIF (`fmt`, `prod validate`, `tflint`, `terraform test` `9/9`).
  - `02-ansible.mp4`: `13.80s` raw -> capped to `6.0s` in GIF (`yamllint`, `ansible-lint`, `4`-inventory `--syntax-check`).
  - `03-tests.mp4`: `16.76s` raw -> capped to `8.0s` in GIF (`state-backup.test.sh`, `hub.test.sh`, `monitoring.test.sh`).
- **Live Homelab Hub (`HUB_URL`, placeholder `https://workhub.example.ts.net:8448/`, HTTP `200`, captured at `14:58Z`):**
  - `04-hub-overview.png` (`4.0s`): host `panhomelab` (`CPU 1.5% (4c)`, `Temp 57 °C`, `Load 0.38 / 0.74 / 0.86`, `Uptime 11d 19h`, `Memory 4.5 GiB / 7.6 GiB (59%)`, guests `hermes-agent (100)`, `workhub (101)`, `cloudhost (102)`), `36` containers up / `2` down (`25/27` on `workhub`, `11/11` on `cloudhost`), `13/14` URLs passing, `2/2` backups healthy.
  - `05-hub-storage.png` (`3.5s`): `sda` (`465.8 GiB HDD`), `zram0` (`1.9 GiB`), pools `local` (`59.2%`) and `local-lvm` (`16.43%`), Proxmox thin LVs.
  - `06-hub-backups.png` (`3.5s`): `CI` (`9` repos `success`, including `panhomelab-iac main ci`) and `Backups` (`workhub nightly` `11.9 h ago` `off-site: yes`, `cloudhost backups` `11.6 h ago` `off-site: no`, `Restic` `18.7 h ago OK`).
- **Grafana still frame (`4.0s`):**
  - Reused `docs/img/homelab-dashboard.png` (`1500x1900`), cropped to the top `1500x820` (`Host` row + 8 stat panels: Host uptime `1.5 weeks`, CPU `28%`, RAM `56%`, Swap `23%`, Root disk `64%`, CPU package `64 °C`, LXC running `2`, Newest backup `10.2 hours`).

## Re-capture 2026-12-11

The terminal scenes were re-recorded and the Hub re-captured on 2026-12-11 (~15:16Z) after two changes: the tapes now use repo-relative paths and drop ansible-lint `WARNING` noise (`2>&1 | grep -v ^WARNING`), and `capture-hub.mjs` hides the Hub's private quota card and Jobs/Skills panels. Hub values in the GIF are from that capture (36 containers up / 2 down, 13/14 URLs, 2/2 backups), so they differ slightly from the 2026-12-10 list above.

## Notes & What Is Not Shown

- **No Proxmox credentials on the recording PC:** No `terraform apply`, `terraform destroy`, or production `terraform plan` / `ansible-playbook` against Proxmox was run; all infrastructure checks shown in the terminal scenes are strictly offline (`fmt`, `validate`, `tflint`, mocked `terraform test`, `yamllint`, `ansible-lint`, `--syntax-check`, and `tests/*.test.sh`).
- **Grafana login gate:** Live Grafana (`:8451`) requires authentication, so the existing verified screenshot [`docs/img/homelab-dashboard.png`](../img/homelab-dashboard.png) was reused as a still frame instead of logging in during recording.
- **Container converge test omitted from GIF:** `tests/ansible-base.test.sh` passed in the full `scripts/check-all.sh` run (`ANSIBLE BASE TEST PASSED`), and was omitted from the 35s terminal recording to keep the GIF concise and readable without speeding past container apt/pip output.
