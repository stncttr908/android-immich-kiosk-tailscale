# Community Hardware Compatibility Matrix

Because digital photo frame brands frequently revise internal PCBs without changing retail names, we track **both** the retail product listing and the underlying `getprop` hardware fingerprint.

Want to add a frame you tested—or report a batch that changed hardware?
1. Run `./scripts/collect_frame_info.sh` over ADB (auto-redacts serials, MACs, and IPs).
2. Submit a **[Working Frame Report](../../../../issues/new?template=working-frame-report.yml)** or **[Hardware Divergence / Issue Report](../../../../issues/new?template=frame-divergence-or-problem.yml)**.

---

## Verified & Tested Digital Photo Frames

| Retail Brand & Name | OEM / Model (`ro.product.model`) | SoC & ABI | Real Android / SDK | RAM / Swap / `/data` | System WebView | Power & USB Notes | Tailscale + Immich Kiosk Status |
|---|---|---|---|---|---|---|---|
| **Walmart onn. 10.1" / 11" Wi-Fi Digital Photo Frame (w/ Ambient Lighting)** | `KJM` / `107K`<br/>(`rk30sdk`) | Rockchip **RK3326**<br/>(`armeabi-v7a` 32-bit userland) | **Android 11 Go**<br/>(API `30`, unrooted `user`) | `961 MB` RAM + `720 MB` ZRAM / `24 GB` free `ext4` | `83.0.4103.120` (OEM-signed) | `5V / 2A` barrel jack + USB data port (use USB-A-to-C cable; toggle Frameo *Transfer from computer* if USB stays in Host mode). | **✅ Fully Working (12-Day Soak-Verified Reference Baseline)**<br/>Stage system Wi-Fi + `KISS` before disabling Frameo; `pm uninstall -k --user 0 com.bnd.update`; set FKB `Auto Reload on Internet Reconnect = OFF`; schedule nightly reboot for 5-day WebView heap growth; 12+ day persistent RSA ADB verified. |
| **Frameo 10.1" OEM Wi-Fi Frame** | Generic OEM<br/>(`rk3326`) | Rockchip **RK3326**<br/>(`armeabi-v7a` 32-bit userland) | **Android 8.1.0**<br/>(API `27`, rooted) | `1 GB` RAM + `360 MB` ZRAM (+ optional `2 GB` loop swap) / `25 GB` `ext4` | `106.0.5249.126` | `5V / 2A` barrel jack + Micro-USB / USB-C OTG. | **✅ Fully Working**<br/>Native DSI panel is `800x1280` rotated in software. Single-client TCP `:5555` `adbd`. |
| **Frameo 15.6" Wall Frame (`ZN-DP1501`)** | Zeasn / Frameo<br/>(`ZN-DP1501`) | Rockchip **RK3326**<br/>(`armeabi-v7a` 32-bit userland) | **Android 8.1.0**<br/>(API `27`, rooted, Kernel `4.4.138`) | `953 MB` RAM + `360 MB` ZRAM + `2 GB` loop swap on `F2FS` | `100.x` | **`12V / 1.5A–2A` barrel jack** *(do NOT mix bricks with 5V 10" frames!)* | **✅ Working (with Quirks)**<br/>OEM `services.vdex` wipes `device_policies.xml` if Zeasn app is removed (avoid `Device Admin` in FKB!). F2FS requires `/dev/block/loop0` for extra swapfile; `setprop ctl.stop daemonsu` stops SuperSU init loop. |
| **Frameo 10" Budget White Frame** | Generic OEM<br/>(`astar_xr819`) | Allwinner **A33**<br/>(`armeabi-v7a` 32-bit, `XR819` 2.4 GHz Wi-Fi) | **Android 6.0.1**<br/>(API `23`) | `1 GB` RAM / `16 GB` NAND | `106.0.5249.126` (max for API 23) | `5V / 2A` barrel jack + Micro-USB OTG. | **⚠️ Partial — No Native Tailscale**<br/>Tailscale requires API `26+`. WireGuard (`minSdk 21`) installs, *but* OEM `BackgroundManagerService` blocks boot VPN & `adbd` lacks `CAP_SYS_ADMIN`. Workaround: upstream VPN router or read-only tunnel + User CAs (`ISRG Root X1` / `GTS Root R4`). |

---

## Status Legend

- **✅ Fully Working**: Runs Tailscale (`Always-on VPN`) + Immich Kiosk (via Fully Kiosk Browser or ImmichFrame) reliably across cold reboots with zero manual intervention.
- **⚠️ Partial / Workaround Needed**: Displays Immich Kiosk cleanly on LAN, or works remotely only via WireGuard / upstream VPN router / custom boot script due to legacy Android SDK (`< 26`) or aggressive vendor task killers.
- **❌ Incompatible**: Locked bootloader with ADB permanently fused off, `< 512 MB` RAM unable to sustain WebView, or non-Android RTOS firmware. *(Even ❌ reports are super valuable—submit an issue so buyers know what to avoid!)*
