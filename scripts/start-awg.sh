#!/bin/bash
# AmneziaWG server for end users (panel tab "AmneziaWG"): interface awg0, own subnet, NAT out of the main interface.
# Does not touch SSH, Dropbear, UDPGW or the tunnel routing.
. /etc/SSHPlus/awg.env
: "${AWG_PORT:=51821}" "${AWG_MTU:=1280}" "${AWG_NET:=10.77.0.0/24}"
DEV=awg0; ADDR="${AWG_NET%.0/24}.1/24"
command -v awg >/dev/null 2>&1 || { echo "SSHPLUS-AWG: the awg command is missing (panel: AmneziaWG > Install)"; exit 1; }
[ -s /etc/SSHPlus/awg0.conf ] || { echo "SSHPLUS-AWG: /etc/SSHPlus/awg0.conf is missing"; exit 1; }
rules() {   # $1 = -A / -D ; the same rules are removed again on stop
  iptables -t nat "$1" POSTROUTING -s "$AWG_NET" ! -o "$DEV" -j MASQUERADE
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
if ip link add "$DEV" type amneziawg 2>/dev/null; then :
elif command -v amneziawg-go >/dev/null 2>&1; then amneziawg-go "$DEV" >/dev/null 2>&1; sleep 1
else echo "SSHPLUS-AWG: no AmneziaWG support here (kernel module or amneziawg-go)"; exit 1; fi
ip link show "$DEV" >/dev/null 2>&1 || { echo "SSHPLUS-AWG: could not create the interface $DEV"; exit 1; }
awg setconf "$DEV" /etc/SSHPlus/awg0.conf || { echo "SSHPLUS-AWG: awg setconf failed (bad parameters?)"; cleanup; exit 1; }
ip addr add "$ADDR" dev "$DEV" && ip link set "$DEV" mtu "$AWG_MTU" up || { echo "SSHPLUS-AWG: could not bring $DEV up"; cleanup; exit 1; }
sysctl -qw net.ipv4.ip_forward=1
rules -A
echo "SSHPLUS-AWG: up on UDP $AWG_PORT, subnet $AWG_NET"
while ip link show "$DEV" >/dev/null 2>&1; do sleep 10 & wait $!; done
echo "SSHPLUS-AWG: the interface vanished"; cleanup; exit 1
