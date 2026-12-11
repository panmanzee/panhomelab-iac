#!/usr/bin/env bash
# Stitch recorded terminal MP4s, live Homelab Hub PNGs, and Grafana overview still into docs/demo/homelab.gif
# (<= 8 MB, <= 45 s, 1200 px wide, loops).
set -euo pipefail

FRAMES_DIR=${1:-.demo-cache/frames}
OUT_GIF=${2:-docs/demo/homelab.gif}
GRAFANA_IMG=${3:-docs/img/homelab-dashboard.png}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

FONT=/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf
[ -f "$FONT" ] || FONT=/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf

norm_video() {
  local in="$1" out="$2" target_max="$3" label="$4"
  local dur factor
  printf '%s' "$label" > "$WORK/label.txt"
  dur=$(ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "$in")
  factor=$(python3 -c "d=float('$dur'); m=float('$target_max'); print(f'{m/d:.4f}' if d > m else '1.0')")
  ffmpeg -y -i "$in" -vf "setpts=${factor}*PTS,fps=8,scale=1200:764:flags=lanczos,pad=1200:800:0:36:color=#1a1b26,drawtext=fontfile=${FONT}:textfile=${WORK}/label.txt:expansion=none:fontcolor=#7aa2f7:fontsize=18:x=20:y=9" \
    -c:v libx264 -pix_fmt yuv420p -an "$out" >/dev/null 2>&1
}

norm_image() {
  local in="$1" out="$2" dur="$3" label="$4" extra_vf="${5:-}"
  printf '%s' "$label" > "$WORK/label.txt"
  local vf="fps=8"
  if [ -n "$extra_vf" ]; then
    vf="${vf},${extra_vf}"
  fi
  vf="${vf},scale=1200:764:force_original_aspect_ratio=decrease:flags=lanczos,pad=1200:800:(1200-iw)/2:36+(764-ih)/2:color=#1a1b26,drawtext=fontfile=${FONT}:textfile=${WORK}/label.txt:expansion=none:fontcolor=#7aa2f7:fontsize=18:x=20:y=9"
  ffmpeg -y -loop 1 -t "$dur" -i "$in" \
    -vf "$vf" \
    -c:v libx264 -pix_fmt yuv420p -an "$out" >/dev/null 2>&1
}

norm_video "$FRAMES_DIR/01-terraform.mp4"   "$WORK/01.mp4" 6.0 "1. Terraform: fmt, validate, tflint & mocked lxc module tests (9/9 pass)"
norm_video "$FRAMES_DIR/02-ansible.mp4"     "$WORK/02.mp4" 6.0 "2. Ansible: yamllint, ansible-lint (production) & 4-inventory syntax-check"
norm_video "$FRAMES_DIR/03-tests.mp4"       "$WORK/03.mp4" 8.0 "3. Offline suites: state-backup (20), hub (12 unit + lint) & monitoring (promtool)"
norm_image "$FRAMES_DIR/04-hub-overview.png" "$WORK/04.mp4" 4.0 "4. Live Homelab Hub (Tailscale :8448): services, containers & host stats"
norm_image "$FRAMES_DIR/05-hub-storage.png"  "$WORK/05.mp4" 3.5 "5. Live Homelab Hub (Tailscale :8448): Proxmox storage pools & thin LVs"
norm_image "$FRAMES_DIR/06-hub-backups.png"  "$WORK/06.mp4" 3.5 "6. Live Homelab Hub (Tailscale :8448): GitHub Actions CI & off-site backups"
norm_image "$GRAFANA_IMG"                    "$WORK/07.mp4" 4.0 "7. Grafana Overview (docs/img/homelab-dashboard.png): Host CPU, RAM, Load & Disk I/O" "crop=1500:820:0:0"

cat > "$WORK/list.txt" <<EOF
file '$WORK/01.mp4'
file '$WORK/02.mp4'
file '$WORK/03.mp4'
file '$WORK/04.mp4'
file '$WORK/05.mp4'
file '$WORK/06.mp4'
file '$WORK/07.mp4'
EOF

ffmpeg -y -f concat -safe 0 -i "$WORK/list.txt" -c copy "$WORK/joined.mp4" >/dev/null 2>&1
joined_dur=$(ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "$WORK/joined.mp4")
echo "Joined duration: ${joined_dur}s"

mkdir -p "$(dirname "$OUT_GIF")"
for colors in 192 128 96; do
  ffmpeg -y -i "$WORK/joined.mp4" -vf "fps=8,palettegen=max_colors=${colors}:stats_mode=full" "$WORK/palette.png" >/dev/null 2>&1
  ffmpeg -y -i "$WORK/joined.mp4" -i "$WORK/palette.png" -lavfi "fps=8,paletteuse=dither=bayer:bayer_scale=3" -loop 0 "$OUT_GIF" >/dev/null 2>&1
  sz=$(stat -c%s "$OUT_GIF")
  echo "Built $OUT_GIF (${sz} bytes, max_colors=${colors})"
  if [ "$sz" -le 8000000 ]; then
    break
  fi
done
