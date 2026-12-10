# TL;DR Quickstart (5 Minutes End-to-End)

No backstory—just the exact commands and taps to take an **Android 8.0+ (API 26+)** frame from out-of-the-box to an unattended **Tailscale + Immich Kiosk** display. *(On Android 8.0–9 / SDK 26–28, join Wi-Fi in Android System Settings before disabling the stock frame app. Need the "why" or hit a snag? See the [Full Setup Guide](01-end-to-end-setup.md) or [Hardware Divergences](02-hardware-divergences.md).)*

---

## 0. Prep on Your Computer
1. Install `adb` (`brew install android-platform-tools` or `sudo apt install adb`).
2. Generate a **Tailscale Auth Key** (`tag:photo-frame` recommended so key expiry is auto-disabled).
3. Have your **Immich Kiosk URL** ready (e.g., `http://100.64.0.10:3000`) and verify it returns `200`/`302` (not `404`).
4. Fetch the APKs and fill in `.env` (Wi-Fi + Kiosk URL):
   ```bash
   ./scripts/download_apks.sh
   cp examples/env.example .env && $EDITOR .env
   ```

---

## 1. Unlock ADB on the Frame
1. Plug in the frame's **DC wall brick** AND connect a **USB-A to USB-C / Micro-USB** data cable to your computer *(USB-C-to-C cables fail on many frames)*.
2. On the frame: **Settings → About → tap `Build number` (or `Frameo version`) 7–10x** *(PIN if asked: `0000` or `1234`)*.
3. Open **System → Developer options** → enable **USB debugging** *(if USB still won't enumerate on Frameo frames, also toggle **Frameo Settings → Manage photos → Transfer from computer** to switch the OTG port out of Host mode; on Android 11+, you can instead use **Wireless debugging → `adb pair`**)*.
4. Accept **"Always allow from this computer"** on the screen and verify:
   ```bash
   ./scripts/collect_frame_info.sh   # Confirm ro.build.version.sdk >= 26
   ```

---

## 2. Provision OS, Wi-Fi, Launcher & Apps
```bash
./scripts/provision_frame.sh --env-file .env
```
*(Stages system-owned Wi-Fi so disabling Frameo won't drop Wi-Fi, installs `Tailscale` + `Fully Kiosk` + `KISS` fallback launcher, disables Doze/sleep/bloatware/Frameo, and enables persistent TCP ADB on `:5555`.)*

---

## 3. Sign In to Tailscale & Enable Always-On VPN
1. Open Tailscale:
   ```bash
   adb shell monkey -p com.tailscale.ipn -c android.intent.category.LAUNCHER 1
   ```
2. Tap **Get Started** → **OK** on VPN prompt → dismiss any browser popup (`adb shell input keyevent 4`).
3. Tap **Settings (top-right) → Accounts → `⋮` → Use an auth key**, tap the text box, and paste your key:
   ```bash
   adb shell input text "tskey-auth-YOUR_KEY_HERE"
   ```
4. Tap **Login**, then enable **Always-on VPN**:
   ```bash
   adb shell am start -a android.settings.VPN_SETTINGS
   ```
   Tap ⚙️ next to **Tailscale** → turn **Always-on VPN = ON** *(leave **Block connections without VPN = OFF**!)*.

---

## 4. Point Fully Kiosk Browser at Immich Kiosk
1. Launch Fully Kiosk:
   ```bash
   adb shell am start -n de.ozerov.fully/.FullyActivity
   ```
2. Enter your **Start URL** (leave *Kiosk Mode* OFF to avoid paid PLUS watermarks) → tap **START USING FULLY**.
3. Swipe in from the **left edge → Settings** and toggle:
   - **Web Content Settings → Force Immersive Fullscreen** = `ON`
   - **Web Auto Reload → Auto Reload on Network Reconnect** = `ON`
   - **Web Auto Reload → Auto Reload on Internet Reconnect** = **`OFF`** *(avoids 10s ICMP ping-watchdog false reloads on 2.4 GHz Wi-Fi)*
   - **Web Auto Reload → Auto Reload after Page Error** = `30`
   - **Device Management → Keep Screen On** = `ON`, **Launch on Boot** = `ON`

---

## 5. Cold-Boot Smoke Test
Unplug DC power for 10 seconds (or run `adb reboot`). If asked once for a Home app, pick **KISS → Always**. Within ~35 seconds, Wi-Fi, Tailscale, and fullscreen Immich Kiosk should come up automatically.

> [!TIP]
> On `1 GB` RAM frames, schedule a **nightly reboot** (smart-plug power cycle or remote ADB cron) so multi-day Chromium WebView heap growth never triggers Android's `lmkd` to evict Tailscale.
