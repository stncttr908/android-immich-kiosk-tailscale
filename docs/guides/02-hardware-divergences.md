# Where Models Diverge: SoCs, USB Ports, Power Rails, Android ROMs & WebView

Retailers and white-label brands (onn., Frameo OEMs, Akimart, Dragon Touch, Uhale, Aura-clones, Biu Frame, etc.) frequently ship **different internal mainboards under the exact same retail box and model number**. Two "10.1-inch Wi-Fi Digital Photo Frames" bought six months apart can have completely different SoCs, Android API levels, USB wiring, and DC barrel voltages.

This guide maps out every major hardware and firmware axis where another frame may diverge from our **Walmart onn. / `KJM 107K` (Rockchip RK3326, Android 11)** baseline—and how to adapt.

---

## 1. SoC Families, CPU ABIs & Kernel Quirks

Always verify your actual silicon and userland ABI over ADB before downloading APKs:

```bash
adb shell getprop ro.board.platform
adb shell getprop ro.product.cpu.abilist
adb shell uname -r
```

| SoC Family | Typical Retail Tier | Common Android SDK | Userland ABI | Key Behavioral Differences |
|---|---|---|---|---|
| **Rockchip RK3326 / RK3326S / PX30**<br/>*(Quad Cortex-A35 + Mali-G31)* | Mid-range 10.1"–15.6" frames (`onn. 107K`, `ZN-DP1501`, newer Frameo) | Android **8.1** (API 27) or **Android 11 Go** (API 30) | **`armeabi-v7a` (32-bit!)** despite 64-bit ARMv8 CPU | **The 32-bit Userland Trap**: To fit inside `1 GB` RAM, OEMs compile Android Go in 32-bit mode (`armv8l` kernel + `armeabi-v7a` userland). `arm64-v8a` APKs will fail to install! Vendor 4.4 / 4.19 kernels rarely compile `CONFIG_WIREGUARD`, so Tailscale/WireGuard run cleanly in userspace via `/dev/tun`. |
| **Rockchip RK3126 / RK3126C / RK3128**<br/>*(Quad Cortex-A7 + Mali-400 MP2)* | Budget 7"–10.1" Frameo & white-label frames | Android **6.0** (API 23), **7.1** (API 25), or **8.1** (API 27) | `armeabi-v7a` (32-bit) | Much weaker GPU and single-channel memory. CSS `background_blur=true` and `cross-fade` transitions in WebView can stutter or spike CPU—use `transition=none` and server-side `optimize_images: true`. If running Android `< 8.0`, official Tailscale APK **will not install** (`minSdk 26`). |
| **Rockchip RK3566 / RK3568**<br/>*(Quad Cortex-A55 + Mali-G52)* | Premium 15.6"–21.5" 1080p wall frames / signage | Android **11 / 12 / 13** (API 30–33) | `arm64-v8a` (64-bit) | Typically ships with `2 GB–4 GB` RAM. Handles full 1080p assets, CSS cross-fades, blurred splitview backgrounds, and short video clips without breaking a sweat. |
| **Allwinner A33 (`astar_xr819`)**<br/>*(Quad Cortex-A7 + Mali-400 MP2)* | Ultra-budget 8"–10.1" older/clearance Frameo frames | **Android 6.0.1** (API 23) *(often spoofed in UI!)* | `armeabi-v7a` (32-bit) | **Major Divergence**: Stuck on API 23 (`Linux 3.4`). **Tailscale (`minSdk 26`) cannot be installed.** WireGuard (`minSdk 21`) installs, *but* Allwinner's proprietary `BackgroundManagerService` often kills boot receivers and VPN services. Also lacks the `cmd` shell utility (`cmd wifi` / `cmd package` do not exist—must use legacy `pm` and UI Wi-Fi). |
| **Allwinner A100 / A133 (`ceres`)**<br/>*(Quad Cortex-A53 + PowerVR GE8300)* | Newer budget 10.1" Android 10/11/12 frames | Android **10 / 11 / 12 Go** (API 29–31) | `armeabi-v7a` or `arm64-v8a` | Supports Tailscale, but PowerVR GPU drivers in older WebViews occasionally show canvas/WebGL artifacts with CSS filters. Often paired with Allwinner `XR829` 2.4 GHz-only Wi-Fi. |
| **Qualcomm / MediaTek Smart Displays**<br/>*(e.g., Lenovo ThinkSmart View SD624, Echo Show / Portal repurposes)* | Repurposed enterprise/desk smart displays | Android **8.1** stock or **LineageOS 17.1+ / PMOS** | `arm64-v8a` or `armeabi-v7a` | Require custom EDL/fastboot flashing (`qdl` / `mtkclient`) before ADB is available, and often have ambient light sensors + DSP audio quirks, but make rock-solid `2 GB` RAM kiosks once unlocked. |

---

## 2. Fake Android Versions, Stripped AOSP Services & Root Quirks

### A. Spoofed Android Version Numbers
Many no-name Amazon/AliExpress frames advertise `"Android 11"` in **Settings → About** by editing `ro.build.version.release=11` in `build.prop`, while actually running Android 6.0 or 8.1 underneath.
- **Always trust `ro.build.version.sdk`, never `ro.build.version.release`**:
  - `23` = Android 6.0 Marshmallow *(No Tailscale; no `cmd` binary; expired root CAs)*
  - `25` = Android 7.1 Nougat *(No Tailscale)*
  - `26` / `27` = Android 8.0 / 8.1 Oreo *(Minimum for official Tailscale APK)*
  - `29` / `30` = Android 10 / 11 *(Full `cmd wifi` CLI support + modern TLS trust store)*

### B. Pseudo-Root (`su` Present, Capabilities Stripped) vs. True Root vs. Locked `user` Builds
- **Locked `user` build (`onn. / KJM 107K`)**: `/system/xbin/su` may exist on disk as a leftover binary (`root:shell`), `SELinux` may even say `Permissive`, yet `NoNewPrivs` or `setgid` restrictions prevent `shell` from escalating (`su: setgid failed: Operation not permitted`), and `/system` + `/product` are mounted read-only via `dm-0` logical partitions. Our scripts are designed to work **100% unrooted** on these builds.
- **Rooted `userdebug` / `eng` OEM builds (many generic RK3326 Android 8.1 Frameo boards)**: `adb root` or `su` grants full `uid=0`. Watch out for two OEM firmware bugs we encountered in the wild:
  1. **`daemonsu` Init Respawn Thrashing**: Poorly mastered SuperSU ROMs omit `oneshot` on `service daemonsu` in `/init.rc`, causing `init` to respawn and `kill -9` `daemonsu` every 5 seconds (`setprop ctl.stop daemonsu` silences it).
  2. **Hardcoded OEM Device Admin Wiping (`services.vdex`)**: Some Zeasn / Frameo builds hardcode their own admin receiver inside `DevicePolicyManagerService` and wipe `/data/system/device_policies.xml` on every reboot if the OEM app was removed—causing Fully Kiosk to lose Device Admin and block boot with an interactive prompt. **Fix**: Don't rely on `Device Admin` / `Device Owner` at all! Use OS-level `lockscreen.disabled=1` + Fully Kiosk's non-admin `Launch on Boot`.
- **Capability-Masked `su` (some Allwinner A33 builds)**: `su 0` spawns a UID `0` shell, *but* `adbd` runs with a stripped Linux capability bounding set (`CapBnd` missing `CAP_SYS_ADMIN` and `CAP_DAC_OVERRIDE`), so even `root` cannot `mount -o remount,rw /system`!

### C. Missing Browser / Missing `VpnDialogs` on Ultra-Stripped ROMs
- **No Web Browser Installed**: Almost all photo frame ROMs omit Chrome/Browser. Interactive OAuth logins (Tailscale web login, SSO portals) will fail or show an empty resolver dialog. Always use **Tailscale Auth Keys** (`Use an auth key` in Tailscale's Account menu).
- **Missing `com.android.vpndialogs`**: Never disable `com.android.vpndialogs` when debloating! If a hyper-stripped ROM lacks the VPN confirmation UI dialog altogether, grant VPN permission directly via ADB:
  ```bash
  adb shell appops set com.tailscale.ipn ACTIVATE_VPN allow
  ```

---

## 3. System WebView & TLS Certificate Divergences

Immich Kiosk is a modern SvelteKit web app rendered inside Android's `com.android.webview`.

1. **OEM-Signed WebView Pinning**:
   Android verifies that any WebView update matches a package name and cryptographic signature listed in `/system/framework/framework-res.apk` (`res/xml/config_webview_packages.xml`).
   - Many frame OEMs build AOSP WebView signed with their **own vendor key** (not Google's Play Store WebView key). On unrooted `user` builds, `adb install` of Google's `com.google.android.webview` or newer `com.android.webview` will fail with `INSTALL_FAILED_UPDATE_INCOMPATIBLE` or be ignored by `webviewupdate`.
   - **Compatibility floor**: Chromium **83+** (standard on Android 10/11 AOSP, including the `onn. 107K` at `83.0.4103.120`) renders Immich Kiosk cleanly. Android 8.1 frames typically ship Chromium `61–106` (if on Chromium `< 75`, modern JS `optional chaining` / CSS grid features may break—either install a matching AOSP-signed Chromium WebView if rooted, or switch to the native Android **[ImmichFrame](https://github.com/immichFrame/ImmichFrame_Android)** app instead of a browser!).
2. **Legacy TLS Root CA Expirations (Android `< 7.1.1` / `8.1`)**:
   Older Android builds lack `ISRG Root X1` (Let's Encrypt) or rely on expiring cross-signs (`GlobalSign` / `DST Root CA X3`).
   - Connecting directly over Tailscale via plain internal HTTP (`http://100.x.y.z:3000`—already encrypted end-to-end by WireGuard/Tailscale!) completely sidesteps legacy Android TLS CA issues.
   - If you *do* use HTTPS, you may need to install `ISRG Root X1` / `GTS Root R4` under **Settings → Security → Install from SD card** (User CAs are trusted by Fully Kiosk if `Ignore SSL Errors` is enabled or on older targetSDKs, though plain HTTP over Tailscale is cleaner).

---

## 4. USB Port Topologies, Cables & ADB Connection Traps

Physical USB behavior is the #1 stumbling block before you ever get an `adb shell`:

### A. The USB-C "Dumb Sink" Problem (Missing `5.1 kΩ` CC Resistors)
Many newer USB-C frames cut 2 cents from the BOM by omitting the two `5.1 kΩ` `Rd` pull-down resistors on the USB-C `CC1`/`CC2` pins.
- **Symptom**: Plugging a **USB-C to USB-C** cable into a MacBook or modern PC does **nothing** (`adb devices` is empty, `lsusb` / `system_profiler SPUSBDataType` shows nothing).
- **Fix**: Use a **USB-A to USB-C data cable** (via a USB-A port or cheap USB-C-to-USB-A adapter hub). Legacy USB-A ports always supply 5V VBUS unconditionally without waiting for USB-C CC negotiation!

### B. Multiple Ports: Which Port Carries ADB Data?
Frames generally fall into four physical port layouts:

1. **DC Barrel Power + Micro-USB or USB-C OTG Port** *(Most common on 10"–15.6" frames, including `onn. 107K`)*:
   - Keep the **DC barrel plug connected to wall power** AND plug the USB cable into your computer. The USB port only connects `D+`/`D-`/`GND` to the SoC's OTG PHY and will **not** power the frame by itself.
2. **USB-C Power Port + Separate Micro-USB / USB-A Port**:
   - The port labeled `DC 5V` or `POWER` often has **no `D+`/`D-` data traces wired at all**! The adjacent `USB` / `SERVICE` port carries data.
3. **Full-Size USB-A Port Only**:
   - Usually wired to a host-only EHCI port for flash drives, *though* on some stripped boards it connects to the OTG controller and requires switching **Developer Options → USB Mode → Device / Peripheral** (with a cautions-apply USB-A-to-A cable **only if** you verify the frame isn't backfeeding 5V VBUS—prefer enabling **Wireless TCP ADB** via a terminal app or mouse if unsure!).
4. **Software-Locked USB Role & Frameo Host-Mode Lock (`persist.sys.usb.config`)**:
   - Even after toggling **USB Debugging ON**, some Rockchip ROMs leave the OTG controller in `host` or `mtp` mode until you open **Developer Options → Default USB Configuration → File Transfer** or reboot with the cable unplugged and plug in after boot completes.
   - **Frameo Host-Mode Trap**: Stock Frameo holds the OTG port in **USB Host mode** (expecting flash drives) until you open **Frameo Settings → Manage photos → Transfer from computer**—without toggling that, macOS/Linux/Windows will not see any USB device at all! (On Android 11+, **Wireless debugging → `adb pair`** can also bypass USB cable quirks completely.)

### C. Single-Client Wireless TCP ADB (`:5555`) on Older Android
On Android 6.0–8.1 `adbd` builds, TCP port `5555` frequently accepts **only one concurrent client connection**. If Home Assistant's `Android Debug Bridge` integration or a central `adb-server` is already connected to `<frame-ip>:5555`, running `adb connect <frame-ip>:5555` from your laptop will immediately show `offline` or `connection refused` until the other client disconnects!

---

## 5. Power Requirements, Voltage Traps & Thermal Realities

### A. Barrel-Jack Voltage Differences (`5V` vs `9V` vs `12V`)

> [!CAUTION]
> **Never swap barrel-jack power bricks between a 10" frame and a 15.6"+ frame without reading the label!**  
> Both frequently use identical-looking barrel plugs, and **plugging a 12V adapter into a 5V 10" frame will instantly destroy the PMIC (`RK809` / `RK817` / `AXP223`)**.

| Frame Size Class | Typical Input Spec | Common Connector | Real Steady-State Draw |
|---|---|---|---|
| **7" – 10.1" / 11" Frames** *(incl. `onn. 107K`)* | **5V DC @ 2.0A** (`10W`) | `3.5mm x 1.35mm` or `4.0mm x 1.7mm` barrel, or `USB-C 5V` | `2.8W – 4.5W` (100% brightness), `~1.8W` (dimmed) |
| **13.3" – 15.6" Frames** *(e.g. `ZN-DP1501`)* | **12V DC @ 1.5A – 2.0A** (`18W–24W`) | `5.5mm x 2.1mm` center-positive barrel | `6.5W – 11W` (drives higher-voltage LED backlight string) |
| **21.5"+ Wall Signage Frames** | **12V DC @ 3.0A** (`36W`) | `5.5mm x 2.1mm` / `5.5mm x 2.5mm` barrel | `14W – 22W` |

### B. Cheap Power Bricks & Wi-Fi / eMMC Brownouts
Bundled no-name 5V adapters often have poor load regulation and thin 24–26 AWG cords. When the CPU decodes a large image, the GPU blurs the background, the backlight is at 100%, and the SDIO Wi-Fi radio transmits at peak power simultaneously, voltage at the board can sag below `4.65V`—manifesting as:
- Mysterious `wlan0` disconnects every few hours (`WifiVendorHal` errors / DHCP renewals).
- Random screen flickers or spontaneous reboots.
- **Mitigation**: Set brightness to ~60–70% (`adb shell settings put system screen_brightness 160`), which dramatically reduces rail current and panel heat while looking more natural in indoor lighting.

### C. Corded-Only (Battery-Less) vs. Battery-Powered Tablets
- **Corded-Only Frames**: Almost no digital picture frame contains a LiPo battery (`dumpsys battery` reports hardcoded `AC powered: true, level: 100` or `0`). Any power blink or smart-plug off-cycle is an immediate **unclean power cut**. Modern `ext4` (with journaling on `/data`, as on `onn. 107K`) handles daily smart-plug power cuts reliably; older `F2FS` partitions on cheap eMMC (Android 8.1 boards) can occasionally suffer fsck delays after hundreds of hard cuts—prefer software black-screen/backlight dimming if your board uses old kernel `4.4` F2FS.
- **Repurposed Android Tablets (With LiPo Batteries)**: Unlike battery-less frames, leaving a tablet plugged in at 100% 24/7 accelerates battery swelling. Use an OEM battery charge-limit mode (60–80%) or a smart plug cycling between 20% and 80%.

### D. Extra Peripherals (Ambient LED Rings, PIR Motion Sensors, Light Sensors)
- **Ambient Lighting (e.g., `onn.` Ambient Light model)**: Often controlled by proprietary JNI/sysfs calls inside `net.frameo.frame`. Once Frameo is disabled, the rear ambient LEDs typically remain in their last hardware default or off state. If your model leaves them stuck on bright white, inspect `/sys/class/leds/` over ADB!
- **Front Motion / PIR Sensors**: Budget frames with a front "motion sensor" rarely expose it as a standard Android `SensorManager` proximity sensor—instead it's polled via a vendor GPIO/sysfs path inside Frameo. Fully Kiosk Browser's front-camera motion detection works **only** on repurposed tablets/smart displays that actually have a front camera.

---

## 6. Wi-Fi Radio Limitations (2.4 GHz, WPA3 & DFS Channels)

Budget frames cut RF costs aggressively (Realtek `RTL8189FTV` / `RTL8723DS`, Allwinner `XR819` / `XR829`):
1. **2.4 GHz Only**: Many 10" frames have **no 5 GHz radio**. Make sure the destination Wi-Fi broadcasts a 2.4 GHz SSID.
2. **WPA2/WPA3 Mixed-Mode & PMF (`802.11w`) Failures**: Older Realtek/Allwinner `wpa_supplicant` drivers frequently fail the 4-way handshake or drop every 10 minutes on SSIDs with **WPA3 Transition Mode** or **Protected Management Frames (PMF = Required/Optional)**. Setting an IoT SSID to pure **WPA2-PSK (AES/CCMP)** with **PMF Disabled** fixes 90% of "won't stay connected to Wi-Fi" reports.
3. **5 GHz DFS Channels**: Dual-band frames often only support UNII-1 (`36–48`) and UNII-3 (`149–165`) and cannot see router SSIDs sitting on DFS channels (`52–144`).

---

## 7. Display Panels: Portrait MIPI-DSI & Fake "1080p" Specs

- **Native Portrait Panels Mounted Sideways**: Most `1280x800` frames physically use an `800x1280` tablet MIPI-DSI panel rotated 90° or 270° in firmware (`ro.sf.hwrotation=90` or `270`). If disabling Frameo flips your screen sideways, lock system rotation via ADB:
  ```bash
  adb shell settings put system accelerometer_rotation 0
  adb shell settings put system user_rotation 1   # Try 0, 1, 2, or 3
  ```
- **"Supports 1080p" vs. Native Panel Resolution**: Many listings advertise *"FHD 1080p video/photo support"* on an `800x600` or `1024x600` TN panel! Run `adb shell wm size` to check physical pixels, and enable `optimize_images: true` in Immich Kiosk so the frame isn't burning `1 GB` RAM decoding 48-megapixel JPEGs for a `1280x800` screen.

---

## 8. Memory Headroom (`512 MB` / `1 GB` RAM, ZRAM & Multi-Day WebView Leak Curve)

- **Android 11 Go (`onn. 107K`, `1 GB` RAM + `720 MB` `zram0`) — 12-Day Empirical Findings**:
  - **Fresh boot**: Chromium 83 WebView renderer (`sandboxed_process1`) starts at `~50 MB` PSS (`~420 MB` `MemAvailable`, `0.00` memory PSI).
  - **~11 hours uptime** (`splitview` + `background_blur=true`, 30–60s cycle): WebView grows to `~195–205 MB` PSS (`~285 MB` `MemAvailable`, `0.00` PSI).
  - **~Day 5 continuous uptime without reboot**: WebView heap growth reaches **`~467 MB` PSS**, triggering `lmkd` thrashing. Crucially, `lmkd` kills `com.tailscale.ipn` (`oom_adj 100`) **before** the foreground WebView (`oom_adj 0`)—and **Android 11 Go fails to respawn `always_on_vpn_app` after an `lmkd` kill**, silently stranding the frame off Tailscale until reboot!
  - **Mitigations**:
    1. **Nightly Reboot Hygiene**: Schedule a staggered nightly `04:00 AM` `adb reboot` (or nightly smart-plug power cycle) to reset WebView back to `~50 MB` every 24 hours.
    2. **Server-Side `optimize_images: true`**: Prevents `1 GB` frames from decoding oversized originals and saves `~20+ GB/month` of WAN Tailscale bandwidth per frame.
    3. **Tailscale Background `appops`**: Set `RUN_IN_BACKGROUND allow` and `RUN_ANY_IN_BACKGROUND allow` on `com.tailscale.ipn` alongside Doze whitelisting.
- **512 MB RAM Frames**: Too tight to run Tailscale (`wireguard-go` + Go runtime) + Chromium WebView + SystemUI concurrently without constant Low Memory Killer (`lmkd`) evictions. On `512 MB` devices, offload VPN to a router/travel-router or use lightweight native apps.
- **Rooted Android 8.1 Frames with Small ZRAM (`360 MB`) + F2FS `/data`**: If WebView triggers periodic LMK reloads on a rooted Android 8.1 frame and `swapon /data/swapfile` fails with `Invalid argument (EINVAL)` (Linux 4.4 F2FS does not support direct swapfiles!), encapsulate the swapfile inside a loopback block device (`losetup /dev/block/loop0 /data/swapfile && mkswap /dev/block/loop0 && swapon -p 5 /dev/block/loop0`) below ZRAM (`swapon -p 10 /dev/block/zram0`) with `vm.swappiness=30`.
