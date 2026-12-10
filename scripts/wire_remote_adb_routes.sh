#!/usr/bin/env bash
set -euo pipefail

# Optional Homelab Helper: Wire a Tailscale photo frame IP into a dedicated
# Tailscale subnet router + central ADB management host so:
#   1. Only explicitly allowed LAN hosts can connect out to <frame-ip>:5555
#   2. The ADB host uses a direct L2 /32 route to the subnet router (avoiding
#      LAN firewall asymmetric conntrack drops!)
#
# Usage:
#   ./scripts/wire_remote_adb_routes.sh \
#     --frame-ip 100.64.0.42 \
#     --router-ssh root@tailscale-router \
#     --router-lan-ip 10.0.10.54 \
#     --adb-host-ssh user@adb-host

FRAME_IP=""
ROUTER_SSH=""
ROUTER_LAN_IP=""
ADB_HOST_SSH=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --frame-ip)
      FRAME_IP="${2:-}"
      shift 2
      ;;
    --router-ssh)
      ROUTER_SSH="${2:-}"
      shift 2
      ;;
    --router-lan-ip)
      ROUTER_LAN_IP="${2:-}"
      shift 2
      ;;
    --adb-host-ssh)
      ADB_HOST_SSH="${2:-}"
      shift 2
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

if [[ -z "$FRAME_IP" || -z "$ROUTER_SSH" || -z "$ROUTER_LAN_IP" ]]; then
  echo "Error: --frame-ip, --router-ssh, and --router-lan-ip are required." >&2
  exit 1
fi

echo "==> [1/2] Registering ${FRAME_IP} in ${ROUTER_SSH}:/etc/tailscale-frames.list"
ssh "$ROUTER_SSH" "
set -euo pipefail
touch /etc/tailscale-frames.list
grep -qxF '${FRAME_IP}' /etc/tailscale-frames.list || echo '${FRAME_IP}' >> /etc/tailscale-frames.list
/usr/local/bin/apply-frame-routes.sh
"

if [[ -n "$ADB_HOST_SSH" ]]; then
  echo "==> [2/2] Adding direct L2 /32 route on ${ADB_HOST_SSH} via ${ROUTER_LAN_IP}"
  ssh "$ADB_HOST_SSH" "
  set -euo pipefail
  sudo ip route replace ${FRAME_IP}/32 via ${ROUTER_LAN_IP}
  "
  echo "    Note: Persist '${FRAME_IP}/32 via ${ROUTER_LAN_IP}' in your OS network config (Netplan / systemd-networkd / /etc/network/interfaces)."
fi

echo ""
echo "==> Done! Remember to also add a static route on your LAN gateway if other allowed hosts need access:"
echo "    Destination: ${FRAME_IP}/32 -> Next Hop: ${ROUTER_LAN_IP}"
