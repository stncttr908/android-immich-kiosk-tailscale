#!/usr/bin/env sh
set -eu

# Example /usr/local/bin/apply-frame-routes.sh for a dedicated Linux Tailscale Subnet Router.
# Allows ONLY designated LAN management hosts (e.g., an adb-server host) to initiate
# TCP :5555 (ADB) and ICMP ping connections to listed Tailscale frame IPs in
# /etc/tailscale-frames.list, while dropping any unsolicited LAN -> Tailscale forwarding.
#
# Persistence notes:
#   - On Alpine Linux (OpenRC):
#       1. Enable sysctl at boot (`rc-update add sysctl boot`) AND invoke this script from
#          `/etc/local.d/tailscale-frames.start` (`chmod +x`).
#       2. Add a `start_post()` hook in `/etc/conf.d/tailscale` that waits for `ts-forward`
#          and re-runs `/usr/local/bin/apply-frame-routes.sh`, because restarting `tailscaled`
#          re-inserts `ts-forward` at rule #1 of FORWARD!
#   - On systemd distros: add `ExecStartPost=/usr/local/bin/apply-frame-routes.sh` via a
#     `tailscaled.service` drop-in.

LAN_IF="${LAN_IF:-eth0}"
TS_IF="${TS_IF:-tailscale0}"
ALLOWED_LAN_HOSTS="${ALLOWED_LAN_HOSTS:-10.0.10.238}"
FRAMES_LIST="/etc/tailscale-frames.list"

# Ensure kernel IPv4 forwarding is enabled immediately (even if sysctl boot service wasn't enabled)
sysctl -w net.ipv4.ip_forward=1 >/dev/null

[ -f "$FRAMES_LIST" ] || touch "$FRAMES_LIST"

# Create or flush custom chains
iptables -t filter -N FRAME_ADB_FWD 2>/dev/null || iptables -t filter -F FRAME_ADB_FWD
iptables -t nat -N FRAME_ADB_NAT 2>/dev/null || iptables -t nat -F FRAME_ADB_NAT

# Remove any prior hook rules so we always insert cleanly ahead of Tailscale's `ts-forward`
while iptables -t filter -D FORWARD -i "$TS_IF" -o "$LAN_IF" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2>/dev/null; do :; done
while iptables -t filter -D FORWARD -i "$LAN_IF" -o "$TS_IF" -j FRAME_ADB_FWD 2>/dev/null; do :; done

iptables -t filter -I FORWARD 1 -i "$TS_IF" -o "$LAN_IF" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
iptables -t filter -I FORWARD 2 -i "$LAN_IF" -o "$TS_IF" -j FRAME_ADB_FWD

iptables -t nat -C POSTROUTING -o "$TS_IF" -j FRAME_ADB_NAT 2>/dev/null \
  || iptables -t nat -A POSTROUTING -o "$TS_IF" -j FRAME_ADB_NAT

# Populate scoped allowlist rules
iptables -t filter -A FRAME_ADB_FWD -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT

while IFS= read -r frame_ip || [ -n "$frame_ip" ]; do
  case "$frame_ip" in
    ""|\#*) continue ;;
  esac
  for src_ip in $ALLOWED_LAN_HOSTS; do
    iptables -t filter -A FRAME_ADB_FWD -s "$src_ip" -d "${frame_ip}/32" -p tcp --dport 5555 -j ACCEPT
    iptables -t filter -A FRAME_ADB_FWD -s "$src_ip" -d "${frame_ip}/32" -p icmp --icmp-type 8 -j ACCEPT
  done
  iptables -t nat -A FRAME_ADB_NAT -d "${frame_ip}/32" -j MASQUERADE
done < "$FRAMES_LIST"

# Drop all other LAN -> tailscale0 initiation attempts before reaching `ts-forward`
iptables -t filter -A FRAME_ADB_FWD -j DROP
