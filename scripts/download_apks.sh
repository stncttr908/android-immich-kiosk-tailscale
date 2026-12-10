#!/usr/bin/env bash
set -euo pipefail

# Download required APKs for Android digital photo frame provisioning into ./apks/
# Uses universal / armeabi-v7a-compatible builds because most 1 GB RAM RK3326 frames
# run a 32-bit Android Go userland even on 64-bit Cortex-A35 silicon.
#
# Usage:
#   ./scripts/download_apks.sh [options]
#
# Options:
#   --with-wireguard     Also download the official WireGuard Android APK (minSdk 21)
#   --with-immichframe   Also download the native ImmichFrame Android APK
#   --all                Download all optional APKs alongside the default bundle
#   -h, --help           Show this help message

WITH_WIREGUARD=false
WITH_IMMICHFRAME=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --with-wireguard)
      WITH_WIREGUARD=true
      shift
      ;;
    --with-immichframe)
      WITH_IMMICHFRAME=true
      shift
      ;;
    --all)
      WITH_WIREGUARD=true
      WITH_IMMICHFRAME=true
      shift
      ;;
    -h|--help)
      sed -n '3,16p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APK_DIR="${SCRIPT_DIR}/../apks"
mkdir -p "$APK_DIR"

echo "==> Downloading APKs into ${APK_DIR}"

# 1. Tailscale Universal APK (stable track from pkgs.tailscale.com)
echo "--> [1/3] Fetching latest stable Tailscale universal APK..."
TS_STABLE_PAGE="$(curl -fsSL https://pkgs.tailscale.com/stable/)"
TS_APK_NAME="$(printf '%s\n' "$TS_STABLE_PAGE" | grep -Eo 'tailscale-android-universal-[0-9.]+\.apk' | head -n 1 || true)"
if [[ -z "$TS_APK_NAME" ]]; then
  echo "Warning: Could not parse exact filename from pkgs.tailscale.com/stable/."
  echo "         Download manually from https://pkgs.tailscale.com/stable/ or F-Droid and save as apks/tailscale.apk"
else
  curl -fL --progress-bar "https://pkgs.tailscale.com/stable/${TS_APK_NAME}" -o "${APK_DIR}/tailscale.apk"
  echo "    Saved ${TS_APK_NAME} -> apks/tailscale.apk"
fi

# 2. Fully Kiosk Browser Universal APK
echo "--> [2/3] Fetching Fully Kiosk Browser APK..."
curl -fL --progress-bar "https://www.fully-kiosk.com/files/Fully-Kiosk-Browser.apk" -o "${APK_DIR}/fully-kiosk.apk"
echo "    Saved Fully-Kiosk-Browser.apk -> apks/fully-kiosk.apk"

# 3. KISS Launcher (lightweight fallback HOME launcher to prevent FallbackHome boot hangs)
echo "--> [3/3] Fetching latest KISS Launcher release APK from GitHub..."
KISS_URL="$(curl -fsSL https://api.github.com/repos/Neamar/KISS/releases/latest \
  | grep -Eo 'https://github.com/Neamar/KISS/releases/download/[^"]+\.apk' | head -n 1 || true)"
if [[ -z "$KISS_URL" ]]; then
  echo "Warning: Could not query GitHub Releases API for KISS Launcher."
  echo "         Download manually from https://github.com/Neamar/KISS/releases and save as apks/kiss.apk"
else
  curl -fL --progress-bar "$KISS_URL" -o "${APK_DIR}/kiss.apk"
  echo "    Saved $(basename "$KISS_URL") -> apks/kiss.apk"
fi

# Optional: WireGuard Android APK (minSdk 21, useful for Android 6.0-7.1 or WireGuard fallback)
if [[ "$WITH_WIREGUARD" == "true" ]]; then
  echo "--> [Optional] Fetching latest official WireGuard Android APK..."
  WG_PAGE="$(curl -fsSL https://download.wireguard.com/android-client/ || true)"
  WG_APK_NAME="$(printf '%s\n' "$WG_PAGE" | grep -Eo 'com\.wireguard\.android-[0-9.]+\.apk' | sort -V | tail -n 1 || true)"
  if [[ -z "$WG_APK_NAME" ]]; then
    echo "Warning: Could not parse filename from https://download.wireguard.com/android-client/."
    echo "         Download manually from https://www.wireguard.com/install/ and save as apks/wireguard.apk"
  else
    curl -fL --progress-bar "https://download.wireguard.com/android-client/${WG_APK_NAME}" -o "${APK_DIR}/wireguard.apk"
    echo "    Saved ${WG_APK_NAME} -> apks/wireguard.apk"
  fi
fi

# Optional: Native ImmichFrame Android APK (ideal for older WebViews < Chromium 75 or native preference)
if [[ "$WITH_IMMICHFRAME" == "true" ]]; then
  echo "--> [Optional] Fetching latest ImmichFrame Android APK from GitHub..."
  IF_ASSETS="$(curl -fsSL https://api.github.com/repos/immichFrame/ImmichFrame_Android/releases/latest \
    | grep -Eo 'https://github.com/immichFrame/ImmichFrame_Android/releases/download/[^"]+\.apk' || true)"
  IF_URL="$(printf '%s\n' "$IF_ASSETS" | grep -E 'universal|armeabi-v7a' | head -n 1 || true)"
  if [[ -z "$IF_URL" ]]; then
    IF_URL="$(printf '%s\n' "$IF_ASSETS" | head -n 1 || true)"
  fi
  if [[ -z "$IF_URL" ]]; then
    echo "Warning: Could not query GitHub Releases API for ImmichFrame_Android."
    echo "         Download manually from https://github.com/immichFrame/ImmichFrame_Android/releases and save as apks/immichframe.apk"
  else
    curl -fL --progress-bar "$IF_URL" -o "${APK_DIR}/immichframe.apk"
    echo "    Saved $(basename "$IF_URL") -> apks/immichframe.apk"
  fi
fi

echo ""
echo "==> Done! Verify files in ${APK_DIR}:"
ls -lh "$APK_DIR"
