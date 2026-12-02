#!/usr/bin/env bash
# Two modes, chosen on every start by .devcontainer/.env:
#
#   TS_AUTH_KEY set    private mode: kill switch on, Tailscale login, and a Mullvad exit node is
#                      mandatory. With no Mullvad node, the container stays offline (fail closed).
#   TS_AUTH_KEY empty  normal mode: no VPN, no kill switch, ordinary networking.
#
#   vpn start          apply the mode above (postStartCommand)
#   vpn up [node]      private mode now, optionally pinning a Mullvad node
#   vpn status         show the mode, Tailscale state and the public exit as seen by Mullvad
#
# Kill switch: nothing may leave through the container's uplink unless tailscaled sent it
# (tailscaled marks its own packets with 0x80000). Everything else, including the inner
# Docker engine's containers, can only reach the internet through tailscale0.
set -euo pipefail

EXIT_NODE="${2:-${TS_EXIT_NODE:-}}"

# Mullvad nodes in a tailnet are named <country>-<city>-wg-<n>.mullvad.ts.net.
is_mullvad() { [[ "${1%.}" == *.mullvad.ts.net ]]; }
TS_MARK=0x80000/0xff0000

uplink() { ip -o route show default | awk '{print $5; exit}'; }

kill_switch() {
    local dev host
    dev=$(uplink)
    host=$(getent ahostsv4 host.docker.internal | awk '{print $1; exit}')
    [[ -n "$dev" ]] || { echo "vpn: no default route, nothing to guard"; return 0; }
    for ipt in iptables ip6tables; do
        sudo "$ipt" -N VPN_GUARD 2>/dev/null || sudo "$ipt" -F VPN_GUARD
        # No plaintext DNS or DoT on the uplink, even from tailscaled: lookups go through the tunnel.
        for proto in udp tcp; do
            sudo "$ipt" -A VPN_GUARD -o "$dev" -p "$proto" -m multiport --dports 53,853 -j REJECT
        done
        sudo "$ipt" -A VPN_GUARD -o "$dev" -m mark --mark "$TS_MARK" -j RETURN
        # Ollama on the Docker host (never the LAN): only its port, only on the host's address.
        if [[ "$ipt" == iptables && -n "$host" ]]; then
            sudo "$ipt" -A VPN_GUARD -o "$dev" -d "$host" -p tcp --dport 11434 -j RETURN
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

# Start tailscaled if it is not running (state persists in the /var/lib/tailscale volume).
ensure_tailscaled() {
    tailscale status >/dev/null 2>&1 && return 0
    [[ -c /dev/net/tun ]] || { sudo mkdir -p /dev/net && sudo mknod /dev/net/tun c 10 200; }
    # shellcheck disable=SC2024  # the log is meant to be readable by the user
    sudo env TS_DEBUG_FIREWALL_MODE=auto setsid /usr/local/sbin/tailscaled \
        --state=/var/lib/tailscale/tailscaled.state >/tmp/tailscaled.log 2>&1 < /dev/null &
    for _ in $(seq 1 50); do
        [[ -S /var/run/tailscale/tailscaled.sock ]] && return 0
        sleep 0.2
    done
    echo "vpn: tailscaled did not start; see /tmp/tailscaled.log" >&2
    return 1
}

# Pick a Mullvad exit node: the one asked for, else the one already in use, else Tailscale's
# suggestion, else the first Mullvad node offered. Anything that is not Mullvad is refused.
pick_exit_node() {
    if [[ -n "$EXIT_NODE" ]]; then
        echo "$EXIT_NODE"
        return
    fi
    local json node
    json=$(tailscale status --json)
    node=$(jq -r '.Peer[] | select(.ExitNode) | .DNSName' <<<"$json" | head -n1)
    is_mullvad "$node" && { echo "${node%.}"; return; }
    node=$(tailscale exit-node suggest 2>/dev/null | sed -n 's/^Suggested exit node: *\([^ ]*\).*/\1/p')
    is_mullvad "$node" && { echo "${node%.}"; return; }
    jq -r '.Peer[] | select(.ExitNodeOption) | .DNSName | rtrimstr(".")' <<<"$json" \
        | grep -m1 '\.mullvad\.ts\.net$' || true
}

# Log in (with TS_AUTH_KEY from .env when present), pin an exit node, block all inbound
# tailnet connections. Called on every container start, so the tunnel is up from the start.
connect() {
    ensure_tailscaled || return 1
    if ! logged_in; then
        if [[ -n "${TS_AUTH_KEY:-}" ]]; then
            sudo tailscale up --auth-key="$TS_AUTH_KEY" --shields-up --accept-dns=true
        else
            sudo tailscale up --shields-up --accept-dns=true
        fi
    fi
    # The Tailscale feature may already have logged in at boot with its own flags: lock down now.
    sudo tailscale set --shields-up --accept-dns=true --accept-routes=false
    if [[ -n "$EXIT_NODE" ]] && ! is_mullvad "$EXIT_NODE"; then
        echo "vpn: TS_EXIT_NODE=$EXIT_NODE is not a Mullvad node (*.mullvad.ts.net); refusing it, staying offline." >&2
        return 1
    fi
    local node=""
    for _ in $(seq 1 15); do
        node=$(pick_exit_node) && [[ -n "$node" ]] && break
        sleep 2
    done
    if [[ -z "$node" ]]; then
        echo "vpn: Tailscale key found, but the tailnet offers no Mullvad exit node: staying offline." >&2
        echo "     This node has no Mullvad access. Ephemeral nodes need a nodeAttrs \"mullvad\" rule in the" >&2
        echo "     tailnet policy file (see README), or empty TS_AUTH_KEY in .env and rebuild to run without VPN." >&2
        return 1
    fi
    sudo tailscale set --shields-up --accept-dns=true \
        --exit-node="$node" --exit-node-allow-lan-access=false
    # The exit node routes everything into the tunnel, including the Docker host. Keep the host
    # (Ollama) on the normal route; the kill switch still allows only its port 11434.
    local hostip
    hostip=$(getent ahostsv4 host.docker.internal | awk '{print $1; exit}')
    if [[ -n "$hostip" ]] && ! ip rule show | grep -q "to $hostip lookup main"; then
        sudo ip rule add to "$hostip/32" lookup main priority 2500
    fi
    echo "vpn: all traffic now exits through Mullvad node $node"
}

if [[ "${1:-status}" == up ]] || [[ -n "${TS_AUTH_KEY:-}" ]]; then
    if ! command -v tailscale >/dev/null; then
        echo "vpn: Tailscale is not installed (its download was blocked when the image was built)." >&2
        if [[ "${1:-status}" != status ]]; then
            kill_switch
            echo "vpn: TS_AUTH_KEY is set, so the container stays offline. Empty TS_AUTH_KEY in" >&2
            echo "     .devcontainer/.env and rebuild for normal networking." >&2
        fi
        exit 1
    fi
fi

case "${1:-status}" in
    start)
        if [[ -z "${TS_AUTH_KEY:-}" ]]; then
            echo "vpn: no TS_AUTH_KEY in .devcontainer/.env: normal mode (no VPN, no kill switch)"
            exit 0
        fi
        kill_switch
        connect || true
        ;;
    up)
        kill_switch
        connect
        ;;
    status)
        if [[ -z "${TS_AUTH_KEY:-}" ]] && ! sudo iptables -S VPN_GUARD >/dev/null 2>&1; then
            echo "vpn: normal mode (no VPN, no kill switch)"
        else
            echo "vpn: private mode (Mullvad required, kill switch on)"
            tailscale status || true
        fi
        curl -fsS --max-time 10 https://am.i.mullvad.net/json | jq '{ip, country, mullvad_exit_ip}' \
            || echo "vpn: no internet (expected in private mode while no Mullvad node is connected)"
        ;;
    *)
        echo "usage: vpn start|up|status" >&2
        exit 2
        ;;
esac
