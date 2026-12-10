# Contributing Working Models & Hardware Divergence Reports

Thank you for helping document the hardware inside off-the-shelf Android digital photo frames!

White-label manufacturers and retail brands (`onn.`, Frameo OEMs, Akimart, Dragon Touch, Uhale, Biu Frame, etc.) routinely **swap internal mainboards, Wi-Fi radios, USB port wiring, and Android SDK versions across production batches without changing the box or product listing**. Detailed, standardized reports save everyone else from buying incompatible batches or frying a 5V board with a 12V barrel plug.

---

## Quick Start: Automated Hardware Probe

Before (or after) provisioning your frame, connect over ADB and run our read-only fingerprinter:

```bash
./scripts/collect_frame_info.sh
```

This collects your exact SoC, kernel, real Android SDK, CPU ABI, display geometry, RAM/ZRAM, `/data` filesystem, System WebView version, and OEM packages—while **automatically redacting device serial numbers, MAC addresses, and private/Tailscale IPv4 addresses**.

---

## Complete Checklist of Specs & Observations to Gather

Because ADB cannot see what is printed on your wall brick, which USB cable failed, or what retail SKU was on the box, please gather **both** the physical specs below and the `./scripts/collect_frame_info.sh` output when reporting a working (or divergent) model:

### 1. Retail & Batch Identification
- **Brand & Exact Product Title**: As listed on the box or store page (e.g., *Walmart onn. 10.1" Wi-Fi Digital Photo Frame with Ambient Lighting*).
- **Screen Size & Aspect Ratio**: e.g., `10.1" (16:10)`, `15.6" (16:9)`, `8" (4:3)`.
- **Retailer SKU / UPC / Model # / Amazon ASIN**: Printed on the barcode label or back of the frame.
- **FCC ID (Highly Valuable!)**: Printed on the rear regulatory sticker (e.g., `2A...`). FCC filings reveal internal PCB photos, exact SoC, and Wi-Fi chipset revisions across batches!
- **Approximate Purchase Date**: Month & Year (helps track silent mid-cycle board swaps).

### 2. Power Brick & Electrical Specs
- **Adapter Output Rating**: Exact DC Voltage (`V`) and Current (`A`) printed on the included wall wart (e.g., `5V ⎓ 2.0A` vs. `12V ⎓ 1.5A`).
- **Power Connector Type & Size**:
  - Barrel jack dimensions if known (`3.5mm x 1.35mm`, `4.0mm x 1.7mm`, `5.5mm x 2.1mm`) + polarity (almost always center-positive), **or** `USB-C`.
- **Corded vs. Internal Battery**: Confirm whether removing DC power shuts the frame off immediately (corded-only) or if it has an internal battery.
- **Optional Power Meter Reading**: Steady-state wall draw in Watts at full brightness vs. dimmed/sleep.

### 3. Physical Ports, USB Enumeration & Extra Peripherals
- **All Ports & Chassis Labels**: List every physical port and how it is labeled (`DC`, `USB`, `OTG`, `SERVICE`, `USB-A`, `MicroSD`, `3.5mm`).
- **USB Cable & ADB Enumeration Behavior**:
  - Did a **USB-C to USB-C** cable enumerate on your computer, or did it **require a USB-A to USB-C cable / hub** (indicating missing `5.1 kΩ` CC pull-down resistors)?
  - Did the DC power brick have to stay plugged into the wall while USB was connected to your PC?
  - Did you have to change **Developer Options → Default USB Configuration / USB Mode** (e.g., from `Host` or `Charging` to `Peripheral` / `MTP`) before `adb devices` saw it?
- **Physical Buttons & Hardware Extras**:
  - Buttons present (Power only, or Volume / Back / Reset pinhole?).
  - Extra hardware: Rear **Ambient LED ring**, front **PIR motion sensor**, **ambient light sensor**, or **speakers**—and how they behave once the stock Frameo/OEM app is disabled (e.g., stays off, stuck on, or controllable via `/sys/class/leds/`).

### 4. Unlocking ADB & Firmware Quirks
- **How Developer Options Was Unlocked**:
  - e.g., *Settings → About → Tap Build Number 7x*, developer PIN needed (`0000`, `1234`, last 4 of MAC), Frameo *Beta / ADB toggle*, or USB OTG keyboard shortcut (`Win+I` / `Win+N`).
- **Version Spoofing Check**:
  - What Android version did the **About** screen claim vs. what `ro.build.version.sdk` actually reported? (`23` = 6.0, `25` = 7.1, `27` = 8.1, `29` = 10, `30` = 11, `31` = 12).
- **OEM Packages & Bloatware**:
  - Stock frame package name (`net.frameo.frame`, `com.zeasn.*`, `com.uhale.*`, etc.) and any vendor FOTA updaters (`com.bnd.update`, `android.rockchip.update.service`, etc.) that crash-looped or rejected `pm disable-user`.
- **Display Orientation & WebView Rendering**:
  - Did disabling the stock app rotate the screen 90°/180°/270° (requiring `settings put system user_rotation 1/2/3`)?
  - Did the built-in System WebView handle `layout=splitview`, `background_blur=true`, and CSS transitions smoothly, or did you need `transition=none` / native `ImmichFrame`?

### 5. Wi-Fi & Unattended Cold-Boot Verification
- **Wi-Fi Radio Support**: `2.4 GHz` only or dual-band `2.4 / 5 GHz`? Any issues with `WPA2/WPA3` mixed mode or `802.11w` PMF?
- **Cold-Boot Test Result**: Confirm what happens when you **unplug DC power for 10 seconds and plug it back in**:
  - Does Wi-Fi reconnect automatically?
  - Does Tailscale (`Always-on VPN`) come back online without opening the app?
  - Does Fully Kiosk (or ImmichFrame) launch fullscreen and load photos without any Device Admin, launcher chooser, or FOTA crash dialogs?
  - Does TCP ADB (`:5555`) remain reachable across the reboot?

---

## How to Submit Your Findings

### Option A: Open a Structured GitHub Issue (Easiest)
Use one of our pre-built Issue Forms:
1. **[✅ Working Frame Report](ISSUE_TEMPLATE/working-frame-report.yml)** — For frames confirmed working with Tailscale (or WireGuard) + Immich Kiosk / ImmichFrame.
2. **[⚠️ Hardware Divergence / Issue Report](ISSUE_TEMPLATE/frame-divergence-or-problem.yml)** — For models that diverged from the guide, needed special workarounds, or proved incompatible (e.g., locked ADB, SDK 23, `< 512 MB` RAM).

### Option B: Submit a Pull Request
- Add a row to [`docs/guides/04-hardware-compatibility-matrix.md`](../docs/guides/04-hardware-compatibility-matrix.md) with your tested model's specs and quirks.
- If you discovered a reusable SoC/ROM/USB/power behavior, add a subsection to [`docs/guides/02-hardware-divergences.md`](../docs/guides/02-hardware-divergences.md) (and if it requires an agent safety rule, note it in [`AGENTS.md`](../AGENTS.md)).

---

## Privacy & Secret Redaction Checklist

Before submitting an Issue or Pull Request, verify that your text contains **zero**:
- [ ] Tailscale Auth Keys (`tskey-auth-...`), real `100.x.y.z` tailnet IPs, or `*.ts.net` tailnet names.
- [ ] Immich API keys, album or person UUIDs, or private domain names.
- [ ] Home or family Wi-Fi SSIDs, BSSIDs, or passphrases.
- [ ] Unredacted hardware serial numbers (`ro.serialno`), Wi-Fi MAC addresses, or Fully Kiosk Device IDs.
