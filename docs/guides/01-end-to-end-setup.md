# End-to-End Setup Guide: Android Frame + Immich Kiosk + Tailscale

> [!TIP]
> **Just want the bare commands and taps?** Jump to the **[5-Minute TL;DR Quickstart](00-quickstart-tldr.md)**. Come back here if you want the full engineering context or hit a quirk.

This guide walks through converting an **Android 8.0+ (API 26+)** digital picture frame or repurposed tablet (reference baseline: **Walmart onn. 10.1" / 11" Frameo frame**, OEM model `KJM 107K`, Rockchip RK3326, Android 11 Go) into an unattended **Immich Kiosk** display over **Tailscale**.

Every command and design choice below comes from real multi-frame deployments—including fixes for several subtle traps that will otherwise brick boot, wipe Wi-Fi credentials, or trigger background crash loops.

---

## Prerequisites

1. **Workstation with `adb` installed**:
   - macOS: `brew install android-platform-tools`
   - Linux (Debian/Ubuntu): `sudo apt install adb`
2. **USB Data Cable**:
   - **Important**: Use a **USB-A to USB-C** (or USB-A to Micro-USB) data cable, or plug into a USB-A hub. Many cheap USB-C frames omit the `5.1 kΩ` CC pull-down resistors required for USB-C-to-USB-C ports to recognize the frame!
   - Keep the frame's **DC barrel power brick plugged into the wall** during setup—the USB port on most frames is data-only and does not power the backlight or SoC.
3. **Running [Immich](https://immich.app/) + [Immich Kiosk](https://github.com/damongolding/immich-kiosk) instance**:
   - Create a **dedicated, read-only Immich API key** scoped strictly to the albums/people this frame needs (`asset.read`, `asset.view`, `asset.download`, `album.read`, `person.read`).
   - See [`examples/immich-kiosk/config.yaml`](../../examples/immich-kiosk/config.yaml) for 1 GB RAM tuning recommendations.
4. **Tailscale Account + Pre-Authorized Auth Key**:
   - In the Tailscale Admin Console (**Settings → Keys → Generate auth key**), create an Auth Key:
     - **Recommended**: Apply an ACL tag such as `tag:photo-frame` (tagged devices automatically **disable key expiry** and allow strict firewall isolation—see [`examples/tailscale/acl-policy.hujson`](../../examples/tailscale/acl-policy.hujson)).
     - If not using tags, manually select **Disable key expiry** on the device in the Tailscale console after joining, or the frame will go offline in 180 days!

---

## Step 1: Download the APK Bundle

Clone this repo on your workstation and fetch the required APKs into `./apks/`:

```bash
./scripts/download_apks.sh
# Optional flags:
#   --with-wireguard     Also fetch WireGuard APK (for Android 5.0-7.1 or WireGuard mode)
#   --with-immichframe   Also fetch native ImmichFrame Android APK (ideal for WebView < Chromium 75)
```

What gets installed on the frame (and why):

| App | Package | Role |
|---|---|---|
| **Tailscale** | `com.tailscale.ipn` | Mesh VPN tunnel (`armeabi-v7a` / universal APK; requires Android 8.0 / API 26+). |
| **Fully Kiosk Browser** *(default)* | `de.ozerov.fully` | Fullscreen WebView wrapper with free-tier boot start, screen keep-awake, and automatic page reload on network/error recovery. |
| **ImmichFrame** *(optional `--client immichframe`)* | `com.immichframe.immichframe` | Native open-source Android Immich client ([ImmichFrame_Android](https://github.com/immichFrame/ImmichFrame_Android)) for frames with ancient/broken WebViews. |
| **KISS Launcher** | `fr.neamar.kiss` | Tiny (~250 KB) open-source `HOME` activity installed **before** disabling the stock frame app so Android never stalls on `FallbackHome` during boot! |

*(Note: Many RK3326 frames ship a **32-bit `armeabi-v7a` Android Go userland** even though the Cortex-A35 CPU is ARMv8. Always use universal or `armeabi-v7a` APKs—`arm64-v8a`-only APKs will fail with `INSTALL_FAILED_NO_MATCHING_ABIS`.)*

---

## Step 2: Unlock Developer Options & USB Debugging

Most Frameo-based Android 11 frames run standard AOSP underneath the Frameo launcher.

### Method A: Hidden Version Tap (Works on `onn. / KJM 107K` and most Frameo builds)
1. Power on the frame. You can skip signing into Frameo or tap **Settings** (gear icon).
2. Go to **About** (or **About frame**).
3. Rapidly tap **Build number** or **Frameo version** **7–10 times** (or toggle the **Beta program / ADB** switch if exposed on older Frameo UIs).
4. If prompted for a developer PIN, try `1234`, `0000`, or the last 4 hex characters of the Wi-Fi MAC address.
5. Open Android **Settings → System → Developer options** (if Frameo hides the system Settings app, attach a USB mouse/keyboard via OTG and press `Win + N` or `Win + I`, or swipe down from the top bezel).
6. Enable **USB debugging**.
7. Check **Default USB configuration** (or **USB Mode**) inside Developer Options: if the port is set to `Host` or `Charging only`, switch it to **File Transfer (MTP)** or **Peripheral / Device** so `adbd` enumerates over USB.
8. **Frameo USB Host-Mode Lock (Important!)**: On some Frameo batches, USB ADB will not enumerate out of the box even with USB Debugging enabled because Frameo holds the Rockchip OTG controller in **USB Host mode** (for thumb drives). Open **Frameo Settings → Manage photos → Transfer from computer** to switch the port to USB Device mode.
9. **Non-Frameo White-Label Frames (Uhale, Zeasn, VPhoto, etc.)**: Unlock steps are usually **Settings → About / Device Info → tap Build/Software Version 7–10x**. If System Settings is hidden by the OEM kiosk, plug in a USB mouse/keyboard via OTG and press `Win + I` or `Win + N`.

### Method B: Verify ADB Connection & Inspect Hardware
Plug the USB cable into your workstation and run:

```bash
adb devices -l
```

### Method C: Cable-Free Android 11+ Wireless Debugging (`adb pair`)
If your frame runs Android 11+ (SDK `>= 30`) and you don't have a working USB-A-to-C cable handy:
1. Join Wi-Fi in **Android System Settings** (not inside the Frameo app!).
2. Open **Developer options → Wireless debugging → Pair device with pairing code**.
3. Run `adb pair <frame-ip>:<pair-port> <6-digit-code>`, then `adb connect <frame-ip>:<connect-port>`.
4. Run `./scripts/provision_frame.sh` to enable persistent TCP ADB on `:5555`.

Tap **"Always allow from this computer" → OK** on the frame's touchscreen when the RSA prompt appears. Once `adb devices` reports `device`, run the read-only probe script to confirm your exact SoC, real SDK level, RAM, and WebView version:

```bash
./scripts/collect_frame_info.sh
```

> [!IMPORTANT]
> Check `SDK / API Level` in the output! Tailscale requires **API 26+ (Android 8.0+)**. Some ultra-budget frames spoof `"Android 10"` or `"Android 11"` in their About screen while actually running `ro.build.version.sdk=23` (Android 6.0). See [Hardware Divergences](02-hardware-divergences.md) if your SDK is `< 26`.

---

## Step 3: Run Automated Provisioning (`provision_frame.sh`)

### Three Critical Traps Our Script Prevents

*(Note: Repurposed stock Android tablets already have a system `HOME` launcher and system-owned Wi-Fi; Traps #1 and #2 mainly affect dedicated Frameo / Zeasn / Uhale kiosk ROMs.)*

1. **Trap #1 — Frameo App-Owned Wi-Fi Disappears When Frameo Is Disabled**:
   On Android 10/11+, any Wi-Fi network you joined inside the Frameo setup wizard is owned by `net.frameo.frame`. The moment you run `pm disable-user --user 0 net.frameo.frame`, Android **deletes Frameo's saved Wi-Fi networks** and drops offline!
   - **Solution**: Pre-stage both your local setup Wi-Fi **and** the destination Wi-Fi (e.g., your parents' house SSID/passphrase) as **system-owned networks** via `cmd wifi connect-network` / `cmd wifi add-network` (SDK `>= 29`). On Android 8.0–9 (`SDK 26–28`), join Wi-Fi inside **Android System Settings** (not the stock frame app) before disabling the stock app.
2. **Trap #2 — Boot Animation Hang (`FallbackHome` Deadlock)**:
   Out of the box, `net.frameo.frame` is the **only** regular `android.intent.category.HOME` launcher on the ROM (the only other match is `com.android.settings/.FallbackHome`). Disabling Frameo *before* installing a replacement launcher traps the frame on the boot animation across reboots.
   - **Solution**: `provision_frame.sh` installs **KISS Launcher** (`fr.neamar.kiss`) *before* disabling `net.frameo.frame`.
3. **Trap #3 — Persistent OEM FOTA Crash-Loops (`com.bnd.update`)**:
   White-label ROMs include vendor FOTA updaters (`com.bnd.update`, `android.rockchip.update.service`) flagged `FLAG_PERSISTENT`. Standard `pm disable-user` is ignored or rejected on persistent packages, and once offline or firewalled, `com.bnd.update` can throw an unhandled `RuntimeException` on every `CONNECTIVITY_CHANGE` and respawn every 3 seconds (burning CPU and RAM).
   - **Solution**: `provision_frame.sh` safely neutralizes bloatware using `pm disable-user` with a `pm uninstall -k --user 0` fallback, while **strictly preserving** `com.android.settings`, `com.android.vpndialogs`, `com.android.webview`, and `com.android.systemui`.

### Execute Provisioning

Copy `examples/env.example` to `.env` (gitignored) and fill in your Wi-Fi networks and target Immich Kiosk URL, or pass flags directly:

```bash
cp examples/env.example .env
$EDITOR .env

./scripts/provision_frame.sh --env-file .env
```

Or inline without an `.env` file:

```bash
./scripts/provision_frame.sh \
  --url "http://100.64.0.10:3000" \
  --wifi-ssid "MyHomeWiFi" \
  --wifi-pass "MyHomePassphrase" \
  --secondary-wifi-ssid "ParentsWiFi" \
  --secondary-wifi-pass "ParentsPassphrase"
```

What `provision_frame.sh` configures:
- Enables persistent TCP ADB (`persist.adb.tcp.port=5555`) and disables Android 11's 7-day ADB authorization timeout (`adb_allowed_connection_time=0`).
- Hardens OS display, Doze, and Wi-Fi sleep settings (`stay_on_while_plugged_in=7`, `screen_off_timeout=2147483647`, `lockscreen.disabled=1`, `screensaver_enabled=0`, `wifi_sleep_policy=2`, `wifi_power_save=0`, `wifi_suspend_optimizations_enabled=0`, `low_power=0`, `app_standby_enabled=0`, and `0.0` UI animation scales).
- Installs Tailscale, Fully Kiosk Browser (or native ImmichFrame with `--client immichframe`), and KISS Launcher with runtime permissions pre-granted (`-g`), whitelists them from Android Doze (`dumpsys deviceidle whitelist`), sets `RUN_IN_BACKGROUND` / `RUN_ANY_IN_BACKGROUND` `appops` on Tailscale so Android won't throttle the tunnel, and grants `SYSTEM_ALERT_WINDOW` + `WRITE_SETTINGS` to Fully Kiosk.
- Reversibly disables/removes factory test tools, FOTA updaters, and `net.frameo.frame`.
- Connects/stages system-owned WPA2 Wi-Fi networks.

---

## Step 4: Authenticate Tailscale & Enable Always-On VPN

Stripped Android 11 frame ROMs **do not include Chrome or Google Play Services Custom Tabs**. If you tap standard interactive web sign-in in Tailscale, Android shows an empty browser chooser or nothing happens. Use a **Tailscale Auth Key** instead:

1. Launch Tailscale on the frame (or via ADB):
   ```bash
   adb shell monkey -p com.tailscale.ipn -c android.intent.category.LAUNCHER 1
   ```
2. Tap **Get Started** and tap **OK** on the Android *"Connection request" (`VpnService`)* dialog.
3. If an app chooser or browser prompt appears, press Back (`adb shell input keyevent 4`).
4. In Tailscale, tap the top-right **Settings (gear/avatar)** → **Accounts** → top-right **3-dot menu (`⋮`)** → **Use an auth key**.
5. Paste or inject your `tskey-auth-...` key over ADB so you don't have to type it on a 10" screen:
   ```bash
   # Focus the auth key text field on screen first, then run:
   adb shell input text "tskey-auth-YOUR_REDACTED_KEY_HERE"
   ```
6. Tap **Login / Connect** and verify the frame gets a `100.x.y.z` Tailscale IP (`adb shell ip -4 addr show | grep 100.`).
7. Open Android's native VPN settings:
   ```bash
   adb shell am start -a android.settings.VPN_SETTINGS
   ```
8. Tap the gear icon next to **Tailscale** and enable **Always-on VPN** = **ON**.

> [!CAUTION]
> Leave **Block connections without VPN** **OFF**!  
> On stripped Android 11 AOSP builds, turning **Block connections without VPN** ON can prevent Tailscale itself from reaching Tailscale's control plane / STUN / DERP servers over local Wi-Fi during a cold boot, permanently deadlocking the tunnel until toggled off locally.

---

## Step 5: Configure Immich Kiosk URL & Fully Kiosk Browser (Free Tier)

### Recommended Pattern: Per-Frame Short URL (`redirects:` or External 302)
Hardcoding a 600-character Immich Kiosk URL (`?album=...&person=...&layout=splitview...`) directly inside Fully Kiosk means you need remote ADB or Web Admin every time you add an album.

Instead, use **Immich Kiosk's built-in `redirects:`** feature in `config.yaml` (paired with `kiosk.watch_config: true`) so zero extra containers are needed—for example:
- Frame Start URL: `http://100.64.0.10:3000/parents-frame-1`
- Maps server-side to: `/?album=<uuid>&layout=splitview&transition=none&background_blur=true&duration=30`

*(Alternatively, if you route across multiple kiosk instances, you can host an external HTTP `302` redirect via Caddy, Nginx, or [Shlink](https://shlink.io/) over Tailscale.)*

> [!WARNING]
> **Avoid the 404 Auto-Reload Loop!**  
> Double-check that your redirect slug returns `HTTP 302` / `200` before saving it in Fully Kiosk. If Fully Kiosk's Start URL hits an `HTTP 404` while `Auto Reload after Page Error` is enabled (e.g., `15s`), Fully Kiosk will reload the page in an infinite loop every 15 seconds!

### Configure Fully Kiosk Without Triggering the Paid PLUS Watermark
Fully Kiosk Browser shows an on-screen *"PLUS Features Activated"* watermark **only** if you turn on PLUS-tier settings (such as `Kiosk Mode`, `Device Owner`, or `Launcher Replacement`). You don't need any of them on a dedicated frame!

1. Launch Fully Kiosk Browser:
   ```bash
   adb shell am start -n de.ozerov.fully/.FullyActivity
   ```
2. Set **Start URL** to your Immich Kiosk URL (e.g., `http://100.64.0.10:3000` or your Tailscale shortlink), leave **Kiosk Mode** OFF, and tap **START USING FULLY**.
3. Swipe inward from the **left bezel** to open the slide-out drawer → tap **Settings**:
   - **Web Content Settings**:
     - **Force Immersive Fullscreen** = **ON** *(hides Android status and navigation bars)*
   - **Web Auto Reload**:
     - **Auto Reload on Network Reconnect** = **ON**
     - **Auto Reload on Internet Reconnect** = **`OFF`** *(Important! In soak testing, FKB's Internet Reconnect runs `ping -c1 -W3` every 10 seconds—a single dropped ping on budget 2.4 GHz Wi-Fi causes false-positive full-page reloads!)*
     - **Auto Reload after Page Error** = `30` *(recovers automatically if cold boot finishes before Wi-Fi/Tailscale settles!)*

*(Reverse Proxy Tip: If you front Immich Kiosk with Nginx or Nginx Proxy Manager, add `proxy_buffering off;` so image streams pass straight to the frame without disk spooling warnings.)*
   - **Device Management**:
     - **Keep Screen On** = **ON**
     - **Launch on Boot** = **ON**
   - *(Keep **Kiosk Mode (PLUS)** and **Device Owner** OFF.)*

*(Tip: Once `Force Immersive Fullscreen` is ON, if you don't have a physical Back button on the bezel to exit Fully Kiosk settings, send `adb shell input keyevent 4`.)*

---

## Step 6: Sleep, Nightly Reboot & Battery Safety

Leaving a budget IPS panel at 100% backlight 24/7 wastes power, glows in dark rooms, and shortens LED backlight life. In addition, **12-day soak testing on `1 GB` RAM Android 11 Go frames (`onn. 107K`)** showed that Chromium WebView gradually leaks renderer heap (`~50 MB` at boot → `~467 MB` around Day 5), eventually causing Android's `lmkd` to kill `com.tailscale.ipn` without respawning `always_on_vpn_app`.

Pick one of three approaches:

1. **Smart Plug Power Schedule (Recommended for `1 GB` RAM Frames — True 0W Off + Daily Heap Reset)**:
   Plug the frame's DC adapter into a Zigbee/Matter/Wi-Fi smart plug scheduled to cut power at bedtime and restore power in the morning. Because digital frames are corded-only (no battery), restoring AC power triggers a clean cold boot straight into Tailscale + Immich Kiosk in ~35 seconds—resetting WebView memory daily!
2. **Immich Kiosk Native Sleep Mode + Scheduled Nightly Reboot**:
   Pass `?sleep_start=22&sleep_end=7` in your URL (or set `sleep_start`, `sleep_end`, and `sleep_dim_screen: true` in `config.yaml`—Immich Kiosk natively supports dimming Fully Kiosk Browser and ImmichFrame screens during sleep hours), paired with a staggered **nightly `04:00 AM` `adb reboot`** (via cron or Home Assistant over Tailscale ADB) to keep WebView heap fresh.
3. **ADB Screen Sleep / Brightness Automation (via Tailscale Remote ADB or Home Assistant)**:
   Lower brightness (`adb shell settings put system screen_brightness 20`) or toggle display sleep (`input keyevent 223` / `224`) on a cron/Home Assistant schedule. *(Test `KEYCODE_SLEEP` on your specific frame first: some RK3326 vendor kernels drop Wi-Fi during deep suspend despite `wifi_sleep_policy=2`, in which case brightness `0` + Immich Kiosk black screen or a smart plug is more reliable!)*

> [!CAUTION]
> **Repurposed Tablets with LiPo Batteries**:  
> Corded-only photo frames have no internal battery and are safe on `stay_on_while_plugged_in=7` 24/7. If you are repurposing a **battery-powered Android tablet**, do **not** leave it pinned at 100% charge permanently (risk of battery swelling)—enable an OEM battery charge-limit feature (60–80%) or use a smart plug to cycle charging between 20% and 80%.

---

## Step 7: Cold-Reboot Verification Checklist

Before mailing or gifting the frame, run an end-to-end power-pull / cold-reboot test—ideally tethered to your phone's Wi-Fi hotspot (so the frame is **off** your home LAN, proving remote Tailscale traversal):

```bash
adb reboot
```

Verify after ~35–45 seconds:
- [ ] Frame boots past the logo without stalling on `FallbackHome` or prompting for a launcher (if prompted once between `KISS` and another app, choose **KISS → Always**; Fully Kiosk's `Launch on Boot` takes the foreground automatically).
- [ ] Frame connects to Wi-Fi and brings up `Tailscale` automatically (`tailscale status` shows the frame `active`).
- [ ] Fully Kiosk launches fullscreen (`1280x800`), recovers automatically if it beat Tailscale by a few seconds during boot, and starts cycling Immich Kiosk photos smoothly.
- [ ] Zero FOTA updater crash popups or Device Admin prompts appear.
- [ ] *(Optional)* `adb connect <frame-tailscale-ip>:5555` connects cleanly without re-prompting for RSA authorization.
