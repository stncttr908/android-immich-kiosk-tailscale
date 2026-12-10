# Tailscale ACLs, Subnet Routing & Scoped Remote ADB

Once a digital photo frame leaves your house (e.g., sitting on Wi-Fi at a relative's home), two security and networking goals matter:

1. **Zero-Trust Frame Isolation**: If someone plugs a laptop into the physical USB port on the back of a remote frame—or if an Android 11 WebView vulnerability is ever exploited—that frame **must not** have full access to your home LAN, NAS, SSH ports, or Immich admin API.
2. **Reliable Remote Management (Optional)**: Having persistent TCP ADB (`:5555`) reachable *from* your admin workstation or home server *to* the frame over Tailscale makes updating URLs, grabbing screenshots, or debugging Wi-Fi effortless—without driving across town.

This guide covers both the **Simple Direct Setup** (recommended for most users) and the **Advanced Subnet Router + Central ADB Server Setup** (ideal for VLAN/Dual-WAN homelabs).

---

## Pattern A: Simple Direct Tailscale + Least-Privilege ACLs (Recommended)

Install Tailscale directly on the Linux host (or as a Docker sidecar container) running **Immich Kiosk**, and tag your frames with `tag:photo-frame`.

### 1. Tag Your Frames
When generating an Auth Key in Tailscale (**Settings → Keys**), assign `tag:photo-frame`:
- Tagged devices automatically **disable key expiry** (so frames never silently disconnect after 6 months).
- Tagged devices lose your personal user identity—meaning they **cannot** connect to any other device on your tailnet unless explicitly allowed in your ACLs.

### 2. Apply Least-Privilege Tailscale ACLs
See [`examples/tailscale/acl-policy.hujson`](../../examples/tailscale/acl-policy.hujson). At a glance:

- `tag:photo-frame` → `tag:kiosk-server:3000` *(and `:8080` if using a shortlink redirector)*: **ALLOWED**
- `tag:photo-frame` → Anything else (Immich `:2283`, SSH `:22`, Proxmox, SMB/NFS, other frames): **DENIED**
- `autogroup:admin` → `tag:photo-frame:5555`: **ALLOWED** *(unidirectional—you can `adb connect <frame-tailscale-ip>:5555`, while the frame cannot initiate connections back to you!)*

---

## Pattern B: Dedicated Tailscale Subnet Router (Dual-WAN & Central ADB Server)

If you run a multi-VLAN or **Dual-WAN** homelab (where static WireGuard servers bind to a single WAN or Android WireGuard caches stale DDNS endpoints during failover), or if you run a centralized `adb-server` container on a non-Tailscale LAN host (e.g., for Home Assistant or fleet monitoring), a lightweight **Alpine Linux LXC / VM Subnet Router** works cleanly—with two subtle networking gotchas to watch out for.

### Gotcha 1: Scoped `iptables` Forwarding & Two Reboot/Upgrade Traps
If your subnet router advertises your server subnet (e.g., `10.0.10.0/24`) and enables IP forwarding (`net.ipv4.ip_forward=1`), combine Tailscale ACLs with local `iptables` rules on the subnet router so LAN → Tailscale `:5555` traffic is permitted **only** from your designated management host(s) to explicitly listed frame `/32` Tailscale IPs.

Watch out for two real-world Linux subnet-router traps discovered during multi-week operation:
1. **`tailscaled` Restart Pushes `ts-forward` Ahead of `FRAME_ADB_FWD`**: Whenever `tailscaled` restarts or upgrades, it re-inserts `ts-forward` at rule `#1` of `iptables FORWARD`—silently bypassing `FRAME_ADB_FWD` unless you insert `RELATED,ESTABLISHED` + `FRAME_ADB_FWD` (ending in `-j DROP`) ahead of `ts-forward` via a post-start hook (`start_post()` in Alpine `/etc/conf.d/tailscale` or `ExecStartPost=` in systemd).
2. **Alpine Linux `net.ipv4.ip_forward=0` After Reboot**: Alpine's `sysctl` OpenRC service is not enabled by default, so after a container/VM reboot frames appear `active` on Tailscale while all forwarded packets silently drop. Enable `rc-update add sysctl boot` and set `sysctl -w net.ipv4.ip_forward=1` inside your firewall script.

See [`examples/tailscale/apply-frame-routes.sh`](../../examples/tailscale/apply-frame-routes.sh) and [`scripts/wire_remote_adb_routes.sh`](../../scripts/wire_remote_adb_routes.sh) for a ready-to-adapt firewall script (`FRAME_ADB_FWD` + `FRAME_ADB_NAT`) that handles both traps.

### Gotcha 2: Avoiding LAN Router Asymmetric Conntrack Drops
Suppose:
- Your router/gateway is `10.0.10.1` (e.g., UniFi Cloud Gateway, OPNsense, pfSense).
- Your Tailscale subnet router is `10.0.10.54`.
- Your central `adb-server` host is `10.0.10.238` (on the **same `/24` VLAN** as `10.0.10.54`).

If you only add a static route for `<frame-tailscale-ip>/32 -> 10.0.10.54` on your main gateway (`10.0.10.1`):
1. `10.0.10.238` sends TCP `SYN` (`-> 100.x.y.z:5555`) to its default gateway `10.0.10.1`, which hairpins it to `10.0.10.54`.
2. When the frame replies with `SYN+ACK`, `10.0.10.54` sees `10.0.10.238` is directly reachable on local L2 Ethernet and delivers `SYN+ACK` **directly** to `10.0.10.238`—bypassing `10.0.10.1`.
3. Stateful firewall conntrack on `10.0.10.1` never saw the `SYN+ACK`, marks the subsequent `ACK` from `10.0.10.238` as `INVALID`, and drops the connection (`adb connect` hangs or shows `offline`)!

**The Fix**: Add a direct `/32` route (or `100.64.0.0/10` CGNAT route if not conflicting with ISP CGNAT) directly on the `adb-server` host pointing to `10.0.10.54`:

```bash
sudo ip route replace <frame-tailscale-ip>/32 via 10.0.10.54
```

Now both outbound and inbound packets stay cleanly on L2 between `adb-server` and `tailscale-router`.

### Gotcha 3: Remote ADB Polling Storms Over 2.4 GHz Wi-Fi (Home Assistant & Watchdogs)
Budget 2.4 GHz frame Wi-Fi frequently exhibits 30–70 ms latency spikes and occasional single-packet drops:
- **Home Assistant `androidtv` Integration**: HA's default `androidtv` integration polls every **10 seconds** (`~8,640 polls/day/frame`) with `get_sources` and `screencap` enabled—causing frequent `FAIL` socket timeouts over Tailscale and adding ~30 seconds to HA Core startup. Disable built-in polling (`pref_disable_polling: true`, `get_sources: false`, `screencap_interval: 0`) and trigger `homeassistant.update_entity` on a gentle 10-minute automation instead.
- **Custom `adb-server` Watchdogs**: If you run a background healthcheck script (`adb shell true`), use an `>= 8s` timeout and require **3 consecutive failures** before resetting the ADB transport, rather than a tight `3s` single-strike check.

---

## Non-Disruptive Background Tailscale Reconnect

On unrooted `user` builds, `adb shell am start-foreground-service -n com.tailscale.ipn/.IPNService` fails with `Permission Denial: not exported`. If Tailscale ever disconnects while you still have local LAN ADB access, reconnect it cleanly **in the background** without pulling Fully Kiosk out of the foreground:

```bash
adb shell am broadcast -a com.tailscale.ipn.CONNECT_VPN -n com.tailscale.ipn/.IPNReceiver
```

---

## Sharing ADB Keys Across Workstation & Server (`ADB_VENDOR_KEYS`)

Android stores trusted workstation public keys in `/data/misc/adb/adb_keys`. On unrooted `user` builds (like the `onn. / KJM 107K`), `/data/misc/adb/adb_keys` is not world-writable from `shell`.

To let a central headless `adb-server` container (or Home Assistant's Android Debug Bridge integration) connect to your frames over Tailscale **without** triggering a second interactive *"Allow USB debugging?"* popup on a remote frame:

1. Authorize your laptop once over USB during initial provisioning (`~/.android/adbkey` + `~/.android/adbkey.pub`).
2. Copy that private key (or generate a dedicated provisioning keypair used from Step 1) to your headless `adb-server` host (chmod `0600`) and export `ADB_VENDOR_KEYS`:

```bash
export ADB_VENDOR_KEYS=/root/.android/provisioning_adbkey
adb start-server
adb connect <frame-tailscale-ip>:5555
```

Because the frame already trusts that RSA keypair—and `provision_frame.sh` sets `settings put global adb_allowed_connection_time 0` (disabling Android 11's 7-day unused-key expiration)—headless connections authenticate silently across reboots. *(Empirically verified across 12+ days and daily reboots with zero `unauthorized` prompts.)*
