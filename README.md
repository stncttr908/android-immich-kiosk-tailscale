# Android Digital Photo Frame — Immich Kiosk + Tailscale Setup

Turn an inexpensive off-the-shelf Android digital photo frame (or repurposed Android 8.0+ / API 26+ tablet) into a **zero-maintenance, private [Immich Kiosk](https://github.com/damongolding/immich-kiosk) appliance** connected over **[Tailscale](https://tailscale.com/)**—without opening ports on your home firewall, exposing your photo library to the public internet, or relying on third-party cloud frame apps.

This repository documents a battle-tested, cold-reboot-resilient setup (reference baseline: **Walmart onn. 10.1" / 11" Android 11 Wi-Fi Digital Photo Frame**, `KJM 107K` / Rockchip RK3326), alongside generalized provisioning scripts, server/ACL templates, a deep-dive guide on **where other frame models diverge** (SoCs, spoofed Android versions, USB-C CC resistor quirks, barrel-jack voltages, WebView signing, and RAM limits), and structured **GitHub Issue templates** so the community can report working frames and model-specific gotchas.

---

## TL;DR Setup (5 Minutes End-to-End)

Want the bare commands without the backstory? *(Also available standalone in **[00-quickstart-tldr.md](docs/guides/00-quickstart-tldr.md)**.)*

1. **Prep workstation**: Install `adb`, create a Tailscale Auth Key (`tag:photo-frame` so key expiry stays off), and fetch the APKs:
   ```bash
   ./scripts/download_apks.sh
   cp examples/env.example .env && $EDITOR .env   # Set IMMICH_KIOSK_URL + 2.4 GHz WPA2 Wi-Fi
   ```
2. **Unlock USB ADB**: Keep the **DC barrel brick plugged in**, attach a **USB-A to USB-C** cable *(C-to-C often fails)*, tap **Settings → About → Build number** 7–10x, enable **Developer options → USB debugging**, accept the RSA prompt, and verify SDK `>= 26` *(on Frameo frames, if USB won't enumerate, toggle **Frameo Settings → Manage photos → Transfer from computer** to switch out of USB Host mode; on Android 11+, you can also use cable-free **Wireless debugging → `adb pair`**)*:
   ```bash
   ./scripts/collect_frame_info.sh
   ```
3. **Run provisioning** *(stages system Wi-Fi on Android 10+ before disabling stock frame apps, installs `Tailscale` + `Fully Kiosk` or `ImmichFrame` + `KISS` fallback launcher, hardens background `appops`, kills bloatware/sleep, enables TCP `:5555` ADB)*:
   ```bash
   ./scripts/provision_frame.sh --env-file .env
   ```
4. **Authenticate Tailscale**:
   - `adb shell monkey -p com.tailscale.ipn -c android.intent.category.LAUNCHER 1`
   - Tap **Get Started → OK** (VPN prompt) → dismiss browser popup (`adb shell input keyevent 4`) → **Settings → Accounts → `⋮` → Use an auth key** → focus input & run `adb shell input text "tskey-auth-..."`.
   - Run `adb shell am start -a android.settings.VPN_SETTINGS` → Tailscale ⚙️ → **Always-on VPN = ON** *(leave **Block connections without VPN = OFF**!)*.
5. **Configure Fully Kiosk (Free Tier, zero watermark)**:
   - `adb shell am start -n de.ozerov.fully/.FullyActivity` → enter Start URL *(leave Kiosk Mode OFF)* → **START USING FULLY**.
   - Swipe from left edge → **Settings**: turn ON **Force Immersive Fullscreen**, **Keep Screen On**, **Launch on Boot**, **Auto Reload on Network Reconnect = ON**, and **Auto Reload after Page Error = `30`** *(keep **Auto Reload on Internet Reconnect = OFF** to avoid 10s ICMP ping-watchdog false reloads on 2.4 GHz Wi-Fi!)*.
6. **Verify cold boot & schedule nightly reset**: Unplug power for 10s (if asked once for a Home app, choose **KISS → Always**). Confirm Wi-Fi → Tailscale → fullscreen Immich Kiosk comes up untouched. On `1 GB` RAM frames, schedule a **nightly reboot** (smart plug power cycle or remote ADB cron) so multi-day WebView heap growth never triggers Android's `lmkd` to evict Tailscale.

---

## Why This Architecture?

- **Zero Public Exposure**: Immich and Immich Kiosk stay strictly private. Remote frames (e.g., at parents' or grandparents' homes) connect directly over an encrypted Tailscale mesh tunnel.
- **Survives CGNAT, Dynamic IPs & Dual-WAN Failover**: Unlike static Android WireGuard profiles (which resolve and cache your DDNS endpoint IP once at tunnel startup), Tailscale seamlessly handles ISP IP changes, CGNAT, DERP relay fallback, and multi-WAN failover.
- **100% Unattended Cold-Boot Recovery**: Power flickers, smart-plug night schedules, and Wi-Fi router reboots recover automatically (`wlan0` → Tailscale Always-on VPN → Fully Kiosk auto-reload → Immich Kiosk slideshow) with zero on-screen prompts.
- **No Paid Kiosk Watermarks Required**: Uses **Fully Kiosk Browser's free tier** cleanly by combining OS-level ADB settings with a lightweight fallback `HOME` launcher (`KISS`) instead of paid `Device Owner` / `Kiosk Mode (PLUS)` overlays.
- **Optional Scoped Remote ADB**: Keep persistent TCP ADB (`:5555`) reachable over Tailscale for remote diagnostics, URL updates, or screenshots—while firewalling the frame so it can **only** reach your Immich Kiosk port.

```mermaid
flowchart LR
    subgraph Remote["Remote Home (e.g., Parents' Wi-Fi)"]
        Frame["Android Frame (API 26+)<br/>Fully Kiosk + Tailscale<br/>(tag:photo-frame)"]
    end

    subgraph Tailnet["Tailscale Mesh (ACL Locked)"]
        ACL["ACL Policy:<br/>Frame ➔ Kiosk :3000 ONLY<br/>Admin ➔ Frame :5555 (ADB)"]
    end

    subgraph Homelab["Home Network / Server"]
        Router["Tailscale Host or<br/>Dedicated Subnet Router"]
        Shortlink["Per-Frame Short URL<br/>(Built-in Kiosk Redirects or 302)"]
        Kiosk["Immich Kiosk<br/>(:3000)"]
        Immich["Immich Server<br/>(:2283)"]
        ADB["Optional: Central ADB<br/>(:5037)"]
    end

    Frame -->|"Always-on VPN"| ACL
    ACL --> Router
    Router --> Shortlink
    Shortlink -->|"HTTP 302"| Kiosk
    Router --> Kiosk
    Kiosk -->|"Read-Only API Key"| Immich
    ADB -.->|"TCP :5555"| Frame
```

---

## Reference Hardware Baseline

| Attribute | Reference Model (Tested Primary) |
|---|---|
| **Retail Name** | Walmart **onn. 10.1" / 11" Wi-Fi Digital Photo Frame** (with Ambient Lighting) |
| **OEM / Model ID** | `KJM` / `107K` (Board `rk30sdk`) |
| **SoC & ABI** | Rockchip **RK3326** (Quad Cortex-A35, Mali-G31) running **32-bit `armeabi-v7a` userland** |
| **OS & Build** | **Android 11 Go** (API 30, `ro.config.low_ram=true`, Linux `4.19.193`, `user` build) |
| **Memory & Storage** | `1 GB` LPDDR3 (`961 MB` usable + `720 MB` ZRAM) / `32 GB` NAND (`~24 GB` free `/data`, marketed as 16 GB) |
| **Display** | `1280x800` IPS touchscreen @ `160 dpi` |
| **System WebView** | OEM-signed `com.android.webview` `83.0.4103.120` (renders Immich Kiosk cleanly) |
| **Power & Ports** | Dedicated `5V DC / 2A` barrel jack (corded, no internal battery) + USB data/OTG port + MicroSD |

> [!TIP]
> Have a different Frameo, Akimart, Dragon Touch, Uhale, or white-label Android frame? Read **[Hardware Divergences Across Models](docs/guides/02-hardware-divergences.md)** and check the **[Community Hardware Compatibility Matrix](docs/guides/04-hardware-compatibility-matrix.md)** before starting!

---

## Documentation & Guides

- **[5-Minute TL;DR Quickstart](docs/guides/00-quickstart-tldr.md)** — Just the commands and UI taps, zero fluff.
1. **[Full End-to-End Setup Guide](docs/guides/01-end-to-end-setup.md)**  
   Detailed walkthrough explaining the "Frameo Wi-Fi wipe" and `FallbackHome` bootloop traps, `provision_frame.sh`, browserless Tailscale Auth Key sign-in, Fully Kiosk free-tier settings, HTTP 302 shortlinks, and sleep schedules.
2. **[Hardware Divergences Across Models (SoC, USB, Power, OS & WebView)](docs/guides/02-hardware-divergences.md)**  
   Why frames look identical on the box yet behave wildly differently underneath: Rockchip vs. Allwinner vs. MediaTek, 32-bit userland on 64-bit chips, spoofed Android versions, USB-C missing `5.1 kΩ` CC resistors, `5V` vs. `12V` barrel jacks, 2.4 GHz WPA3 failures, and `1 GB` RAM swap tricks.
3. **[Tailscale ACLs, Subnet Routing & Scoped Remote ADB](docs/guides/03-tailscale-remote-adb-and-acl.md)**  
   Least-privilege Tailscale ACL tags, optional Alpine Linux subnet router setup for Dual-WAN homelabs, scoped `iptables` rules, fixing LAN router asymmetric conntrack drops, and `ADB_VENDOR_KEYS` sharing.
4. **[Community Hardware Compatibility Matrix](docs/guides/04-hardware-compatibility-matrix.md)**  
   Tested digital photo frames, known limitations (such as Android 6.0 Allwinner A33 builds), and how to probe a new frame safely.

---

## Repository Contents

```text
.
├── README.md
├── AGENTS.md
├── LICENSE
├── .github/
│   ├── CONTRIBUTING.md
│   └── ISSUE_TEMPLATE/
│       ├── config.yml
│       ├── working-frame-report.yml
│       └── frame-divergence-or-problem.yml
├── docs/
│   └── guides/
│       ├── 00-quickstart-tldr.md
│       ├── 01-end-to-end-setup.md
│       ├── 02-hardware-divergences.md
│       ├── 03-tailscale-remote-adb-and-acl.md
│       └── 04-hardware-compatibility-matrix.md
├── examples/
│   ├── env.example
│   ├── immich-kiosk/
│   │   └── config.yaml
│   └── tailscale/
│       ├── acl-policy.hujson
│       └── apply-frame-routes.sh
└── scripts/
    ├── collect_frame_info.sh
    ├── download_apks.sh
    ├── provision_frame.sh
    └── wire_remote_adb_routes.sh
```

---

## Community Reports: Share Your Frame!

Cheap digital photo frames frequently swap internal mainboards (`RK3326` ↔ `RK3126` ↔ `Allwinner A133` ↔ `Allwinner A33`) across retail batches without changing the box or retail SKU. Your reports save others hours of guesswork:

- **Got a frame working?** Open a **[Working Frame Report](../../issues/new?template=working-frame-report.yml)**.
- **Hit a quirk, boot issue, USB/power difference, or incompatible Android version?** Open a **[Hardware Divergence / Issue Report](../../issues/new?template=frame-divergence-or-problem.yml)**.

Run `./scripts/collect_frame_info.sh` over ADB first—it collects exact SoC, SDK, ABI, RAM/swap, WebView, and partition telemetry while **automatically redacting serial numbers, MAC addresses, and IP addresses**. See **[`.github/CONTRIBUTING.md`](.github/CONTRIBUTING.md)** for the full checklist of physical power, USB, FCC ID, and firmware specs to gather, and **[`AGENTS.md`](AGENTS.md)** if you are pointing an AI coding agent (Antigravity, Claude Code, Codex, Cursor, etc.) at your frame and this repo.
