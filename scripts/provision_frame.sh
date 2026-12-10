#!/usr/bin/env bash
set -euo pipefail

# Provision an Android Digital Photo Frame (Android 8.0+ / API 26+, or Android 5.0+ with
# --wg-conf; reference baseline: Android 11 Go / RK3326 / KJM 107K) for unattended
# Immich Kiosk (or native ImmichFrame) + Tailscale (or optional WireGuard) operation.
#
# Usage:
#   ./scripts/provision_frame.sh [options]
#
# Options:
#   --env-file <path>              Load variables from an env file (see examples/env.example)
#   --serial <adb-serial>          Target a specific ADB device serial
#   --url <kiosk-url>              Target Immich Kiosk URL (or Immich server URL for immichframe)
#   --client <fully|immichframe>   Display client to install (default: fully)
#   --wifi-ssid <ssid>             Connect to primary Wi-Fi as a system-owned network (SDK >= 29)
#   --wifi-pass <passphrase>       Passphrase for primary Wi-Fi (ignored if --wifi-security open)
#   --wifi-security <wpa2|wpa3|open>  Security type for primary Wi-Fi (default: wpa2)
#   --secondary-wifi-ssid <ssid>   Pre-stage destination Wi-Fi (e.g., parents' house SSID)
#   --secondary-wifi-pass <pass>   Passphrase for destination Wi-Fi
#   --secondary-wifi-security <sec> Security type for destination Wi-Fi (default: --wifi-security)
#   --wg-conf <path-to-conf>       Use WireGuard APK + config instead of Tailscale
#   --extra-disable-pkgs <list>    Comma- or space-separated extra package names to disable
#   --keep-stock-app               Do not disable stock frame launcher (alias: --keep-frameo)
#   --yes                          Skip interactive confirmation prompts (e.g. SDK < 29 Wi-Fi check)
#   -h, --help                     Show this help message

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
APK_DIR="${REPO_ROOT}/apks"

SERIAL="${ADB_SERIAL:-}"
START_URL="${IMMICH_KIOSK_URL:-}"
KIOSK_CLIENT="${KIOSK_CLIENT:-fully}"
WIFI_SSID="${PRIMARY_WIFI_SSID:-}"
WIFI_PASS="${PRIMARY_WIFI_PASS:-}"
WIFI_SEC="${WIFI_SECURITY:-wpa2}"
SEC_WIFI_SSID="${SECONDARY_WIFI_SSID:-}"
SEC_WIFI_PASS="${SECONDARY_WIFI_PASS:-}"
SEC_WIFI_SEC="${SECONDARY_WIFI_SECURITY:-}"
EXTRA_BLOAT_PKGS="${EXTRA_BLOAT_PKGS:-}"
WG_CONF=""
KEEP_STOCK_APP=false
ASSUME_YES=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --env-file)
      ENV_FILE="${2:-}"
      if [[ ! -f "$ENV_FILE" ]]; then
        echo "Error: Env file not found: $ENV_FILE" >&2
        exit 1
      fi
      # shellcheck disable=SC1090
      set -a && source "$ENV_FILE" && set +a
      SERIAL="${SERIAL:-${ADB_SERIAL:-}}"
      START_URL="${START_URL:-${IMMICH_KIOSK_URL:-}}"
      KIOSK_CLIENT="${KIOSK_CLIENT:-fully}"
      WIFI_SSID="${WIFI_SSID:-${PRIMARY_WIFI_SSID:-}}"
      WIFI_PASS="${WIFI_PASS:-${PRIMARY_WIFI_PASS:-}}"
      WIFI_SEC="${WIFI_SEC:-${WIFI_SECURITY:-wpa2}}"
      SEC_WIFI_SSID="${SEC_WIFI_SSID:-${SECONDARY_WIFI_SSID:-}}"
      SEC_WIFI_PASS="${SEC_WIFI_PASS:-${SECONDARY_WIFI_PASS:-}}"
      SEC_WIFI_SEC="${SEC_WIFI_SEC:-${SECONDARY_WIFI_SECURITY:-}}"
      EXTRA_BLOAT_PKGS="${EXTRA_BLOAT_PKGS:-}"
      shift 2
      ;;
    --serial)
      SERIAL="${2:-}"
      shift 2
      ;;
    --url)
      START_URL="${2:-}"
      shift 2
      ;;
    --client)
      KIOSK_CLIENT="${2:-}"
      shift 2
      ;;
    --wifi-ssid)
      WIFI_SSID="${2:-}"
      shift 2
      ;;
    --wifi-pass)
      WIFI_PASS="${2:-}"
      shift 2
      ;;
    --wifi-security)
      WIFI_SEC="${2:-}"
      shift 2
      ;;
    --secondary-wifi-ssid)
      SEC_WIFI_SSID="${2:-}"
      shift 2
      ;;
    --secondary-wifi-pass)
      SEC_WIFI_PASS="${2:-}"
      shift 2
      ;;
    --secondary-wifi-security)
      SEC_WIFI_SEC="${2:-}"
      shift 2
      ;;
    --wg-conf)
      WG_CONF="${2:-}"
      shift 2
      ;;
    --extra-disable-pkgs)
      EXTRA_BLOAT_PKGS="${2:-}"
      shift 2
      ;;
    --keep-stock-app|--keep-frameo)
      KEEP_STOCK_APP=true
      shift
      ;;
    --yes|-y)
      ASSUME_YES=true
      shift
      ;;
    -h|--help)
      sed -n '3,26p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

SEC_WIFI_SEC="${SEC_WIFI_SEC:-$WIFI_SEC}"

case "$KIOSK_CLIENT" in
  fully|immichframe) ;;
  *)
    echo "Error: Invalid --client '${KIOSK_CLIENT}'. Expected 'fully' or 'immichframe'." >&2
    exit 1
    ;;
esac

case "$WIFI_SEC" in
  wpa2|wpa3|open) ;;
  *)
    echo "Error: Invalid --wifi-security '${WIFI_SEC}'. Expected 'wpa2', 'wpa3', or 'open'." >&2
    exit 1
    ;;
esac

case "$SEC_WIFI_SEC" in
  wpa2|wpa3|open) ;;
  *)
    echo "Error: Invalid --secondary-wifi-security '${SEC_WIFI_SEC}'. Expected 'wpa2', 'wpa3', or 'open'." >&2
    exit 1
    ;;
esac

TS_APK="${APK_DIR}/tailscale.apk"
WG_APK="${APK_DIR}/wireguard.apk"
FKB_APK="${APK_DIR}/fully-kiosk.apk"
IF_APK="${APK_DIR}/immichframe.apk"
KISS_APK="${APK_DIR}/kiss.apk"

if [[ -z "$START_URL" && "$KIOSK_CLIENT" == "fully" ]]; then
  echo "Error: Target URL is required (--url <url> or IMMICH_KIOSK_URL in --env-file)." >&2
  exit 1
fi
if [[ -n "$WG_CONF" && ! -f "$WG_CONF" ]]; then
  echo "Error: WireGuard config file not found: $WG_CONF" >&2
  exit 1
fi
if [[ ! -f "$KISS_APK" ]]; then
  echo "Error: Missing ${KISS_APK}. Run ./scripts/download_apks.sh first." >&2
  exit 1
fi
if [[ "$KIOSK_CLIENT" == "fully" && ! -f "$FKB_APK" ]]; then
  echo "Error: Missing ${FKB_APK}. Run ./scripts/download_apks.sh first." >&2
  exit 1
fi
if [[ "$KIOSK_CLIENT" == "immichframe" && ! -f "$IF_APK" ]]; then
  echo "Error: Missing ${IF_APK}. Run ./scripts/download_apks.sh --with-immichframe first." >&2
  exit 1
fi
if [[ -n "$WG_CONF" && ! -f "$WG_APK" ]]; then
  echo "Error: Missing ${WG_APK} for --wg-conf mode. Run ./scripts/download_apks.sh --with-wireguard first." >&2
  exit 1
fi
if [[ -z "$WG_CONF" && ! -f "$TS_APK" ]]; then
  echo "Error: Missing ${TS_APK} for Tailscale mode. Run ./scripts/download_apks.sh first." >&2
  exit 1
fi

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

if [[ -z "$SERIAL" ]]; then
  DEVICES=()
  while IFS= read -r dev; do
    [[ -n "$dev" ]] && DEVICES+=("$dev")
  done < <(adb devices | awk 'NR>1 && $2=="device" {print $1}')
  if [[ ${#DEVICES[@]} -ne 1 ]]; then
    echo "Error: Expected exactly 1 connected ADB device, found ${#DEVICES[@]}. Pass --serial <serial>." >&2
    adb devices -l
    exit 1
  fi
  SERIAL="${DEVICES[0]}"
fi

ADB=(adb -s "$SERIAL")
SDK_VER="$("${ADB[@]}" shell getprop ro.build.version.sdk | tr -d '\r[:space:]')"
MODEL="$("${ADB[@]}" shell getprop ro.product.model | tr -d '\r')"
ABI="$("${ADB[@]}" shell getprop ro.product.cpu.abi | tr -d '\r[:space:]')"

echo "==> Target Device: ${MODEL} (Serial: ${SERIAL}, SDK: ${SDK_VER}, ABI: ${ABI}, Client: ${KIOSK_CLIENT})"

if [[ -z "$WG_CONF" && "$SDK_VER" -lt 26 ]]; then
  echo "Error: Device reports Android SDK ${SDK_VER} (< 26 / Android 8.0)." >&2
  echo "       Official Tailscale requires Android 8.0+ (API 26+). Use --wg-conf with WireGuard (minSdk 21) or see docs/guides/02-hardware-divergences.md." >&2
  exit 1
fi

echo "==> [1/6] Enabling persistent TCP ADB on port 5555"
"${ADB[@]}" shell setprop persist.adb.tcp.port 5555 || true
"${ADB[@]}" tcpip 5555
sleep 2
"${ADB[@]}" wait-for-device
TCP_PORT="$("${ADB[@]}" shell getprop persist.adb.tcp.port | tr -d '\r[:space:]')"
echo "    persist.adb.tcp.port = ${TCP_PORT:-unset (check OEM build)}"

echo "==> [2/6] Applying OS display, Doze, Wi-Fi sleep, and animation hardening"
"${ADB[@]}" shell '
settings put global stay_on_while_plugged_in 7
settings put system screen_off_timeout 2147483647
settings put secure lockscreen.disabled 1
settings put secure screensaver_enabled 0
settings put global wake_when_plugged_or_unplugged 0
settings put global window_animation_scale 0.0
settings put global transition_animation_scale 0.0
settings put global animator_duration_scale 0.0
settings put global auto_time 1
settings put global auto_time_zone 1
settings put system accelerometer_rotation 0
settings put global wifi_sleep_policy 2
settings put global wifi_power_save 0
settings put global wifi_suspend_optimizations_enabled 0
settings put global low_power 0
settings put global app_standby_enabled 0
settings put global adb_allowed_connection_time 0
'

if [[ -n "$WG_CONF" ]]; then
  echo "==> [3/6] Installing WireGuard, ${KIOSK_CLIENT}, and KISS fallback launcher"
  "${ADB[@]}" install -r -g "$WG_APK"
else
  echo "==> [3/6] Installing Tailscale, ${KIOSK_CLIENT}, and KISS fallback launcher"
  "${ADB[@]}" install -r -g "$TS_APK"
fi

if [[ "$KIOSK_CLIENT" == "immichframe" ]]; then
  "${ADB[@]}" install -r -g "$IF_APK"
else
  "${ADB[@]}" install -r -g "$FKB_APK"
fi
"${ADB[@]}" install -r -g "$KISS_APK"

echo "==> [4/6] Whitelisting Doze & granting background/kiosk appops"
if [[ -n "$WG_CONF" ]]; then
  "${ADB[@]}" shell '
  dumpsys deviceidle whitelist +com.wireguard.android || true
  appops set com.wireguard.android RUN_IN_BACKGROUND allow || true
  appops set com.wireguard.android RUN_ANY_IN_BACKGROUND allow || true
  '
else
  "${ADB[@]}" shell '
  dumpsys deviceidle whitelist +com.tailscale.ipn || true
  appops set com.tailscale.ipn RUN_IN_BACKGROUND allow || true
  appops set com.tailscale.ipn RUN_ANY_IN_BACKGROUND allow || true
  '
fi

if [[ "$KIOSK_CLIENT" == "immichframe" ]]; then
  "${ADB[@]}" shell '
  dumpsys deviceidle whitelist +com.immichframe.immichframe || true
  appops set com.immichframe.immichframe RUN_IN_BACKGROUND allow || true
  '
else
  "${ADB[@]}" shell '
  dumpsys deviceidle whitelist +de.ozerov.fully || true
  appops set de.ozerov.fully SYSTEM_ALERT_WINDOW allow || true
  appops set de.ozerov.fully WRITE_SETTINGS allow || true
  appops set de.ozerov.fully RUN_IN_BACKGROUND allow || true
  '
fi

# Stage system-owned Wi-Fi BEFORE disabling stock frame apps (networks joined inside
# Frameo/OEM kiosks on Android 10/11 belong to that app and vanish when it is disabled!)
if [[ -n "$WIFI_SSID" ]] || [[ -n "$SEC_WIFI_SSID" ]]; then
  if [[ "$SDK_VER" -ge 29 ]]; then
    echo "==> [5/6] Staging system-owned Wi-Fi networks (${WIFI_SEC})"
    if command -v python3 >/dev/null 2>&1; then
      PRIMARY_WIFI_SSID="$WIFI_SSID" PRIMARY_WIFI_PASS="$WIFI_PASS" PRIMARY_WIFI_SEC="$WIFI_SEC" \
      SECONDARY_WIFI_SSID="$SEC_WIFI_SSID" SECONDARY_WIFI_PASS="$SEC_WIFI_PASS" SECONDARY_WIFI_SEC="$SEC_WIFI_SEC" \
      python3 - "$SERIAL" <<'PYEOF'
import os, shlex, subprocess, sys
serial = sys.argv[1]

def stage_wifi(subcmd, ssid, sec, psk):
    if not ssid:
        return
    if sec == "open":
        cmd = f"cmd wifi {subcmd} {shlex.quote(ssid)} open"
    else:
        if not psk:
            print(f"Warning: Skipping {ssid} (no passphrase provided for {sec})", file=sys.stderr)
            return
        cmd = f"cmd wifi {subcmd} {shlex.quote(ssid)} {sec} {shlex.quote(psk)}"
    subprocess.run(["adb", "-s", serial, "shell", cmd], check=True)

stage_wifi("connect-network", os.environ.get("PRIMARY_WIFI_SSID", ""), os.environ.get("PRIMARY_WIFI_SEC", "wpa2"), os.environ.get("PRIMARY_WIFI_PASS", ""))
stage_wifi("add-network", os.environ.get("SECONDARY_WIFI_SSID", ""), os.environ.get("SECONDARY_WIFI_SEC", "wpa2"), os.environ.get("SECONDARY_WIFI_PASS", ""))
PYEOF
    else
      echo "    Warning: python3 not found locally; running pure-shell cmd wifi staging."
      if [[ -n "$WIFI_SSID" ]]; then
        if [[ "$WIFI_SEC" == "open" ]]; then
          "${ADB[@]}" shell "cmd wifi connect-network $(printf '%q' "$WIFI_SSID") open"
        elif [[ -n "$WIFI_PASS" ]]; then
          "${ADB[@]}" shell "cmd wifi connect-network $(printf '%q' "$WIFI_SSID") ${WIFI_SEC} $(printf '%q' "$WIFI_PASS")"
        fi
      fi
      if [[ -n "$SEC_WIFI_SSID" ]]; then
        if [[ "$SEC_WIFI_SEC" == "open" ]]; then
          "${ADB[@]}" shell "cmd wifi add-network $(printf '%q' "$SEC_WIFI_SSID") open"
        elif [[ -n "$SEC_WIFI_PASS" ]]; then
          "${ADB[@]}" shell "cmd wifi add-network $(printf '%q' "$SEC_WIFI_SSID") ${SEC_WIFI_SEC} $(printf '%q' "$SEC_WIFI_PASS")"
        fi
      fi
    fi
  else
    echo "==> [5/6] SDK ${SDK_VER} (< 29) detected — 'cmd wifi' CLI is unavailable"
    echo "    Opening Android Wi-Fi Settings on the frame..."
    "${ADB[@]}" shell am start -a android.settings.WIFI_SETTINGS >/dev/null 2>&1 || true
    WLAN_IP="$("${ADB[@]}" shell "ip -4 addr show wlan0 2>/dev/null | awk '/inet /{print \$2}'" | tr -d '\r[:space:]')"
    echo "    Current wlan0 IP: ${WLAN_IP:-none}"
    if [[ "$KEEP_STOCK_APP" == "false" && "$ASSUME_YES" == "false" && -t 0 ]]; then
      echo "    IMPORTANT: Join Wi-Fi inside Android Settings (NOT the stock frame app) before disabling the stock app."
      read -r -p "    Confirm system Wi-Fi is connected before disabling stock launcher [y/N]: " CONFIRM_WIFI
      if [[ ! "$CONFIRM_WIFI" =~ ^[Yy]$ ]]; then
        echo "    Keeping stock frame app enabled for now (re-run with --yes once Wi-Fi is joined in Android Settings)."
        KEEP_STOCK_APP=true
      fi
    fi
  fi
else
  echo "==> [5/6] Skipping CLI Wi-Fi staging (no --wifi-ssid provided)"
  if [[ "$SDK_VER" -lt 29 && "$KEEP_STOCK_APP" == "false" ]]; then
    WLAN_IP="$("${ADB[@]}" shell "ip -4 addr show wlan0 2>/dev/null | awk '/inet /{print \$2}'" | tr -d '\r[:space:]')"
    echo "    Current wlan0 IP: ${WLAN_IP:-none}"
    echo "    IMPORTANT: On SDK < 29, ensure Wi-Fi was joined via Android System Settings, NOT the stock frame app!"
    if [[ "$ASSUME_YES" == "false" && -t 0 ]]; then
      read -r -p "    Confirm system Wi-Fi is configured and proceed with disabling stock launcher? [y/N]: " CONFIRM_WIFI
      if [[ ! "$CONFIRM_WIFI" =~ ^[Yy]$ ]]; then
        echo "    Keeping stock frame app enabled for now (re-run with --yes once ready)."
        KEEP_STOCK_APP=true
      fi
    fi
  else
    echo "    IMPORTANT: Ensure Wi-Fi was joined via Android System Settings, NOT inside the stock frame app!"
  fi
fi

echo "==> [6/6] Reversible debloat (preserving Settings, VpnDialogs, WebView, SystemUI)"
# Persistent vendor FOTA apps (like com.bnd.update) reject 'pm disable-user' and can
# crash-loop on CONNECTIVITY_CHANGE; fall back to 'pm uninstall -k --user 0' (reversible
# anytime via 'adb shell cmd package install-existing <pkg>').
BLOAT_PKGS=(
  com.DeviceTest
  com.cghs.stresstest
  com.bnd.update
  android.rockchip.update.service
  com.adups.fota
  com.adups.fota.sysoper
  com.redstone.ota.ui
  com.softwinner.update
  com.actions.ota
  com.android.calculator2
  com.android.calendar
  com.android.deskclock
  com.android.music
  com.android.gallery3d
  com.android.quicksearchbox
  com.android.egg
  com.android.dreams.basic
  com.android.wallpaperpicker
  com.android.printspooler
  com.android.printservice.recommendation
  com.android.traceur
)

if [[ -n "$EXTRA_BLOAT_PKGS" ]]; then
  IFS=', ' read -r -a EXTRA_ARR <<< "$EXTRA_BLOAT_PKGS"
  for epkg in "${EXTRA_ARR[@]}"; do
    [[ -n "$epkg" ]] && BLOAT_PKGS+=("$epkg")
  done
fi

for pkg in "${BLOAT_PKGS[@]}"; do
  if "${ADB[@]}" shell pm list packages "$pkg" 2>/dev/null | grep -qx "package:${pkg}"; then
    "${ADB[@]}" shell pm disable-user --user 0 "$pkg" >/dev/null 2>&1 \
      || "${ADB[@]}" shell pm uninstall -k --user 0 "$pkg" >/dev/null 2>&1 \
      || true
  fi
done

if [[ "$KEEP_STOCK_APP" == "false" ]]; then
  echo "    Disabling known stock frame kiosk apps (KISS fallback launcher is installed to prevent boot stall)"
  STOCK_FRAME_PKGS=(
    net.frameo.frame
    net.frameo.android
    io.frameo
    com.zeasn.frame
    com.uhale.photoframe
    com.uhale.frame
    com.vphoto.frame
    com.joyhong.frame
    com.photoshare.frame
  )
  for frame_pkg in "${STOCK_FRAME_PKGS[@]}"; do
    if "${ADB[@]}" shell pm list packages "$frame_pkg" 2>/dev/null | grep -qx "package:${frame_pkg}"; then
      echo "    - Disabling ${frame_pkg}"
      "${ADB[@]}" shell pm disable-user --user 0 "$frame_pkg" >/dev/null 2>&1 \
        || "${ADB[@]}" shell pm uninstall -k --user 0 "$frame_pkg" >/dev/null 2>&1 \
        || true
      "${ADB[@]}" shell am force-stop "$frame_pkg" >/dev/null 2>&1 || true
    fi
  done

  REMAINING_HOMES="$("${ADB[@]}" shell pm query-activities --brief -a android.intent.action.MAIN -c android.intent.category.HOME 2>/dev/null | tr -d '\r' || true)"
  if [[ -n "$REMAINING_HOMES" ]]; then
    echo "    Remaining HOME activities:"
    printf '%s\n' "$REMAINING_HOMES" | sed 's/^/      /'
    echo "    (If an unknown OEM frame app is still listed above, disable it with --extra-disable-pkgs <pkg>;"
    echo "     on repurposed stock Android tablets, keeping the standard system launcher is harmless.)"
  fi
fi

if [[ -n "$WG_CONF" ]]; then
  echo "==> Staging WireGuard config zip with PersistentKeepalive = 25"
  TMP_DIR="$(mktemp -d)"
  trap 'rm -rf "$TMP_DIR"' EXIT
  CONF_BASENAME="$(basename "$WG_CONF")"
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$WG_CONF" "${TMP_DIR}/${CONF_BASENAME}" <<'PYEOF'
import sys
src, dst = sys.argv[1], sys.argv[2]
with open(src, "r", encoding="utf-8") as f:
    text = f.read()
if "PersistentKeepalive" not in text:
    if not text.endswith("\n"):
        text += "\n"
    text += "PersistentKeepalive = 25\n"
with open(dst, "w", encoding="utf-8") as f:
    f.write(text)
PYEOF
  else
    cp "$WG_CONF" "${TMP_DIR}/${CONF_BASENAME}"
    grep -q "PersistentKeepalive" "${TMP_DIR}/${CONF_BASENAME}" || printf '\nPersistentKeepalive = 25\n' >> "${TMP_DIR}/${CONF_BASENAME}"
  fi
  (cd "$TMP_DIR" && zip -q wg-frame.zip "$CONF_BASENAME")
  "${ADB[@]}" push "${TMP_DIR}/wg-frame.zip" /sdcard/Download/wg-frame.zip >/dev/null
  echo ""
  echo "==> Provisioning complete (WireGuard mode)!"
  echo "    Staged /sdcard/Download/wg-frame.zip (delete from /sdcard/Download after importing)."
else
  echo ""
  echo "==> Provisioning complete (Tailscale mode, client=${KIOSK_CLIENT})!"
  echo "    Next steps (see docs/guides/01-end-to-end-setup.md):"
  echo "      1. Open Tailscale -> Accounts -> Use an auth key (tagged or key-expiry disabled)"
  echo "      2. Enable Always-on VPN in Android VPN Settings (keep 'Block connections without VPN' OFF!)"
  if [[ "$KIOSK_CLIENT" == "immichframe" ]]; then
    echo "      3. Open ImmichFrame and configure your Immich URL + read-only API key"
  else
    echo "      3. Open Fully Kiosk -> set Start URL to: ${START_URL}"
    echo "      4. Enable Keep Screen On, Launch on Boot, Force Immersive, Auto Reload on Network Reconnect = ON, Auto Reload after Page Error = 30 (keep Auto Reload on Internet Reconnect = OFF!)"
  fi
fi
