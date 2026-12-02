#!/usr/bin/env bash
# Tailscale + Mullvad exit node with a fail-closed kill switch.
#
#   vpn start    apply the kill switch, then reconnect if already logged in (postStartCommand)
#   vpn up       log in (prints a URL) and route all traffic through the exit node
#   vpn status   show Tailscale state and the public exit as seen by Mullvad
#
# Kill switch: nothing may leave through the container's uplink unless tailscaled sent it
# (tailscaled marks its own packets with 0x80000). Everything else, including the inner
# Docker engine's containers, can only reach the internet through tailscale0.
set -euo pipefail

EXIT_NODE="${2:-${TS_EXIT_NODE:-}}"
TS_MARK=0x80000/0xff0000

uplink() { ip -o route show default | awk '{print $5; exit}'; }

host_ip() { getent ahostsv4 host.docker.internal | awk '{print $1; exit}'; }

kill_switch() {
    local dev host
    dev=$(uplink)
    [[ -n "$dev" ]] || { echo "vpn: no default route, nothing to guard"; return 0; }
    host=$(host_ip || true)
    for ipt in iptables ip6tables; do
        sudo "$ipt" -N VPN_GUARD 2>/dev/null || sudo "$ipt" -F VPN_GUARD
        # No plaintext DNS or DoT on the uplink, even from tailscaled: lookups go through the tunnel.
        for proto in udp tcp; do
            sudo "$ipt" -A VPN_GUARD -o "$dev" -p "$proto" -m multiport --dports 53,853 -j REJECT
        done
        sudo "$ipt" -A VPN_GUARD -o "$dev" -m mark --mark "$TS_MARK" -j RETURN
        if [[ "$ipt" == iptables && -n "$host" ]]; then
            # The Docker host itself (Ollama on the Mac); this never reaches the LAN.
            sudo "$ipt" -A VPN_GUARD -o "$dev" -d "$host" -j RETURN
        fi
        sudo "$ipt" -A VPN_GUARD -o "$dev" -j REJECT
        sudo "$ipt" -C OUTPUT -j VPN_GUARD 2>/dev/null || sudo "$ipt" -I OUTPUT 1 -j VPN_GUARD
        # Inner Docker containers: Docker evaluates DOCKER-USER before its own accept rules.
        sudo "$ipt" -N DOCKER-USER 2>/dev/null || true
        sudo "$ipt" -C DOCKER-USER -j VPN_GUARD 2>/dev/null || sudo "$ipt" -I DOCKER-USER 1 -j VPN_GUARD
        sudo "$ipt" -C FORWARD -j DOCKER-USER 2>/dev/null || sudo "$ipt" -I FORWARD 1 -j DOCKER-USER
    done
    echo "vpn: kill switch on; traffic leaves $dev only through Tailscale"
}

logged_in() { tailscale status --json 2>/dev/null | jq -e '.BackendState == "Running" or .BackendState == "Stopped"' >/dev/null; }

# Pick the exit node: the one asked for, else the one already saved, else Tailscale's suggestion
# (with the Mullvad add-on that is the nearest Mullvad server).
pick_exit_node() {
    [[ -n "$EXIT_NODE" ]] && { echo "$EXIT_NODE"; return; }
    local saved
    saved=$(tailscale status --json | jq -r '.ExitNodeStatus.TailscaleIPs[0] // empty' | cut -d/ -f1)
    [[ -n "$saved" ]] && { echo "$saved"; return; }
    tailscale exit-node suggest 2>/dev/null | sed -n 's/^Suggested exit node: *\([^ ]*\).*/\1/p' | sed 's/\.$//'
}

# Log in (with TS_AUTH_KEY from .env when present), pin an exit node, block all inbound
# tailnet connections. Called on every container start, so the tunnel is up from the start.
connect() {
    if ! logged_in; then
        if [[ -n "${TS_AUTH_KEY:-}" ]]; then
            sudo tailscale up --auth-key="$TS_AUTH_KEY" --shields-up --accept-dns=true
        else
            sudo tailscale up --shields-up --accept-dns=true
        fi
    fi
    # The Tailscale feature may already have logged in at boot with its own flags: lock down now.
    sudo tailscale set --shields-up --accept-dns=true --accept-routes=false
    local node=""
    for _ in $(seq 1 15); do
        node=$(pick_exit_node) && [[ -n "$node" ]] && break
        sleep 2
    done
    if [[ -z "$node" ]]; then
        echo "vpn: logged in, but the tailnet offers no exit node, so the internet stays blocked." >&2
        echo "     Enable the Mullvad add-on in the Tailscale admin console, or: vpn up <node>" >&2
        return 1
    fi
    sudo tailscale set --shields-up --accept-dns=true \
        --exit-node="$node" --exit-node-allow-lan-access=false
    echo "vpn: all traffic now exits through $node"
}

case "${1:-status}" in
    start)
        kill_switch
        connect || true
        ;;
    up)
        kill_switch
        connect
        ;;
    status)
        tailscale status || true
        curl -fsS --max-time 10 https://am.i.mullvad.net/json | jq '{ip, country, mullvad_exit_ip}' \
            || echo "vpn: no internet (expected while the tunnel is down)"
        ;;
    *)
        echo "usage: vpn start|up|status" >&2
        exit 2
        ;;
esac
