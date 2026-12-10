#!/usr/bin/env bash
set -euo pipefail

# Read-only hardware & firmware fingerprint collector for community GitHub Issues.
# Does not query Wi-Fi SSIDs, and automatically redacts device serial numbers,
# MAC addresses, and IPv4/IPv6 addresses so output is safe to paste directly.
#
# Usage:
#   ./scripts/collect_frame_info.sh [--serial <adb-serial>]

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SERIAL=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --serial)
      SERIAL="${2:-}"
      shift 2
      ;;
    -h|--help)
      echo "Usage: $0 [--serial <adb-serial>]"
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

if [[ -z "$SERIAL" ]]; then
  DEVICES=()
  while IFS= read -r dev; do
    [[ -n "$dev" ]] && DEVICES+=("$dev")
  done < <(adb devices | awk 'NR>1 && $2=="device" {print $1}')
  if [[ ${#DEVICES[@]} -ne 1 ]]; then
    echo "Error: Expected 1 connected ADB device, found ${#DEVICES[@]}. Pass --serial <serial>." >&2
    exit 1
  fi
  SERIAL="${DEVICES[0]}"
fi

ADB=(adb -s "$SERIAL")

RAW_REPORT="$("${ADB[@]}" shell '
echo "### Identity & Build"
for p in \
  ro.product.manufacturer \
  ro.product.brand \
  ro.product.model \
  ro.product.device \
  ro.product.board \
  ro.hardware \
  ro.board.platform \
  ro.build.version.release \
  ro.build.version.sdk \
  ro.build.display.id \
  ro.build.type \
  ro.build.tags \
  ro.config.low_ram \
  ro.sf.hwrotation \
  ro.product.cpu.abi \
  ro.product.cpu.abilist \
  persist.sys.usb.config \
  persist.adb.tcp.port; do
  printf "%s=%s\n" "$p" "$(getprop "$p")"
done

echo ""
echo "### Kernel & Root / SELinux"
uname -a 2>/dev/null || true
printf "SELinux: " && (getenforce 2>/dev/null || echo "unknown")
ls -l /system/xbin/su /system/bin/su 2>/dev/null || echo "No su binary in /system/{bin,xbin}"

echo ""
echo "### Display"
wm size 2>/dev/null || true
wm density 2>/dev/null || true

echo ""
echo "### Memory & Swap"
free -m 2>/dev/null || cat /proc/meminfo | head -n 8
cat /proc/swaps 2>/dev/null || true

echo ""
echo "### Storage (/data & /system)"
df -h /data /system /product 2>/dev/null || df -h /data 2>/dev/null || true
mount | grep -E " /data | /system | / " 2>/dev/null || true

echo ""
echo "### System WebView"
dumpsys webviewupdate 2>/dev/null | grep -E "Current WebView|Minimum|Valid package|Fallback" || pm dump com.android.webview | grep -E "versionName|codePath" | head -n 6 || true

echo ""
echo "### Preinstalled Frame / Launcher / Updater Packages"
pm list packages 2>/dev/null | grep -Ei "frameo|zeasn|uhale|kiosk|update|vpn|webview|launcher" | sort || true

echo ""
echo "### Battery / Power Subsystem"
dumpsys battery 2>/dev/null | grep -E "AC powered|USB powered|level|voltage|present" || true
' | tr -d '\r')"

# Scrub any accidental serials, MACs, IPv4, or IPv6 addresses before printing
SANITIZED="$(printf '%s\n' "$RAW_REPORT" | SERIAL_TO_REDACT="$SERIAL" python3 -c '
import os, re, sys
text = sys.stdin.read()
serial = os.environ.get("SERIAL_TO_REDACT", "")
if serial and len(serial) >= 4:
    text = text.replace(serial, "<REDACTED_SERIAL>")
text = re.sub(r"([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}", "<REDACTED_MAC>", text)
text = re.sub(r"\b(?:10|172\.(?:1[6-9]|2\d|3[01])|192\.168|100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7]))(?:\.\d{1,3}){2,3}\b", "<REDACTED_IP>", text)
text = re.sub(r"(?<![0-9A-Fa-f:])(?:[0-9A-Fa-f]{1,4}:){2,7}[0-9A-Fa-f]{0,4}(?:%[0-9A-Za-z._-]+)?(?![0-9A-Fa-f:])", "<REDACTED_IPV6>", text)
text = re.sub(r"\b(?:fe80|fc[0-9a-f]{2}|fd[0-9a-f]{2})::[0-9a-f:]*(?:%[0-9A-Za-z._-]+)?\b", "<REDACTED_IPV6>", text, flags=re.IGNORECASE)
print(text, end="")
')"

echo "=================================================================="
echo " Safe-to-Share Hardware Report (Serials, MACs & IPs Redacted)"
echo "=================================================================="
printf '%s\n' "$SANITIZED"
