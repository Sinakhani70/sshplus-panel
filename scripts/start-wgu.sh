#!/bin/bash
# WireGuard server for end users (panel tab "WireGuard"): interface ckwg0, own subnet, NAT out of the main interface.
# Does not touch SSH, Dropbear, UDPGW or the tunnel routing.
. /etc/SSHPlus/wgu.env
: "${WGU_PORT:=51822}" "${WGU_MTU:=1280}" "${WGU_NET:=10.78.0.0/24}"
DEV=ckwg0; ADDR="${WGU_NET%.0/24}.1/24"
command -v wg >/dev/null 2>&1 || { echo "SSHPLUS-WGU: the wg command is missing (panel: WireGuard > Install)"; exit 1; }
[ -s /etc/SSHPlus/wgu0.conf ] || { echo "SSHPLUS-WGU: /etc/SSHPlus/wgu0.conf is missing"; exit 1; }
rules() {   # $1 = -A / -D ; the same rules are removed again on stop
  iptables -t nat "$1" POSTROUTING -s "$WGU_NET" ! -o "$DEV" -j MASQUERADE
  # clients cannot reach each other, and cannot open new connections to this server itself (panel, SSH): only the internet through it
  if [ "$1" = "-A" ]; then
    iptables -I FORWARD -i "$DEV" -o "$DEV" -j DROP
    iptables -I INPUT -i "$DEV" -m conntrack --ctstate NEW -j DROP
  else
    iptables -D FORWARD -i "$DEV" -o "$DEV" -j DROP
    iptables -D INPUT -i "$DEV" -m conntrack --ctstate NEW -j DROP
  fi
  iptables "$1" FORWARD -i "$DEV" -j ACCEPT
  iptables "$1" FORWARD -o "$DEV" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
  iptables -t mangle "$1" FORWARD -i "$DEV" -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
}
cleanup() { rules -D 2>/dev/null; rules -D 2>/dev/null; ip link del "$DEV" 2>/dev/null; }
trap 'cleanup; exit 0' TERM INT
cleanup
if ip link add "$DEV" type wireguard 2>/dev/null; then :
elif command -v wireguard-go >/dev/null 2>&1; then wireguard-go "$DEV" >/dev/null 2>&1; sleep 1
else echo "SSHPLUS-WGU: no WireGuard support here (kernel module or wireguard-go)"; exit 1; fi
ip link show "$DEV" >/dev/null 2>&1 || { echo "SSHPLUS-WGU: could not create the interface $DEV"; exit 1; }
wg setconf "$DEV" /etc/SSHPlus/wgu0.conf || { echo "SSHPLUS-WGU: wg setconf failed"; cleanup; exit 1; }
ip addr add "$ADDR" dev "$DEV" && ip link set "$DEV" mtu "$WGU_MTU" up || { echo "SSHPLUS-WGU: could not bring $DEV up"; cleanup; exit 1; }
sysctl -qw net.ipv4.ip_forward=1
rules -A
echo "SSHPLUS-WGU: up on UDP $WGU_PORT, subnet $WGU_NET"
while ip link show "$DEV" >/dev/null 2>&1; do sleep 10 & wait $!; done
echo "SSHPLUS-WGU: the interface vanished"; cleanup; exit 1
