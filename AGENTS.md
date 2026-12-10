# AGENTS.md — AI Coding & Device Provisioning Guide

This repository is designed to be used both by humans and by AI coding/ops agents (Antigravity, Claude Code, Codex, Cursor, OpenCode, etc.) connected to an Android digital photo frame via `adb`.

If a user points you at this repository to inspect, provision, troubleshoot, or document their digital photo frame, **follow these operational rules strictly**. Cheap Android frames run stripped, quirky AOSP Board Support Packages (BSPs) where naive Android commands will bootloop the device or sever network connectivity.

---

## 1. Mandatory Pre-Flight Introspection (Read Before Mutating!)

Before installing APKs, disabling packages, or changing Android settings, **always** run the read-only probe script first:

```bash
./scripts/collect_frame_info.sh
```

Verify these five facts from its output before choosing an action plan:

1. **Real Android API Level (`ro.build.version.sdk`) — NEVER trust `ro.build.version.release`**:
   - White-label OEMs frequently spoof `ro.build.version.release=11` in `build.prop` on Android 6.0 (`sdk=23`) or 8.1 (`sdk=27`) firmware.
   - `sdk >= 29` (Android 10+): Full support for Tailscale + `cmd wifi connect-network`.
   - `sdk 26–28` (Android 8.0–9): Supports official Tailscale (`minSdk 26`), **no** `cmd wifi connect-network` CLI (user must join Wi-Fi in Android System Settings UI before disabling the stock frame app).
   - `sdk < 26` (Android 6.0 / 7.1): **Official Tailscale APK will NOT install.** Pivot to WireGuard (`com.wireguard.android`, `minSdk 21`), native [ImmichFrame](https://github.com/immichFrame/ImmichFrame), or an upstream travel/LAN VPN router. Note that Android 6.0 has **no `cmd` binary** (`pm` only).
2. **Userland CPU ABI (`ro.product.cpu.abilist`)**:
   - Most `1 GB` RAM Rockchip `RK3326` frames run a 64-bit `armv8l` kernel with a **32-bit Android Go userland (`armeabi-v7a`)**. Sideloading `arm64-v8a`-only APKs will fail with `INSTALL_FAILED_NO_MATCHING_ABIS`. Always select `armeabi-v7a` or universal APKs.
3. **Physical RAM & Swap (`free -m`, `/proc/swaps`)**:
   - `>= 900 MB` RAM + ZRAM: Sustains Tailscale + Fully Kiosk Browser + System WebView comfortably.
   - `<= 512 MB` RAM: Too small to run Tailscale's Go runtime + Chromium WebView concurrently without `lmkd` thrashing. Recommend offloading VPN to the router and/or using a lightweight native client.
4. **Active System WebView (`dumpsys webviewupdate`)**:
   - Chromium `>= 83` renders modern SvelteKit Immich Kiosk cleanly.
   - Do **not** blindly attempt to replace `com.android.webview` on unrooted `user` builds—OEM ROMs sign `/product/app/webview/webview.apk` with vendor keys (`INSTALL_FAILED_UPDATE_INCOMPATIBLE`). If stuck on ancient Chromium `< 75` without root, pivot to native **ImmichFrame**.
5. **Current `HOME` Activities**:
   - Check `adb shell pm query-activities -a android.intent.action.MAIN -c android.intent.category.HOME` (or `dumpsys package` on older SDKs) before touching the preinstalled frame app.

---

## 2. Hard Safety Invariants (Never Violate)

1. **NEVER disable the stock frame app (`net.frameo.frame`, `com.zeasn.*`, `com.uhale.*`, etc.) before installing a replacement `HOME` launcher**:
   - On most frames, the stock frame app is the **only** normal `HOME` activity besides `com.android.settings/.FallbackHome`. Disabling it first leaves Android with no launcher and hangs the frame on the boot animation across reboots.
   - Always install `fr.neamar.kiss` (`apks/kiss.apk`) or `ImmichFrame` **before** running `pm disable-user --user 0 <stock-frame-pkg>`.
2. **NEVER disable Frameo before staging system-owned Wi-Fi**:
   - On Android 10/11+, Wi-Fi networks joined inside the Frameo onboarding UI belong to `net.frameo.frame` and are **wiped immediately** when Frameo is disabled—instantly cutting off Wireless ADB and internet!
   - Always stage primary (and recipient/off-site) Wi-Fi via `cmd wifi connect-network <ssid> wpa2 <pass>` / `cmd wifi add-network` (SDK `>= 29`) or Android System Settings (`am start -a android.settings.WIFI_SETTINGS`) **first**.
3. **NEVER disable or uninstall critical AOSP packages**:
   - Keep `com.android.settings`, `com.android.vpndialogs` (required for Tailscale/WireGuard `VpnService` authorization!), `com.android.webview` (or the active WebView package), `com.android.systemui`, `com.android.shell`, and `com.android.providers.*` intact.
4. **NEVER enable `"Block connections without VPN"` on stripped AOSP ROMs**:
   - Enable **Always-on VPN** = `ON` for Tailscale in `android.settings.VPN_SETTINGS`, but keep **Block connections without VPN** = `OFF`. Turning lockdown ON can prevent `tailscaled` from reaching control/STUN/DERP endpoints over local Wi-Fi after a cold power cycle.
5. **NEVER enable Fully Kiosk `Device Owner` or `Kiosk Mode (PLUS)` unless requested**:
   - Enabling PLUS features without a license stamps a permanent watermark across photos, blocks `pm clear`, and on some OEM ROMs (e.g., Zeasn `ZN-DP1501`) hardcoded `services.vdex` code wipes `device_policies.xml` on reboot—triggering an interactive `ADD_DEVICE_ADMIN` popup that blocks unattended startup.
   - Instead, use OS-level `lockscreen.disabled=1` + Fully Kiosk's free `Launch on Boot`, `Keep Screen On`, `Force Immersive Fullscreen`, **`Auto Reload on Network Reconnect = ON`**, **`Auto Reload after Page Error = 30`**, and **`Auto Reload on Internet Reconnect = OFF`** *(FKB's Internet Reconnect runs `ping -c1 -W3` every 10s, causing false-positive reloads on budget 2.4 GHz Wi-Fi)*.
6. **Handle `FLAG_PERSISTENT` OEM Updater Crash-Loops Properly**:
   - Vendor FOTA updaters (`com.bnd.update`, `android.rockchip.update.service`, `com.adups.fota*`, etc.) marked `persistent` reject `pm disable-user` and often crash-loop every ~3s on `CONNECTIVITY_CHANGE` when firewalled. Use `pm uninstall -k --user 0 <pkg>` as fallback (reversible via `cmd package install-existing <pkg>`).
7. **Always Harden Tailscale Background `appops` & Recommend Nightly Reboot on `1 GB` RAM Frames**:
   - Grant `RUN_IN_BACKGROUND allow` and `RUN_ANY_IN_BACKGROUND allow` via `appops set com.tailscale.ipn ...` alongside `dumpsys deviceidle whitelist +com.tailscale.ipn`.
   - On `1 GB` RAM frames running Chromium WebView, renderer heap grows over ~5 days (`~50 MB` → `~467 MB`) and triggers `lmkd` to kill `com.tailscale.ipn` without respawning `always_on_vpn_app`. Recommend a nightly smart-plug power cycle or scheduled ADB `reboot`.

---

## 3. ADB Token & Command Hygiene for Agents

- **Bound all log and dumpsys queries** so you do not blow up your context window or hang `adbd`:
  - Bad: `adb logcat` / `adb shell dumpsys`
  - Good: `adb logcat -d -t 80 *:E` / `adb shell dumpsys activity activities | grep -E "mResumedActivity|topResumedActivity"`
- **Stream screenshots directly** without cluttering `/sdcard/`:
  ```bash
  adb exec-out screencap -p > screen_now.png
  ```
- **Interactive UI Onboarding Without Browser**:
  - Frame ROMs have no Chrome/Custom Tabs. To sign into Tailscale, open Tailscale → accept `VpnService` → dismiss any empty browser chooser (`input keyevent 4`) → **Settings → Accounts → `⋮` → Use an auth key** → inject the user's auth key (read from env/secret store, never echoed into git/docs!).
- **Check URL HTTP Status Before Saving in Fully Kiosk**:
  - Verify the user's Immich Kiosk URL or redirect slug returns `HTTP 200` / `302` (not `404`). Saving a `404` URL alongside `Auto Reload after Page Error = 15s` causes an infinite 15-second full-page reload loop!
- **USB Enumeration & Background Tailscale Recovery**:
  - If USB ADB fails to enumerate on a Frameo frame with a known-good USB-A-to-C cable, have the user toggle **Frameo Settings → Manage photos → Transfer from computer** (switches OTG out of Host mode), or use Android 11+ **Wireless debugging (`adb pair`)**.
  - To reconnect Tailscale in the background without stealing foreground focus from Fully Kiosk, use `adb shell am broadcast -a com.tailscale.ipn.CONNECT_VPN -n com.tailscale.ipn/.IPNReceiver` (do not call `am start-foreground-service`, which fails with `Permission Denial` on unrooted `user` builds).

---

## 4. Repository Map & Helping Users Contribute Back

- End-to-end setup workflow: [`docs/guides/01-end-to-end-setup.md`](docs/guides/01-end-to-end-setup.md)
- Model-by-model hardware/firmware differences: [`docs/guides/02-hardware-divergences.md`](docs/guides/02-hardware-divergences.md)
- Tailscale ACLs & remote ADB routing: [`docs/guides/03-tailscale-remote-adb-and-acl.md`](docs/guides/03-tailscale-remote-adb-and-acl.md)
- Tested frames table: [`docs/guides/04-hardware-compatibility-matrix.md`](docs/guides/04-hardware-compatibility-matrix.md)
- Provisioning & diagnostic scripts: [`scripts/download_apks.sh`](scripts/download_apks.sh), [`scripts/provision_frame.sh`](scripts/provision_frame.sh), [`scripts/collect_frame_info.sh`](scripts/collect_frame_info.sh)

**When you finish helping a user set up or debug a new frame model**, offer to generate a sanitized hardware report for this repo following [`.github/CONTRIBUTING.md`](.github/CONTRIBUTING.md)—using `./scripts/collect_frame_info.sh` and scrubbing all serials, MACs, SSIDs, IPs, domains, and keys!
