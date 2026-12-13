#!/usr/bin/env bash
# ==============================================================================
#  SSH Plus Panel v1.9.27  -  OpenSSH + Dropbear (6 ports) + BadVPN UDPGW + BBR
#                            + Tunnel (SSH tun to an exit server, one-click)
#                            + SSH over TLS (stunnel, domain + Let's Encrypt from the panel)
#  Target: Ubuntu 22.04 / 24.04 (fresh server), run as root.
#
#  Usage:
#     bash install.sh
#  or:
#     bash <(curl -Ls https://raw.githubusercontent.com/<USER>/<REPO>/main/install.sh)
#
#  Re-running is safe: existing users, ports and settings are kept.
#  Log: /var/log/sshplus/install.log
# ==============================================================================

export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a
VERSION="2.3.0"
LOG=/var/log/sshplus/install.log

[ "$(id -u)" = 0 ] || { echo "باید با root اجرا کنی / run as root"; exit 1; }

# ------------------------------------------------------------------------------
# Self-check: every program the VPN features use is looked up; whatever is missing is installed (command:package). Safe to re-run.
ck_prereq() {
  local table="python3:python3 git:git cmake:cmake make:build-essential gcc:build-essential curl:curl openssl:openssl unzip:unzip tar:tar
    sshd:openssh-server ssh:openssh-client ssh-keygen:openssh-client sshpass:sshpass dropbear:dropbear-bin dropbearkey:dropbear-bin
    ip:iproute2 ss:iproute2 tc:iproute2 iptables:iptables ip6tables:iptables conntrack:conntrack ping:iputils-ping
    pkill:procps sysctl:procps fuser:psmisc modprobe:kmod modinfo:kmod useradd:passwd usermod:passwd chpasswd:passwd
    wg:wireguard-tools tcpdump:tcpdump"
  local miss=() e cmdn pkg
  for e in $table; do cmdn=${e%%:*}; pkg=${e##*:}; command -v "$cmdn" >/dev/null 2>&1 || miss+=("$pkg"); done
  python3 -c 'import cryptography' >/dev/null 2>&1 || miss+=(python3-cryptography)
  python3 -c 'import qrcode' >/dev/null 2>&1 || miss+=(python3-qrcode)
  if [ ${#miss[@]} -gt 0 ]; then
    local uniq; uniq=$(printf '%s\n' "${miss[@]}" | sort -u | tr '\n' ' ')
    echo ">>> missing, installing: $uniq"
    apt-get install -y $uniq >>$LOG 2>&1 || { apt-get update -y >>$LOG 2>&1; for p in $uniq; do apt-get install -y "$p" >>$LOG 2>&1 || echo "WARN: $p نصب نشد / could not be installed (لاگ: $LOG)"; done; }
  else echo ">>> prerequisites: all present"; fi
  # kernel side (not installable by apt): tun for tunnels, conntrack for NAT, wireguard for the WireGuard tunnel
  modprobe tun 2>/dev/null; modprobe nf_conntrack 2>/dev/null; modprobe wireguard 2>/dev/null
  [ -c /dev/net/tun ] || echo "WARN: /dev/net/tun missing: SSH tunnel / WireGuard / AmneziaWG cannot work until the provider enables TUN"
  [ -e /proc/sys/net/netfilter/nf_conntrack_max ] || echo "WARN: no conntrack in this kernel: NAT and the tunnel routing may not work"
  lsmod 2>/dev/null | grep -q '^wireguard' || modinfo wireguard >/dev/null 2>&1 || echo "NOTE: no WireGuard kernel module (the WireGuard tunnel type will not be offered)"
  return 0
}

# ------------------------------------------------------------------------------
step1() {
echo ">>> SSH Plus Panel v$VERSION"
echo ">>> [1/4] Base system, BBR, BadVPN"
# Everything the panel owns lives in /etc/CK.VPN (panel code in panel/, settings, accounts and keys in data/). The old paths stay as symlinks,
# so services, scripts and existing servers keep working; an older install is moved in place (same disk: an instant rename).
CKHOME=/etc/CK.VPN
mkdir -p "$CKHOME"; chmod 755 "$CKHOME"
for pair in /opt/sshplus-panel:panel /etc/SSHPlus:data; do
  old=${pair%%:*}; new=$CKHOME/${pair##*:}
  if [ -L "$old" ]; then mkdir -p "$new"
  elif [ -d "$old" ]; then
    if [ -e "$new" ]; then cp -a "$old/." "$new/" && mv "$old" "$old.moved-$(date +%s)"; else mv "$old" "$new"; fi
    ln -s "$new" "$old"
  else mkdir -p "$new"; ln -s "$new" "$old"; fi
done
# Telemt (MTProto) keeps its config here; /etc/telemt stays as a symlink (it must be readable by the service user, so it is not inside data/)
if [ ! -L /etc/telemt ]; then
  if [ -d /etc/telemt ] && [ ! -e "$CKHOME/telemt" ]; then mv /etc/telemt "$CKHOME/telemt"; ln -s "$CKHOME/telemt" /etc/telemt; fi
fi
cat > "$CKHOME/README.txt" <<'RDM'
CK.VPN panel
  panel/   panel code (app.py, index.html, ui.js)          also reachable as /opt/sshplus-panel
  data/    settings, accounts, keys, bundles, shells files  also reachable as /etc/SSHPlus
           users.db (SSH account list; /root/users.db is a symlink to it)
  telemt/  MTProto (Telemt) config                          also reachable as /etc/telemt
Back up the panel from its Settings tab (encrypted) or copy data/ . Logs: /var/log/sshplus
RDM
mkdir -p /opt/sshplus-panel /etc/SSHPlus /etc/dropbear /var/log/sshplus
echo "== install $(date)" >> $LOG

# a half-finished dpkg (an interrupted upgrade, a reboot in the middle of one) makes every later apt call fail: repair it first,
# and let apt wait for another apt/dpkg process (unattended-upgrades on a fresh VPS) instead of failing at once
mkdir -p /etc/apt/apt.conf.d; echo 'DPkg::Lock::Timeout "300";' > /etc/apt/apt.conf.d/99-ckvpn-lock
dpkg --configure -a >>$LOG 2>&1 || echo "WARN: dpkg --configure -a ناموفق بود (لاگ: $LOG)"
# 1) package index update (prerequisite)  2) curl  3) everything else
apt-get update -y >>$LOG 2>&1 || echo "WARN: apt-get update ناموفق بود (لاگ: $LOG)"
apt-get install -y curl >>$LOG 2>&1
apt-get install -y python3 git cmake build-essential dropbear-bin openssh-server openssh-client sshpass openssl python3-cryptography python3-qrcode iptables iproute2 psmisc procps kmod >>$LOG 2>&1
# SSH over TLS front. Optional here: the panel installs it on demand when TLS is switched on. Its own generic service is not used.
apt-get install -y stunnel4 >>$LOG 2>&1 || echo "WARN: stunnel4 نصب نشد؛ هنگام روشن‌کردن TLS از پنل نصب می‌شود"
systemctl disable --now stunnel4 >/dev/null 2>&1 || true
# WireGuard tunnel type (fast, UDP): the tools are small; the panel installs them on demand if this fails
apt-get install -y wireguard-tools >>$LOG 2>&1 || echo "WARN: wireguard-tools نصب نشد؛ هنگام انتخاب WireGuard از پنل نصب می‌شود"
ck_prereq
for c in python3 dropbear dropbearkey cmake git sshpass ssh-keygen ip iptables openssl; do
  command -v $c >/dev/null || { echo "FAILED: $c نصب نشد. لاگ: $LOG"; exit 1; }
done

# cleanup of old TLS / WebSocket stack
for s in sshplus-tls sshplus-ws haproxy; do
  systemctl disable --now $s >/dev/null 2>&1 || true
  rm -f /etc/systemd/system/$s.service
done
rm -f /usr/local/bin/start-sshplus-tls.sh /usr/local/bin/sshplus-ws.py /usr/local/bin/sshplus-cert.sh
pkill -f /usr/local/bin/sshplus-ws.py 2>/dev/null || true
systemctl disable --now dropbear >/dev/null 2>&1 || true
for s in sshplus-stunnel sshplus-dropbear-s sshplus-dropbear-ts sshplus-dropbear sshplus-dropbear-t badvpn badvpn-t sshplus-panel; do systemctl stop $s >/dev/null 2>&1 || true; done

# kernel tuning
cat > /etc/sysctl.d/98-sshplus.conf <<'EOF'
net.ipv4.ip_forward=1
net.ipv4.tcp_slow_start_after_idle=0
net.ipv4.tcp_mtu_probing=1
# latency: less unsent data queued in the sockets of the proxies, TCP Fast Open, bigger UDP buffers (QUIC / WireGuard / Snell bursts are not dropped)
net.ipv4.tcp_notsent_lowat=131072
net.ipv4.tcp_fastopen=3
net.core.rmem_max=16777216
net.core.wmem_max=16777216
EOF

# BBR (not re-enabled if it was turned off from the panel)
if [ ! -f /etc/sysctl.d/99-sshplus-bbr.conf ]; then
  modprobe tcp_bbr 2>>$LOG || true
  if grep -qw bbr /proc/sys/net/ipv4/tcp_available_congestion_control; then
    echo tcp_bbr > /etc/modules-load.d/sshplus-bbr.conf
    printf 'net.core.default_qdisc=fq\nnet.ipv4.tcp_congestion_control=bbr\n' > /etc/sysctl.d/99-sshplus-bbr.conf
  else
    echo "WARN: این کرنل BBR ندارد"
  fi
fi
sysctl --system >>$LOG 2>&1

# tunnel shell
cat > /usr/local/bin/sshplus-shell <<'EOF'
#!/bin/bash
trap '' INT QUIT TSTP
trap 'kill $! 2>/dev/null; exit 0' HUP TERM
[ -t 1 ] && echo "=== SSH Plus Tunnel Connected ==="
while true; do sleep 3600 & wait $!; done
EOF
chmod 755 /usr/local/bin/sshplus-shell
# tunnel accounts use their own shell (same behaviour); the shell tells which Dropbear instance accepts the account
# account = type (direct/tunnel) x connection (both/normal/tls): -t tunnel, -n normal only, -s TLS only, -tn / -ts the tunnel variants,
# -g game account (direct only, its own Dropbear instance and port), -a all in one (normal + TLS + game port, direct only)
ALLSH="sshplus-shell sshplus-shell-t sshplus-shell-n sshplus-shell-tn sshplus-shell-s sshplus-shell-ts sshplus-shell-g sshplus-shell-a"
for s in $ALLSH; do
  [ "$s" = sshplus-shell ] || install -m 755 /usr/local/bin/sshplus-shell /usr/local/bin/$s
  grep -qxF "/usr/local/bin/$s" /etc/shells || echo "/usr/local/bin/$s" >> /etc/shells
done
# per-instance /etc/shells (bind-mounted into each Dropbear service): an instance only accepts the account shells it serves
shells_file() { local kind=$1; shift; { grep -vxF -f <(printf '/usr/local/bin/%s\n' $ALLSH) /etc/shells; printf '/usr/local/bin/%s\n' "$@"; } > /etc/SSHPlus/shells.$kind; }
shells_file direct sshplus-shell   sshplus-shell-n sshplus-shell-a      # plain ports, direct accounts
shells_file tunnel sshplus-shell-t sshplus-shell-tn     # plain ports, tunnel accounts
shells_file tlsd   sshplus-shell   sshplus-shell-s sshplus-shell-a      # TLS back end, direct accounts
shells_file tlst   sshplus-shell-t sshplus-shell-ts     # TLS back end, tunnel accounts
shells_file game   sshplus-shell-g sshplus-shell-a                    # game instance: game accounts only

# quick admin password change from terminal
cat > /usr/local/bin/sshplus-pass <<'EOF'
#!/bin/bash
python3 - "${1:-admin}" "${2:-admin}" <<'PY'
import json,os,sys
p="/etc/SSHPlus/panel.json"
d=json.load(open(p)) if os.path.exists(p) else {"port":2053}
d["username"]=sys.argv[1].strip(); d["password"]=sys.argv[2].strip()
json.dump(d,open(p,"w")); print("Admin Updated ->",d["username"],d["password"])
PY
systemctl restart sshplus-panel 2>/dev/null || true
EOF
chmod 755 /usr/local/bin/sshplus-pass

# build BadVPN (UDPGW)
if [ ! -x /usr/local/bin/badvpn-udpgw ]; then
  rm -rf /usr/local/src/badvpn
  git clone --depth 1 https://github.com/ambrop72/badvpn.git /usr/local/src/badvpn >>$LOG 2>&1
  mkdir -p /usr/local/src/badvpn/build && cd /usr/local/src/badvpn/build || { echo "FAILED: BadVPN source missing. لاگ: $LOG"; exit 1; }
  cmake .. -DBUILD_NOTHING_BY_DEFAULT=1 -DBUILD_UDPGW=1 -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_C_FLAGS="-O2 -fcommon -Wno-error" >>$LOG 2>&1
  make -j"$(nproc)" >>$LOG 2>&1
  install -m 755 udpgw/badvpn-udpgw /usr/local/bin/badvpn-udpgw 2>>$LOG
  cd /root || true
fi
[ -x /usr/local/bin/badvpn-udpgw ] || { echo "FAILED: کامپایل BadVPN. لاگ: $LOG"; exit 1; }

# config files (existing ones are kept)
[ -f /etc/SSHPlus/panel.json ] || echo '{"port":2053,"username":"admin","password":"admin","bind":"0.0.0.0"}' > /etc/SSHPlus/panel.json
[ -f /etc/SSHPlus/badvpn.conf ] || printf "UDP_PORT=7300\nBIND_ADDR=127.0.0.1\nUDP_MTU=1500\nMAX_CLIENTS=1000\nMAX_CONN=64\nSEND_BUFFER=65536\nMSS_CLAMP=1\n" > /etc/SSHPlus/badvpn.conf
# UDPGW: the old default UDP_MTU=1200 resets the whole UDPGW session when a client sends a bigger datagram (games send up to ~1472 bytes): raise exactly that old default
grep -qx 'UDP_MTU=1200' /etc/SSHPlus/badvpn.conf 2>/dev/null && sed -i 's/^UDP_MTU=1200$/UDP_MTU=1500/' /etc/SSHPlus/badvpn.conf
[ -f /etc/SSHPlus/meta.json ] || echo '{}' > /etc/SSHPlus/meta.json
# users.db moved from /root into the data folder (the old path stays as a symlink)
[ -e /etc/SSHPlus/users.db ] || { if [ -f /root/users.db ] && [ ! -L /root/users.db ]; then mv /root/users.db /etc/SSHPlus/users.db; else : > /etc/SSHPlus/users.db; fi; }
[ -L /root/users.db ] || ln -s /etc/SSHPlus/users.db /root/users.db
touch /etc/SSHPlus/users.db

# ports.json: create or top-up to 6 Dropbear ports (SSH ports such as 9011 stay reserved)
# + "tdb": Dropbear ports reserved for tunnel accounts
python3 - <<'PY'
import json,os,re,subprocess
p="/etc/SSHPlus/ports.json"
d=json.load(open(p)) if os.path.exists(p) else {}
s1=int(d.get("ssh",22) or 22); s2=int(d.get("ssh2",2222) or 0)
res={22,s1,s2,2053,7300}
try:
    o=subprocess.run(["sshd","-T"],capture_output=True,text=True,timeout=10).stdout
    for l in o.splitlines():
        if l.startswith("port "): res.add(int(l.split()[1]))
except Exception: pass
try:                                   # ports taken by OTHER programs (nginx, x-ui, ...) are not usable for Dropbear
    o=subprocess.run(["ss","-ltnpH"],capture_output=True,text=True,timeout=10).stdout
    for l in o.splitlines():
        f=l.split(); m=re.search(r":(\d+)$",f[3]) if len(f)>=4 else None
        if m and not set(re.findall(r'\("([^"]+)"',l))<={"dropbear","sshd"}: res.add(int(m.group(1)))
except Exception: pass
old_t=[]
for x in d.get("tdb",[]):
    try: v=int(x)
    except Exception: continue
    if 0<v<65536 and v not in res and v not in old_t: old_t.append(v)
db=[]
for x in list(d.get("db",[]))+[442,444,8085,8443,10443,9443,8880,2083]:
    try: v=int(x)
    except Exception: continue
    if 0<v<65536 and v not in res and v not in old_t and v not in db: db.append(v)
db=db[:6]
tdb=old_t[:4]
for v in (2087,2096,4443,8444,2095):
    if len(tdb)>=2: break
    if v not in res and v not in db and v not in tdb: tdb.append(v)
old_g=[]                               # game instance: keep its ports, otherwise pick one free port
for x in d.get("gdb",[]):
    try: v=int(x)
    except Exception: continue
    if 0<v<65536 and v not in res and v not in db and v not in tdb and v not in old_g: old_g.append(v)
gdb=old_g[:2]
for v in (4455,4466,8099,9099,7788):
    if gdb: break
    if v not in res and v not in db and v not in tdb: gdb.append(v)
json.dump({"ssh":s1,"ssh2":s2,"db":db,"tdb":tdb,"gdb":gdb},open(p,"w"))
print("Dropbear ports:",db,"| Tunnel Dropbear ports:",tdb,"| Game Dropbear ports:",gdb)
PY
chmod 600 /etc/SSHPlus/panel.json /etc/SSHPlus/meta.json /etc/SSHPlus/users.db
echo "=== STEP 1 OK ==="
}

# ------------------------------------------------------------------------------
step2() {
echo ">>> [2/4] OpenSSH, Dropbear, BadVPN services"
mkdir -p /etc/ssh/sshd_config.d
F=/etc/ssh/sshd_config.d/00-sshplus.conf
PORTS=$(grep -hE '^Port ' $F 2>/dev/null | sort -u)
[ -n "$PORTS" ] || PORTS=$'Port 22\nPort 2222'
cp -a $F /root/00-sshplus.conf.bak 2>/dev/null || true
{
echo "$PORTS"
cat <<'EOF'
PasswordAuthentication yes
PermitRootLogin yes
UsePAM yes
AllowTcpForwarding yes
AllowStreamLocalForwarding yes
AllowAgentForwarding no
GatewayPorts no
PermitTunnel yes
TCPKeepAlive yes
ClientAliveInterval 30
ClientAliveCountMax 10
MaxSessions 100
MaxStartups 100:30:200
EOF
} > $F
if ! sshd -t 2>>$LOG; then
  echo "کانفیگ sshd خطا دارد؛ برگشت به بکاپ"
  [ -f /root/00-sshplus.conf.bak ] && cp /root/00-sshplus.conf.bak $F || rm -f $F
  exit 1
fi
systemctl stop ssh.socket 2>/dev/null || true
systemctl disable ssh.socket 2>/dev/null || true
systemctl enable ssh.service >/dev/null 2>&1 || true
# sshd also serves ports the panel does not manage (e.g. a main SSH port): reload it only when its configuration really changed
if [ -f /root/00-sshplus.conf.bak ] && cmp -s $F /root/00-sshplus.conf.bak && systemctl is-active --quiet ssh; then
  echo "sshd configuration unchanged: no reload"
else
  systemctl reload ssh.service 2>/dev/null || systemctl reload sshd.service 2>/dev/null || systemctl restart ssh.service 2>/dev/null || systemctl restart sshd.service 2>/dev/null || true
fi
if ! systemctl is-active --quiet ssh; then
  echo "WARN: ssh بالا نیامد؛ فعال‌سازی socket"
  systemctl enable --now ssh.socket 2>/dev/null || true
fi

# Dropbear: "direct" instance (ports.json "db", up to 6) and "tunnel" instance (ports.json "tdb")
cat > /usr/local/bin/start-dropbear.sh <<'EOF'
#!/bin/bash
# usage: start-dropbear.sh direct|tunnel|game|tlsd|tlst
#   direct / tunnel : public ports from ports.json ("db" / "tdb")
#   game            : the game accounts' own instance, ports.json "gdb" (up to 2 ports)
#   tlsd   / tlst   : TLS back ends, bound to 127.0.0.1 only (stunnel is the public TLS front, tls.json "bd" / "bt").
#                     TLS_BACKENDS (6) Dropbear processes on consecutive ports: Dropbear refuses more than 5 unauthenticated
#                     connections per source IP and every TLS client reaches it from 127.0.0.1, so stunnel spreads them round-robin.
MODE="${1:-direct}"
mkdir -p /etc/dropbear
for t in rsa ecdsa ed25519; do
  f="/etc/dropbear/dropbear_${t}_host_key"
  [ -s "$f" ] || dropbearkey -t "$t" -f "$f" >/dev/null 2>&1
done
P=$(python3 - "$MODE" <<'PY'
import json,sys
mode=sys.argv[1]
if mode in ("tlsd","tlst"):
    key,dflt="bd" if mode=="tlsd" else "bt",40100 if mode=="tlsd" else 40120
    try: v=int(json.load(open("/etc/SSHPlus/tls.json")).get(key,dflt))
    except Exception: v=dflt
    print(v if 0<v<65500 else dflt)
    sys.exit(0)
key={"tunnel":"tdb","game":"gdb"}.get(mode,"db")
dflt={"tunnel":"-p 2087","game":"-p 4455"}.get(mode,"-p 442 -p 444")
try:
    d=json.load(open("/etc/SSHPlus/ports.json")); out=[]
    for x in d.get(key,[]):
        try: v=int(x)
        except Exception: continue
        if 0<v<65536 and v not in (22,2053) and v not in out: out.append(v)
    print(" ".join("-p %d"%p for p in out[:2 if mode=="game" else 6]) or dflt)
except Exception:
    print(dflt)
PY
)
DB=(/usr/sbin/dropbear -F -E -w -K 30
  -r /etc/dropbear/dropbear_rsa_host_key
  -r /etc/dropbear/dropbear_ecdsa_host_key
  -r /etc/dropbear/dropbear_ed25519_host_key)
case "$MODE" in
  tlsd|tlst)
    TLS_BACKENDS=6
    for i in $(seq 0 $((TLS_BACKENDS-1))); do "${DB[@]}" -p 127.0.0.1:$((P+i)) & done
    trap 'kill $(jobs -p) 2>/dev/null; exit 0' TERM INT
    wait -n                                   # one of them died: stop the rest, systemd restarts the unit
    # shellcheck disable=SC2046
    kill $(jobs -p) 2>/dev/null; exit 1 ;;
  *) exec "${DB[@]}" $P ;;
esac
EOF
chmod 755 /usr/local/bin/start-dropbear.sh

# ---- Tunnel: network helper (policy routing, fail-closed) ----
# Tunnel accounts are routed into routing table 100:
#   * OpenSSH accounts  -> "ip rule uidrange" (forwarding runs as the user)
#   * Tunnel Dropbear   -> cgroup mark (Dropbear forwards as root, so uid cannot be used)
# Table 100 always holds an "unreachable" default: if the tunnel is down, tunnel
# accounts get NO connectivity instead of silently leaking out of this server.
cat > /usr/local/bin/sshplus-tunnel-net <<'EOF'
#!/bin/bash
# usage: sshplus-tunnel-net boot|base|mark|up|down|sync|clean
# IPv4: tunnel accounts are routed into the tunnel. IPv6: tunnel accounts get an "unreachable" route
# (the tunnel is IPv4-only), so they can never leave through this server's own IPv6 address.
# UDPGW: tunnel accounts that connect to 127.0.0.1:UDP_PORT are transparently redirected to a second
# badvpn instance (UDP_PORT+1) that itself runs in the tunnel routing path.
TBL=100; MARK=0x64; PRIO_MARK=90; PRIO_SRC=91; PRIO_UID=100; PRIO_AWG=95
TUN_USER=sshplus-tun; AWG_LIST=/etc/SSHPlus/awg-tun.list      # Snell tunnel accounts run as TUN_USER; AmneziaWG tunnel peers are listed in AWG_LIST
CG_DBS="system.slice/sshplus-dropbear-t.service system.slice/sshplus-dropbear-ts.service"      # tunnel Dropbear: normal + TLS back end
CGS="$CG_DBS system.slice/badvpn-t.service"
UDP_PORT=7300
[ -f /etc/SSHPlus/badvpn.conf ] && . /etc/SSHPlus/badvpn.conf
TUDP=$((UDP_PORT+1))
TUN_DEV=tun99; TUN_LOCAL=10.99.0.1; CTZ=100
[ -f /etc/SSHPlus/tunnel.conf ] && . /etc/SSHPlus/tunnel.conf
V6=0; [ -s /proc/net/if_inet6 ] && command -v ip6tables >/dev/null 2>&1 && V6=1
ipt() { local t=$1 c=$2; shift 2; iptables -t "$t" -C "$c" "$@" 2>/dev/null || iptables -t "$t" -A "$c" "$@"; }
ipt6() { local t=$1 c=$2; shift 2; ip6tables -t "$t" -C "$c" "$@" 2>/dev/null || ip6tables -t "$t" -A "$c" "$@"; }
cgdir() { local b; for b in /sys/fs/cgroup /sys/fs/cgroup/unified; do [ -d "$b/$1" ] && return 0; done; return 1; }

base() {
  ip route replace unreachable default table $TBL metric 9999
  ip rule show | grep -q "fwmark $MARK lookup $TBL" || ip rule add fwmark $MARK lookup $TBL priority $PRIO_MARK
  ip rule show | grep -q "from $TUN_LOCAL lookup $TBL" || ip rule add from $TUN_LOCAL lookup $TBL priority $PRIO_SRC
  iptables -t mangle -N SSHPLUS_TUN 2>/dev/null
  ipt mangle OUTPUT -j SSHPLUS_TUN
  iptables -t nat -N SSHPLUS_UDPGW_U 2>/dev/null; iptables -t nat -N SSHPLUS_UDPGW_C 2>/dev/null
  ipt nat OUTPUT -j SSHPLUS_UDPGW_U
  ipt nat OUTPUT -j SSHPLUS_UDPGW_C
  ipt nat POSTROUTING -o "$TUN_DEV" -j MASQUERADE
  # the tunnel UDPGW gets its own conntrack zone: the kernel keeps the source address chosen before the policy re-route, so a tunnel flow
  # with the same 5-tuple as a live direct flow would match the direct flow's NAT-less conntrack entry, skip the MASQUERADE and leave
  # the tunnel with this server's own source address (datagram lost at the exit server). Best effort: without xt_CT nothing changes.
  iptables -t raw -N SSHPLUS_CTZ 2>/dev/null; ipt raw OUTPUT -j SSHPLUS_CTZ 2>/dev/null
  if [ "$V6" = 1 ]; then
    ip -6 route replace unreachable default table $TBL metric 9999
    ip -6 rule show | grep -q "fwmark $MARK lookup $TBL" || ip -6 rule add fwmark $MARK lookup $TBL priority $PRIO_MARK
    ip6tables -t mangle -N SSHPLUS_TUN 2>/dev/null
    ipt6 mangle OUTPUT -j SSHPLUS_TUN
  fi
}
mark() {
  # a cgroup match is bound to the cgroup that exists NOW: re-apply it whenever a tunnel service (re)starts
  iptables -t mangle -N SSHPLUS_TUN 2>/dev/null; iptables -t mangle -F SSHPLUS_TUN
  iptables -t nat -N SSHPLUS_UDPGW_C 2>/dev/null; iptables -t nat -F SSHPLUS_UDPGW_C
  if [ "$V6" = 1 ]; then ip6tables -t mangle -N SSHPLUS_TUN 2>/dev/null; ip6tables -t mangle -F SSHPLUS_TUN; fi
  local cg
  iptables -t raw -N SSHPLUS_CTZ 2>/dev/null; iptables -t raw -F SSHPLUS_CTZ 2>/dev/null
  cgdir system.slice/badvpn-t.service && iptables -t raw -A SSHPLUS_CTZ -p udp -m cgroup --path system.slice/badvpn-t.service -j CT --zone-orig $CTZ 2>/dev/null
  for cg in $CGS; do
    cgdir "$cg" || continue
    iptables -t mangle -A SSHPLUS_TUN -m cgroup --path "$cg" -j MARK --set-xmark $MARK/0xffffffff || return 1
    if [ "$V6" = 1 ]; then ip6tables -t mangle -A SSHPLUS_TUN -m cgroup --path "$cg" -j MARK --set-xmark $MARK/0xffffffff || return 1; fi
  done
  # Snell tunnel accounts: only connections the service itself OPENS (conntrack NEW) are marked and the mark is kept on the connection;
  # replies to its clients (connections it accepted) stay unmarked and go back the normal way
  local tu; tu=$(id -u "$TUN_USER" 2>/dev/null)
  if [ -n "$tu" ]; then
    local T
    for T in iptables ip6tables; do
      [ "$T" = ip6tables ] && [ "$V6" != 1 ] && continue
      $T -t mangle -A SSHPLUS_TUN -m owner --uid-owner "$tu" -m conntrack --ctstate ESTABLISHED,RELATED -j CONNMARK --restore-mark --nfmask 0xffffffff --ctmask 0xffffffff || return 1
      $T -t mangle -A SSHPLUS_TUN -m owner --uid-owner "$tu" -m conntrack --ctstate NEW -j MARK --set-xmark $MARK/0xffffffff || return 1
      $T -t mangle -A SSHPLUS_TUN -m owner --uid-owner "$tu" -m conntrack --ctstate NEW -j CONNMARK --save-mark --nfmask 0xffffffff --ctmask 0xffffffff || return 1
    done
  fi
  for cg in $CG_DBS; do
    cgdir "$cg" || continue
    iptables -t nat -A SSHPLUS_UDPGW_C -p tcp -d 127.0.0.1 --dport "$UDP_PORT" -m cgroup --path "$cg" \
      -j DNAT --to-destination "127.0.0.1:$TUDP" || return 1
  done
}
up() {
  ip addr replace "$TUN_LOCAL/30" dev "$TUN_DEV"
  ip link set "$TUN_DEV" mtu "${TUN_MTU:-1400}" up
  sysctl -qw "net.ipv4.conf.$TUN_DEV.rp_filter=0" 2>/dev/null
  ip route replace default dev "$TUN_DEV" table $TBL metric 1
}
down() { ip route del default dev "$TUN_DEV" table $TBL metric 1 2>/dev/null; return 0; }
sync() {
local out uids u
out=$(python3 - "$TBL" "$PRIO_UID" "$PRIO_AWG" "$AWG_LIST" <<'PY'
import subprocess,sys
tbl,prio,pawg,awgf=sys.argv[1:5]
SH={"/usr/local/bin/sshplus-shell-"+x for x in ("t","tn","ts")}        # tunnel accounts: both / normal only / TLS only
want=set()
for l in open("/etc/passwd"):
    p=l.rstrip("\n").split(":")
    if len(p)>=7 and p[6] in SH and p[2].isdigit(): want.add(int(p[2]))
for fam in ("-4","-6"):
    r=subprocess.run(["ip",fam,"-o","rule","show"],capture_output=True,text=True)
    if r.returncode!=0: continue                      # IPv6 not available
    have={}
    for l in r.stdout.splitlines():
        t=l.replace("\t"," ").split()
        if t and t[0]==prio+":" and "uidrange" in t and "lookup" in t and t[t.index("lookup")+1]==tbl:
            x=t[t.index("uidrange")+1]; a,_,b=x.partition("-")
            if a==b and a.isdigit(): have[int(a)]=x
    for u in sorted(want-set(have)): subprocess.run(["ip",fam,"rule","add","uidrange","%d-%d"%(u,u),"lookup",tbl,"priority",prio],stdout=2)
    for u in sorted(set(have)-want): subprocess.run(["ip",fam,"rule","del","uidrange",have[u],"lookup",tbl,"priority",prio],stdout=2)
# AmneziaWG tunnel peers: everything coming from their address is looked up in the tunnel table
try: peers={l.strip() for l in open(awgf) if l.strip().replace(".","").isdigit()}
except OSError: peers=set()
r=subprocess.run(["ip","-4","-o","rule","show"],capture_output=True,text=True); have=set()
for l in r.stdout.splitlines():
    t=l.replace("\t"," ").split()
    if t and t[0]==pawg+":" and "from" in t and "lookup" in t and t[t.index("lookup")+1]==tbl: have.add(t[t.index("from")+1].split("/")[0])
for a in sorted(peers-have): subprocess.run(["ip","-4","rule","add","from",a+"/32","lookup",tbl,"priority",pawg],stdout=2)
for a in sorted(have-peers): subprocess.run(["ip","-4","rule","del","from",a+"/32","lookup",tbl,"priority",pawg],stdout=2)
print("UIDS:"+" ".join(str(u) for u in sorted(want)))
PY
)
  uids=$(printf '%s\n' "$out" | sed -n 's/^UIDS://p')
  # UDPGW for OpenSSH tunnel accounts (forwarding runs as the user)
  iptables -t nat -N SSHPLUS_UDPGW_U 2>/dev/null; iptables -t nat -F SSHPLUS_UDPGW_U
  for u in $uids; do
    iptables -t nat -A SSHPLUS_UDPGW_U -p tcp -d 127.0.0.1 --dport "$UDP_PORT" -m owner --uid-owner "$u" \
      -j DNAT --to-destination "127.0.0.1:$TUDP"
  done
}
clean() {
  for F in -4 -6; do
    while ip $F rule del priority $PRIO_UID 2>/dev/null; do :; done
    while ip $F rule del priority $PRIO_AWG 2>/dev/null; do :; done
    ip $F rule del priority $PRIO_MARK 2>/dev/null; ip $F rule del priority $PRIO_SRC 2>/dev/null
    ip $F route flush table $TBL 2>/dev/null
  done
  for T in iptables ip6tables; do
    command -v $T >/dev/null 2>&1 || continue
    $T -t mangle -D OUTPUT -j SSHPLUS_TUN 2>/dev/null; $T -t mangle -F SSHPLUS_TUN 2>/dev/null; $T -t mangle -X SSHPLUS_TUN 2>/dev/null
  done
  iptables -t raw -D OUTPUT -j SSHPLUS_CTZ 2>/dev/null; iptables -t raw -F SSHPLUS_CTZ 2>/dev/null; iptables -t raw -X SSHPLUS_CTZ 2>/dev/null
  local c
  for c in SSHPLUS_UDPGW_U SSHPLUS_UDPGW_C; do
    iptables -t nat -D OUTPUT -j $c 2>/dev/null; iptables -t nat -F $c 2>/dev/null; iptables -t nat -X $c 2>/dev/null
  done
  iptables -t nat -D POSTROUTING -o "$TUN_DEV" -j MASQUERADE 2>/dev/null
  return 0
}
case "$1" in
  boot) base; sync ;;
  base) base ;;
  mark) mark ;;
  up) up ;;
  down) down ;;
  sync) base; sync ;;
  clean) clean ;;
  *) echo "usage: $0 boot|base|mark|up|down|sync|clean"; exit 1 ;;
esac
EOF
chmod 755 /usr/local/bin/sshplus-tunnel-net

# ---- Tunnel: SSH tun link to the exit server (L3 tunnel over ssh -w) ----
cat > /usr/local/bin/start-tunnel.sh <<'EOF'
#!/bin/bash
F=/etc/SSHPlus/tunnel.conf
[ -f "$F" ] || { echo "SSHPLUS-TUNNEL: $F is missing (the tunnel was removed or its setup failed)"; exit 1; }
. "$F" || { echo "SSHPLUS-TUNNEL: $F could not be read"; exit 1; }
[ "${TUN_MODE:-ssh}" = wg ] && exec /usr/local/bin/start-wg.sh
: "${TUN_DEV:=tun99}" "${TUN_ID:=99}" "${TUN_REMOTE:=10.99.0.2}"
O=(-F /dev/null -i /etc/SSHPlus/tunnel_key -p "$TUN_PORT" -o BatchMode=yes -o StrictHostKeyChecking=yes
   -o UserKnownHostsFile=/etc/SSHPlus/tunnel_known_hosts -o GlobalKnownHostsFile=/dev/null
   -o ServerAliveInterval=10 -o ServerAliveCountMax=3 -o ExitOnForwardFailure=yes -o ConnectTimeout=15)
/usr/local/bin/sshplus-tunnel-net down
# a usable /dev/net/tun is required for "ssh -w" (not available on OpenVZ / some LXC VPS unless TUN/TAP is enabled by the provider)
if [ ! -c /dev/net/tun ]; then modprobe tun 2>/dev/null; mkdir -p /dev/net; [ -c /dev/net/tun ] || mknod /dev/net/tun c 10 200 2>/dev/null; chmod 600 /dev/net/tun 2>/dev/null; fi
python3 -c 'import os,sys
try: os.close(os.open("/dev/net/tun",os.O_RDWR))
except Exception as e:
    print("SSHPLUS-TUNNEL: this server cannot open /dev/net/tun (%s) - on OpenVZ/LXC VPS enable TUN/TAP in the provider panel"%e); sys.exit(1)' || exit 1
echo "SSHPLUS-TUNNEL: starting ssh -w to ${TUN_USER}@${TUN_HOST}:${TUN_PORT}"
ssh "${O[@]}" -N -w "${TUN_ID}:${TUN_ID}" "${TUN_USER}@${TUN_HOST}" &
SP=$!
trap 'kill $SP 2>/dev/null; exit 0' TERM INT
for i in $(seq 1 30); do
  ip link show "$TUN_DEV" >/dev/null 2>&1 && break
  kill -0 $SP 2>/dev/null || { echo "SSHPLUS-TUNNEL: ssh exited before the tunnel device came up (see the ssh message just above)"; exit 1; }
  sleep 1
done
ip link show "$TUN_DEV" >/dev/null 2>&1 || { echo "SSHPLUS-TUNNEL: tunnel device did not appear"; kill $SP; exit 1; }
/usr/local/bin/sshplus-tunnel-net up || { echo "SSHPLUS-TUNNEL: sshplus-tunnel-net up failed (ip/route error above)"; kill $SP; exit 1; }
ssh "${O[@]}" "${TUN_USER}@${TUN_HOST}" "ip addr replace ${TUN_REMOTE}/30 dev ${TUN_DEV} && ip link set ${TUN_DEV} mtu 1400 up" \
  || { echo "SSHPLUS-TUNNEL: failed to configure the remote end (tun device on the exit server)"; kill $SP; exit 1; }
wait $SP
EOF
chmod 755 /usr/local/bin/start-tunnel.sh

cat > /etc/systemd/system/sshplus-snell.service <<'EOF'
[Unit]
Description=SSH Plus Snell server (Surge proxy protocol, opt-in)
After=network-online.target
Wants=network-online.target
[Service]
Type=simple
User=nobody
Group=nogroup
ExecStart=/usr/local/bin/snell-server -c /etc/SSHPlus/snell-server.conf
Restart=on-failure
RestartSec=5
LimitNOFILE=65535
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
[Install]
WantedBy=multi-user.target
EOF

cat > /usr/local/bin/sshplus-snell-run <<'EOF'
#!/bin/bash
# usage: sshplus-snell-run <account>   (started by sshplus-snell@<account>.service)
# runs the snell-server binary of the account's Snell version when it is installed (snell-server-v<N>), else the default one
N="$1"; D=/etc/SSHPlus/snell
[[ "$N" =~ ^[A-Za-z][A-Za-z0-9_-]{0,23}$ ]] || { echo "bad account name"; exit 1; }
V=$(head -1 "$D/$N.ver" 2>/dev/null); [[ "$V" =~ ^[1-6]$ ]] || V=""
[ -n "$V" ] && [ "$V" -le 3 ] && V=3                  # Snell v1-v3 clients: the open-snell binary (installed as snell-server-v3)
B=/usr/local/bin/snell-server-v$V
[ -n "$V" ] && [ -x "$B" ] || B=/usr/local/bin/snell-server
exec "$B" -c "$D/$N.conf"
EOF
chmod 755 /usr/local/bin/sshplus-snell-run

cat > /etc/systemd/system/sshplus-snell@.service <<'EOF'
[Unit]
Description=SSH Plus Snell account %i (own port and PSK; the panel enforces volume, expiry and device limit)
After=network-online.target
Wants=network-online.target
[Service]
Type=simple
User=nobody
Group=nogroup
ExecStart=/usr/local/bin/sshplus-snell-run %i
Restart=on-failure
RestartSec=5
LimitNOFILE=65535
Nice=-5
IPAccounting=yes
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
[Install]
WantedBy=multi-user.target
EOF

cat > /usr/local/bin/start-awg.sh <<'EOF'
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
EOF
chmod 755 /usr/local/bin/start-awg.sh

cat > /etc/systemd/system/sshplus-awg.service <<'EOF'
[Unit]
Description=SSH Plus AmneziaWG server (obfuscated WireGuard for end users)
After=network-online.target
Wants=network-online.target
[Service]
Type=simple
ExecStart=/usr/local/bin/start-awg.sh
Restart=on-failure
RestartSec=5
[Install]
WantedBy=multi-user.target
EOF

cat > /usr/local/bin/start-wgu.sh <<'EOF'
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
EOF
chmod 755 /usr/local/bin/start-wgu.sh

cat > /etc/systemd/system/sshplus-wgu.service <<'EOF'
[Unit]
Description=SSH Plus WireGuard server for end users
After=network-online.target
Wants=network-online.target
[Service]
Type=simple
ExecStart=/usr/local/bin/start-wgu.sh
Restart=on-failure
RestartSec=5
[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/sshplus-hy2.service <<'EOF'
[Unit]
Description=SSH Plus Hysteria 2 server (QUIC / UDP proxy for end users)
After=network-online.target
Wants=network-online.target
[Service]
Type=simple
ExecStart=/usr/local/bin/hysteria server -c /etc/SSHPlus/hy2.yaml
Restart=on-failure
RestartSec=5
LimitNOFILE=65535
Nice=-5
[Install]
WantedBy=multi-user.target
EOF
cat > /etc/systemd/system/sshplus-hy2t.service <<'EOF'
[Unit]
Description=SSH Plus Hysteria 2 tunnel process (accounts that leave through server 2; runs as sshplus-tun so the tunnel script marks its outgoing connections)
After=network-online.target
Wants=network-online.target
[Service]
Type=simple
User=sshplus-tun
SupplementaryGroups=nogroup
ExecStart=/usr/local/bin/hysteria server -c /etc/SSHPlus/hy2t.yaml
Restart=on-failure
RestartSec=5
LimitNOFILE=65535
Nice=-5
NoNewPrivileges=true
[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/sshplus-xray.service <<'EOF'
[Unit]
Description=SSH Plus Xray (VLESS Reality)
After=network-online.target
Wants=network-online.target
[Service]
Type=simple
User=nobody
Group=nogroup
ExecStart=/usr/local/bin/xray run -c /etc/SSHPlus/xray/config.json
Restart=on-failure
RestartSec=5
LimitNOFILE=65535
Nice=-5
AmbientCapabilities=CAP_NET_BIND_SERVICE CAP_NET_ADMIN
CapabilityBoundingSet=CAP_NET_BIND_SERVICE CAP_NET_ADMIN
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
LogsDirectory=sshplus-xray
[Install]
WantedBy=multi-user.target
EOF

cat > /usr/local/bin/start-wg.sh <<'EOF'
#!/bin/bash
# WireGuard variant of the tunnel (tunnel.conf TUN_MODE=wg): same device name, addresses and routing as the SSH tunnel, but over UDP,
# so the user's TCP is not carried inside another TCP connection (which collapses under packet loss / high latency).
. /etc/SSHPlus/tunnel.conf
: "${TUN_DEV:=tun99}" "${TUN_LOCAL:=10.99.0.1}" "${WG_PORT:=51820}"
[ -s /etc/SSHPlus/wg_private ] || { echo "SSHPLUS-TUNNEL: /etc/SSHPlus/wg_private is missing"; exit 1; }
[ -n "$WG_EXIT_PUB" ] || { echo "SSHPLUS-TUNNEL: WG_EXIT_PUB is missing in tunnel.conf"; exit 1; }
/usr/local/bin/sshplus-tunnel-net down
ip link del "$TUN_DEV" 2>/dev/null
if ip link add "$TUN_DEV" type wireguard 2>/dev/null; then :
elif command -v wireguard-go >/dev/null 2>&1; then wireguard-go "$TUN_DEV" >/dev/null 2>&1; sleep 1
else echo "SSHPLUS-TUNNEL: no WireGuard support here (kernel module or wireguard-go)"; exit 1; fi
ip link show "$TUN_DEV" >/dev/null 2>&1 || { echo "SSHPLUS-TUNNEL: could not create the WireGuard interface $TUN_DEV"; exit 1; }
trap 'ip link del "$TUN_DEV" 2>/dev/null; exit 0' TERM INT
wg set "$TUN_DEV" private-key /etc/SSHPlus/wg_private peer "$WG_EXIT_PUB" endpoint "${TUN_HOST}:${WG_PORT}" allowed-ips 0.0.0.0/0 persistent-keepalive 15 \
  || { echo "SSHPLUS-TUNNEL: wg set failed"; ip link del "$TUN_DEV"; exit 1; }
/usr/local/bin/sshplus-tunnel-net up || { echo "SSHPLUS-TUNNEL: sshplus-tunnel-net up failed"; ip link del "$TUN_DEV"; exit 1; }
echo "SSHPLUS-TUNNEL: WireGuard up to ${TUN_HOST}:${WG_PORT}"
# watchdog: after a grace period the last handshake must stay fresh (keepalive is 15 s); otherwise let systemd restart the unit
T0=$(date +%s)
while true; do
  sleep 10 & wait $!
  now=$(date +%s); hs=$(wg show "$TUN_DEV" latest-handshakes 2>/dev/null | awk '{print $2}')
  [ -n "$hs" ] || { echo "SSHPLUS-TUNNEL: the WireGuard interface vanished"; exit 1; }
  if [ "$hs" -gt 0 ]; then [ $((now-hs)) -le 180 ] || { echo "SSHPLUS-TUNNEL: no WireGuard handshake for 3 minutes"; exit 1; }
  elif [ $((now-T0)) -gt 90 ]; then echo "SSHPLUS-TUNNEL: no WireGuard handshake after 90 seconds (UDP ${WG_PORT} blocked?)"; exit 1; fi
done
EOF
chmod 755 /usr/local/bin/start-wg.sh

cat > /usr/local/bin/sshplus-tunnel-setup <<'EOF'
#!/bin/bash
# terminal version of the panel's Tunnel tab (the password is typed here instead of going through the panel's plain HTTP)
# usage: sshplus-tunnel-setup EXIT_SERVER_IP [SSH_PORT] [USER] [wg|ssh]     (wg = WireGuard, faster; ssh = the SSH tun tunnel)
[ -n "$1" ] || { echo "usage: sshplus-tunnel-setup EXIT_SERVER_IP [SSH_PORT=22] [USER=root] [wg|ssh=ssh]"; exit 1; }
exec python3 /opt/sshplus-panel/app.py --tunnel-setup "$1" "${2:-22}" "${3:-root}" "${4:-ssh}"
EOF
chmod 755 /usr/local/bin/sshplus-tunnel-setup

# BadVPN
cat > /usr/local/bin/start-badvpn.sh <<'EOF'
#!/bin/bash
# usage: start-badvpn.sh [direct|tunnel]   (tunnel = second instance on UDP_PORT+1, runs in the tunnel routing path)
MODE="${1:-direct}"
UDP_PORT=7300; BIND_ADDR=127.0.0.1; UDP_MTU=1500; MAX_CLIENTS=1000; MAX_CONN=64; SEND_BUFFER=65536; MSS_CLAMP=1
[ -f /etc/SSHPlus/badvpn.conf ] && . /etc/SSHPlus/badvpn.conf
[ "$MODE" = tunnel ] && { UDP_PORT=$((UDP_PORT+1)); BIND_ADDR=127.0.0.1; }
if [ "${MSS_CLAMP:-1}" = "1" ]; then
  for CMD in iptables ip6tables; do
    command -v "$CMD" >/dev/null 2>&1 || continue
    "$CMD" -t mangle -C POSTROUTING -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null || \
    "$CMD" -t mangle -A POSTROUTING -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null || true
  done
fi
exec /usr/local/bin/badvpn-udpgw --listen-addr ${BIND_ADDR:-127.0.0.1}:${UDP_PORT:-7300} \
  --udp-mtu ${UDP_MTU:-1500} --max-clients ${MAX_CLIENTS:-1000} \
  --max-connections-for-client ${MAX_CONN:-64} --client-socket-sndbuf ${SEND_BUFFER:-65536} --loglevel warning
EOF
chmod 755 /usr/local/bin/start-badvpn.sh

# systemd units
cat > /etc/systemd/system/sshplus-dropbear.service <<'EOF'
[Unit]
Description=SSH Plus Dropbear (direct accounts)
After=network.target
StartLimitIntervalSec=0
[Service]
Type=simple
BindReadOnlyPaths=/etc/SSHPlus/shells.direct:/etc/shells
ExecStart=/usr/local/bin/start-dropbear.sh direct
Restart=always
RestartSec=2
LimitNOFILE=65535
Nice=-5
[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/sshplus-dropbear-t.service <<'EOF'
[Unit]
Description=SSH Plus Dropbear (tunnel accounts)
After=network.target sshplus-tunnel-net.service
Wants=sshplus-tunnel-net.service
StartLimitIntervalSec=0
[Service]
Type=simple
BindReadOnlyPaths=/etc/SSHPlus/shells.tunnel:/etc/shells
ExecStartPre=/usr/local/bin/sshplus-tunnel-net base
ExecStart=/usr/local/bin/start-dropbear.sh tunnel
ExecStartPost=/usr/local/bin/sshplus-tunnel-net mark
Restart=always
RestartSec=2
LimitNOFILE=65535
Nice=-5
[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/sshplus-dropbear-g.service <<'EOF'
[Unit]
Description=SSH Plus Dropbear (game accounts: own instance and port)
After=network.target
StartLimitIntervalSec=0
[Service]
Type=simple
BindReadOnlyPaths=/etc/SSHPlus/shells.game:/etc/shells
ExecStart=/usr/local/bin/start-dropbear.sh game
Restart=always
RestartSec=2
LimitNOFILE=65535
Nice=-5
[Install]
WantedBy=multi-user.target
EOF

cat > /usr/local/bin/sshplus-tls-fw <<'EOF'
#!/bin/bash
# usage: sshplus-tls-fw apply|clean
# Per-client-IP limit on concurrent connections to the public TLS ports (own chain SSHPLUS_TLSLIM, nothing else is touched).
# stunnel sees the real client address, so this stops one host from filling the TLS front with half-open connections.
# Called by sshplus-stunnel.service (start / stop); the limit is tls.json "perip" (0 = no limit).
CH=SSHPLUS_TLSLIM
clean() {
  local T
  for T in iptables ip6tables; do
    command -v $T >/dev/null 2>&1 || continue
    while $T -D INPUT -j $CH 2>/dev/null; do :; done
    $T -F $CH 2>/dev/null; $T -X $CH 2>/dev/null
  done
  return 0
}
apply() {
  local out ports lim T M p
  out=$(python3 - <<'PY'
import json
try:
    d=json.load(open("/etc/SSHPlus/tls.json"))
    ps=[int(x) for x in d.get("ports",[])+d.get("tports",[]) if 0<int(x)<65536] if d.get("on") else []
    lim=int(d.get("perip",100))
    print(" ".join(map(str,ps)),lim)
except Exception:
    print("","0")
PY
)
  ports=${out% *}; lim=${out##* }
  clean
  [ -n "$ports" ] && [ "${lim:-0}" -gt 0 ] || return 0
  for T in iptables ip6tables; do
    command -v $T >/dev/null 2>&1 || continue
    [ $T = ip6tables ] && { [ -s /proc/net/if_inet6 ] || continue; M=128; } || M=32
    $T -N $CH 2>/dev/null || continue
    for p in $ports; do
      $T -A $CH -p tcp --dport "$p" -m connlimit --connlimit-above "$lim" --connlimit-mask $M -j REJECT --reject-with tcp-reset 2>/dev/null || true
    done
    $T -I INPUT -j $CH 2>/dev/null || true
  done
  return 0
}
case "$1" in
  apply) apply ;;
  clean) clean ;;
  *) echo "usage: $0 apply|clean"; exit 1 ;;
esac
EOF
chmod 755 /usr/local/bin/sshplus-tls-fw

cat > /etc/systemd/system/sshplus-dropbear-s.service <<'EOF'
[Unit]
Description=SSH Plus Dropbear (TLS back end, direct accounts, 127.0.0.1 only)
After=network.target
StartLimitIntervalSec=0
[Service]
Type=simple
BindReadOnlyPaths=/etc/SSHPlus/shells.tlsd:/etc/shells
ExecStart=/usr/local/bin/start-dropbear.sh tlsd
Restart=always
RestartSec=2
LimitNOFILE=65535
Nice=-5
[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/sshplus-dropbear-ts.service <<'EOF'
[Unit]
Description=SSH Plus Dropbear (TLS back end, tunnel accounts, 127.0.0.1 only)
After=network.target sshplus-tunnel-net.service
Wants=sshplus-tunnel-net.service
StartLimitIntervalSec=0
[Service]
Type=simple
BindReadOnlyPaths=/etc/SSHPlus/shells.tlst:/etc/shells
ExecStartPre=/usr/local/bin/sshplus-tunnel-net base
ExecStart=/usr/local/bin/start-dropbear.sh tlst
ExecStartPost=/usr/local/bin/sshplus-tunnel-net mark
Restart=always
RestartSec=2
LimitNOFILE=65535
Nice=-5
[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/sshplus-stunnel.service <<'EOF'
[Unit]
Description=SSH Plus TLS front (stunnel -> Dropbear)
After=network.target sshplus-dropbear-s.service sshplus-dropbear-ts.service
StartLimitIntervalSec=0
[Service]
Type=simple
ExecStart=/usr/bin/stunnel /etc/SSHPlus/stunnel.conf
ExecStartPost=/usr/local/bin/sshplus-tls-fw apply
ExecStopPost=/usr/local/bin/sshplus-tls-fw clean
ExecReload=/bin/kill -HUP $MAINPID
Restart=always
RestartSec=2
LimitNOFILE=65535
Nice=-5
[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/badvpn-t.service <<'EOF'
[Unit]
Description=BadVPN UDPGW (tunnel accounts, routed through the tunnel)
After=network.target sshplus-tunnel-net.service
Wants=sshplus-tunnel-net.service
StartLimitIntervalSec=0
[Service]
Type=simple
ExecStartPre=/usr/local/bin/sshplus-tunnel-net base
ExecStart=/usr/local/bin/start-badvpn.sh tunnel
ExecStartPost=/usr/local/bin/sshplus-tunnel-net mark
Restart=always
RestartSec=2
LimitNOFILE=65535
Nice=-5
[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/sshplus-tunnel-net.service <<'EOF'
[Unit]
Description=SSH Plus tunnel routing rules (fail-closed)
Before=ssh.service sshd.service sshplus-dropbear-t.service sshplus-dropbear-ts.service badvpn-t.service
After=local-fs.target
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/bin/sshplus-tunnel-net boot
[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/sshplus-tunnel.service <<'EOF'
[Unit]
Description=SSH Plus Tunnel (link to the exit server)
After=network-online.target sshplus-tunnel-net.service
Wants=network-online.target sshplus-tunnel-net.service
StartLimitIntervalSec=0
# no configuration = no restart loop
ConditionPathExists=/etc/SSHPlus/tunnel.conf
[Service]
Type=simple
ExecStart=/usr/local/bin/start-tunnel.sh
ExecStopPost=/usr/local/bin/sshplus-tunnel-net down
Restart=always
RestartSec=3
KillMode=control-group
[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/badvpn.service <<'EOF'
[Unit]
Description=BadVPN UDPGW
After=network.target
StartLimitIntervalSec=0
[Service]
Type=simple
ExecStart=/usr/local/bin/start-badvpn.sh
Restart=always
RestartSec=2
LimitNOFILE=65535
Nice=-5
[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/sshplus-panel.service <<'EOF'
[Unit]
Description=SSH Plus Panel
After=network.target
StartLimitIntervalSec=0
[Service]
Type=simple
User=root
WorkingDirectory=/opt/sshplus-panel
ExecStart=/usr/bin/python3 /opt/sshplus-panel/app.py
Restart=always
RestartSec=2
Nice=10
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
echo "=== STEP 2 OK ==="
}

# ------------------------------------------------------------------------------
step3() {
echo ">>> [3/4] Panel backend (app.py)"
cat > /opt/sshplus-panel/app.py <<'PYEOF'
#!/usr/bin/env python3
import os, re, io, sys, json, time, ssl, socket, base64, hashlib, shutil, getpass, secrets, shlex, threading, subprocess
from datetime import datetime, timedelta
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from urllib.parse import urlparse, parse_qs, quote

CFG="/etc/SSHPlus/panel.json"; DB="/etc/SSHPlus/users.db"; DB_OLD="/root/users.db"; META="/etc/SSHPlus/meta.json"
PORTS="/etc/SSHPlus/ports.json"; BV="/etc/SSHPlus/badvpn.conf"
BBRF="/etc/sysctl.d/99-sshplus-bbr.conf"; SHELL="/usr/local/bin/sshplus-shell"; SHELL_T=SHELL+"-t"
HTML="/opt/sshplus-panel/index.html"; SSHCONF="/etc/ssh/sshd_config.d/00-sshplus.conf"
TOK={}; PIDS={}; FAIL={}; DBU={}; DBT={}; DBA={}; IPS={}; SIP={}; IPC={}; GRP={}; DROP={}
STATE={"first":True}; CACHE={"t":0.0,"v":None}; SSHP={"t":0.0,"v":set()}
LOCK=threading.Lock(); ML=threading.RLock()
ENV={"LC_ALL":"C","PATH":"/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"}
NAME_RE=re.compile(r"^[A-Za-z_][A-Za-z0-9_-]{0,31}\Z")
# An account = type (direct / tunnel) x connection (both / normal only / TLS only). The login shell encodes it and every Dropbear
# instance lists only the shells it serves in its own /etc/shells (see the systemd units), so e.g. a TLS-only account is refused on the plain ports.
SHELLS={("direct","both"):SHELL,("tunnel","both"):SHELL_T,("direct","normal"):SHELL+"-n",("tunnel","normal"):SHELL+"-tn",
        ("direct","tls"):SHELL+"-s",("tunnel","tls"):SHELL+"-ts",
        ("direct","game"):SHELL+"-g",
        ("direct","all"):SHELL+"-a"}              # "all" = normal + TLS + game port in one account (direct only)                                      # game accounts: own Dropbear instance + port, direct only
SHELL_OF={v:k for k,v in SHELLS.items()}
TLS_BACKENDS=6                                   # Dropbear processes per TLS instance (keep in line with scripts/start-dropbear.sh)
def shell_for(tm,cx):
  if cx=="game": return SHELLS[("direct","game")]
  if cx=="all": return SHELLS[("direct","all")]
  return SHELLS[("tunnel" if tm=="tunnel" else "direct",cx if cx in ("normal","tls") else "both")]
def game_ports():
  return [p for p in (to_port(x) for x in rjson(PORTS,{}).get("gdb",[])) if p][:2]
def is_tun(sh): return SHELL_OF.get(sh,("direct",""))[0]=="tunnel"
SSHDENY="/etc/ssh/sshd_config.d/02-sshplus-deny.conf"

def cmd(c,t=15):
  try:
    r=subprocess.run(c,capture_output=True,text=True,timeout=t,env=ENV)
    return r.returncode,r.stdout.strip(),r.stderr.strip()
  except Exception as e: return 1,"",str(e)

def rjson(p,d):
  try:
    with open(p,"r",encoding="utf-8") as f: return json.load(f)
  except Exception: return d

def wjson(p,d):
  t=p+".t"
  with open(t,"w",encoding="utf-8") as f: json.dump(d,f,ensure_ascii=False)
  os.chmod(t,0o600); os.replace(t,p)

def ck_link(old,new):
  # an older install keeps its data at `old`: move it to `new` once (same disk) and leave a symlink behind so every old path keeps working
  try:
    if os.path.islink(old) or not os.path.lexists(old) or os.path.lexists(new): return
    os.makedirs(os.path.dirname(new),exist_ok=True); shutil.move(old,new); os.symlink(new,old)
  except Exception: pass

ck_link(DB_OLD,DB)

def to_port(x):
  try:
    v=int(str(x).strip()); return v if 0<v<65536 else 0
  except Exception: return 0

def sshd_ports():
  if time.time()-SSHP["t"]<30 and SSHP["v"]: return SSHP["v"]
  _,o,_=cmd(["sshd","-T"],10); s=set()
  for l in o.splitlines():
    if l.startswith("port "):
      v=to_port(l.split()[1])
      if v: s.add(v)
  SSHP["t"]=time.time(); SSHP["v"]=s
  return s

def read_bv():
  d={}
  if os.path.exists(BV):
    for l in open(BV):
      if "=" in l:
        k,v=l.strip().split("=",1); d[k]=v
  return d

def fw_kind():
  rc,o,_=cmd(["ufw","status"])
  if rc==0 and o.startswith("Status: active"): return "ufw"
  if cmd(["systemctl","is-active","firewalld"])[0]==0 and cmd(["firewall-cmd","--state"])[0]==0: return "firewalld"
  return "none"

def ufw_open(ports):
  k=fw_kind()
  for p in sorted(ports):
    if k=="ufw": cmd(["ufw","allow",f"{p}/tcp"])
    elif k=="firewalld": cmd(["firewall-cmd","--permanent",f"--add-port={p}/tcp"]); cmd(["firewall-cmd",f"--add-port={p}/tcp"])
  return k

def listen_ports():
  # local TCP listeners: port -> set of process names
  _,o,_=cmd(["ss","-ltnpH"],10); res={}
  for l in o.splitlines():
    f=l.split(); m=re.search(r":(\d+)$",f[3]) if len(f)>=4 else None
    if m: res.setdefault(int(m.group(1)),set()).update(re.findall(r'\("([^"]+)"',l) or ["?"])
  return res

def foreign_ports():
  # ports held by programs other than our own Dropbear/OpenSSH
  return {p for p,n in listen_ports().items() if not n<={"dropbear","sshd"}}

def passwd_map():
  # panel accounts: name -> (uid, shell). The shell tells the account type (direct/tunnel) and connection (both/normal/tls), see SHELLS
  m={}
  try:
    for l in open("/etc/passwd"):
      p=l.strip().split(":")
      if len(p)>=7 and p[2].isdigit() and int(p[2])>=1000 and p[6] in SHELL_OF: m[p[0]]=(int(p[2]),p[6])
  except Exception: pass
  return m

def user_uid_map(): return {k:v[0] for k,v in passwd_map().items()}

def shadow_map():
  m={}
  try:
    for l in open("/etc/shadow"):
      p=l.rstrip("\n").split(":")
      if len(p)>=8: m[p[0]]=(p[1],p[7])
  except Exception: pass
  return m

def read_limits_db():
  lim={}
  if os.path.exists(DB):
    for l in open(DB):
      p=l.strip().split()
      if len(p)>=2 and p[1].isdigit(): lim[p[0]]=int(p[1])
  return lim

def write_limits_db(ls):
  open(DB,"w").write("\n".join(f"{k} {v}" for k,v in ls.items())+("\n" if ls else ""))

def newm(l): return {"q":0,"u":0,"pt":"All","pw":"","lim":l}

def fmt_traffic(ub):
  if ub<=0: return "0 MB"
  mb=ub/1048576.0
  if mb<1024: return f"{round(mb,2 if mb<10 else 1)} MB"
  return f"{round(ub/1073741824.0,2)} GB"

# ---------- session detection ----------
def ss_peers():
  # pid -> (client ip, client port) of every established TCP connection, straight from the kernel (no log parsing, no delay)
  rc,o,_=cmd(["ss","-tnpH","state","established"],10); m={}
  for l in (o.splitlines() if rc==0 else []):
    f=l.split()
    if len(f)<4 or ":" not in f[3]: continue
    ip,_,port=f[3].rpartition(":")
    ip=ip.strip("[]").replace("::ffff:","")
    for pid in re.findall(r"pid=(\d+)",l): m.setdefault(int(pid),(ip,int(port) if port.isdigit() else 0))
  return m

def pid_start(pid):
  # process start time (clock ticks since boot): orders sessions by age independently of pid numbers
  try:
    d=open("/proc/%d/stat"%pid).read()
    return int(d[d.rindex(")")+2:].split()[19])
  except Exception: return 1<<62

def limit_groups(pids,sip):
  # one "device" = one client IP (several connections from the same IP count once); a session whose address is unknown counts alone
  g={}
  for p in pids: g.setdefault(("ip",sip[p]) if sip.get(p) else ("s",p),[]).append(p)
  return g

STALE_MS=45000                                   # Dropbear keepalive is 30 s: a live client has sent something within that time
def ss_idle():
  # pid -> milliseconds since the last packet arrived from the client (`lastrcv` of ss -ti)
  rc,o,_=cmd(["ss","-tinpH","state","established"],10); m={}; pids=[]
  for l in (o.splitlines() if rc==0 else []):
    if l[:1] not in (" ","\t"): pids=[int(x) for x in re.findall(r"pid=(\d+)",l)]; continue
    r=re.search(r"\blastrcv:(\d+)",l)
    if r:
      for p in pids: m.setdefault(p,int(r.group(1)))
  return m

def limit_victims(pids,ulim,sip,start,idle=None):
  # which sessions of ONE account must go: keep the `ulim` oldest devices untouched, cut every session of the newer ones.
  # A device whose connections are all silent (client switched Wi-Fi/mobile data: the old connection is dead but not closed yet) goes first,
  # so the fresh reconnect of the same person is never the one that gets cut.
  # Returns (pids to kill, client IPs that were turned away)
  g=limit_groups(pids,sip); idle=idle or {}
  stale=lambda ps:all(idle.get(p,0)>STALE_MS for p in ps)
  order=sorted(g.items(),key=lambda kv:(stale(kv[1]),min(start.get(p,1<<62) for p in kv[1]),min(kv[1])))
  drop=order[max(1,int(ulim)):]
  return [p for _,ps in drop for p in ps],[k[1] for k,_ in drop if k[0]=="ip"]

def _on_map():
  um=user_uid_map()
  sessions={u:[] for u in um}; io_pids={u:set() for u in um}
  _,o,_=cmd(["ps","-eo","pid,ppid,user:32,comm,args","--no-headers"])
  rows=[]; masters=set(); launchers=set()
  for l in o.splitlines():
    p=l.split(None,4)
    if len(p)<4 or not p[0].isdigit() or not p[1].isdigit(): continue
    pid,ppid,usr,comm=int(p[0]),int(p[1]),p[2],p[3]
    args=p[4] if len(p)>4 else ""
    rows.append((pid,ppid,usr,comm,args))
    if ppid==1 and comm in ("sshd","dropbear"): masters.add(pid)
    if comm.startswith("start-dropbear"): launchers.add(pid)                 # TLS back ends: several Dropbear masters under one launcher script

  masters|={pid for pid,ppid,_,comm,_ in rows if comm=="dropbear" and ppid in launchers}
  for pid,ppid,usr,comm,args in rows:
    if usr in um:
      io_pids[usr].add(pid)
      if ppid>1 and ppid not in masters: io_pids[usr].add(ppid)
      if comm.startswith("sshd") or comm=="dropbear":
        sessions[usr].append(pid)
      elif comm.startswith("sshplus-shell"):
        sp=ppid if ppid>1 else pid
        if sp not in sessions[usr]: sessions[usr].append(sp)
    elif usr=="root" and comm.startswith("sshd"):
      for u in um:
        if re.search(rf"sshd(?:-session)?:\s+{re.escape(u)}(\s|\[|@|$)",args):
          io_pids[u].add(pid)
          if "[priv]" in args and pid not in sessions[u]: sessions[u].append(pid)

  # one OpenSSH connection = one session (priv + child)
  for u in um:
    if len(sessions[u])>1:
      ss=set(sessions[u])
      f=[pid for pid,ppid,_,_,_ in rows if pid in ss and ppid not in ss]
      if f: sessions[u]=f

  # Dropbear tunnel-only sessions: find the user from the journal
  workers=[pid for pid,ppid,_,comm,_ in rows if comm=="dropbear" and pid not in masters]
  wset=set(workers); now=time.time()
  for k in [k for k in DBU if k not in wset]: DBU.pop(k,None)
  for k in [k for k in DBT if k not in wset]: DBT.pop(k,None)
  for k in [k for k in DBA if k not in wset]: DBA.pop(k,None)
  unknown=[p for p in workers if p not in DBU and now-DBT.get(p,0)>3]
  if unknown:
    for p in unknown: DBT[p]=now
    _,j,_=cmd(["journalctl","-u","sshplus-dropbear","-u","sshplus-dropbear-t","-u","sshplus-dropbear-s","-u","sshplus-dropbear-ts","-u","sshplus-dropbear-g","-n","3000","--no-pager","-o","cat"],20)
    for jl in j.splitlines():
      mt=re.search(r"\[(\d+)\].*Password auth succeeded for '([^']+)' from (\S+):(\d+)\s*$",jl)
      if mt: DBU[int(mt.group(1))]=mt.group(2); DBA[int(mt.group(1))]=(mt.group(3),int(mt.group(4)))
  for dpid in workers:
    u=DBU.get(dpid)
    if u in um:
      io_pids[u].add(dpid)
      if dpid not in sessions[u]: sessions[u].append(dpid)
  # client address of every session (kernel socket table first, the auth log as a fallback)
  ssm=ss_peers(); cip=None; sip={}; ipc={}
  for u,ps in sessions.items():
    for p in ps:
      a=ssm.get(p) or DBA.get(p); ip=""
      if a:
        ip,port=str(a[0]).replace("::ffff:",""),a[1]
        if ip in ("127.0.0.1","::1"):                                 # TLS: the real client address is in stunnel's log
          if cip is None: cip=tls_client_ips()
          ip=cip.get(port,"")
        if ip.startswith("10.99.0."): ip=""                            # entry via server 2: this is the tunnel peer, not a client
      sip[p]=ip
      if ip: ipc.setdefault(u,{})[ip]=ipc.setdefault(u,{}).get(ip,0)+1
  SIP.clear(); SIP.update(sip); IPC.clear(); IPC.update(ipc)
  IPS.clear(); IPS.update({k:sorted(v) for k,v in ipc.items()})
  GRP.clear(); GRP.update({u:len(limit_groups(ps,sip)) for u,ps in sessions.items() if ps})
  return ({k:v for k,v in sessions.items() if v},{k:list(v) for k,v in io_pids.items() if v})

def on_map(force=False):
  with LOCK:
    now=time.time()
    if not force and CACHE["v"] is not None and now-CACHE["t"]<2: return CACHE["v"]
    v=_on_map(); CACHE["t"]=now; CACHE["v"]=v
    return v

def kill_pid(pid):
  cmd(["pkill","-9","-P",str(pid)]); cmd(["kill","-9",str(pid)])

# ---------- BBR ----------
def sysctl_get(k):
  rc,o,_=cmd(["sysctl","-n",k]); return o if rc==0 else ""

def bbr_state():
  avail=sysctl_get("net.ipv4.tcp_available_congestion_control").split()
  if "bbr" not in avail:
    cmd(["modprobe","tcp_bbr"]); avail=sysctl_get("net.ipv4.tcp_available_congestion_control").split()
  return {"cc":sysctl_get("net.ipv4.tcp_congestion_control"),"qdisc":sysctl_get("net.core.default_qdisc"),
          "avail":"bbr" in avail,"on":sysctl_get("net.ipv4.tcp_congestion_control")=="bbr"}

def bbr_set(on):
  if on:
    if not bbr_state()["avail"]: return False,"BBR is not supported by this kernel"
    os.makedirs("/etc/modules-load.d",exist_ok=True)
    open("/etc/modules-load.d/sshplus-bbr.conf","w").write("tcp_bbr\n")
    open(BBRF,"w").write("net.core.default_qdisc=fq\nnet.ipv4.tcp_congestion_control=bbr\n")
    cmd(["sysctl","-w","net.core.default_qdisc=fq"]); cmd(["sysctl","-w","net.ipv4.tcp_congestion_control=bbr"])
  else:
    open(BBRF,"w").write("net.core.default_qdisc=fq_codel\nnet.ipv4.tcp_congestion_control=cubic\n")
    cmd(["sysctl","-w","net.core.default_qdisc=fq_codel"]); cmd(["sysctl","-w","net.ipv4.tcp_congestion_control=cubic"])
  return True,""


# ---------- Game Profile: low-latency network settings (sysctl + root qdisc), reversible; optional OpenSSH tuning ----------
GAMEF="/etc/SSHPlus/game.json"; GAME_SYSF="/etc/sysctl.d/99-sshplus-game.conf"; GAME_SSHD="/etc/ssh/sshd_config.d/03-sshplus-game.conf"
GAME_SYSCTL=(("net.core.default_qdisc","fq"),("net.ipv4.tcp_congestion_control","bbr"),("net.ipv4.tcp_notsent_lowat","16384"),("net.ipv4.tcp_slow_start_after_idle","0"))
GAME_CIPHERS="chacha20-poly1305@openssh.com,aes128-gcm@openssh.com"
DEV_RE=re.compile(r"^[A-Za-z0-9_.-]{1,15}\Z"); QD_RE=re.compile(r"^[a-z][a-z0-9_]{1,15}\Z")

def wan_dev():
  rc,o,_=cmd(["ip","-o","route","get","1.1.1.1"])
  m=re.search(r"\bdev (\S+)",o) if rc==0 else None
  return m.group(1) if m and DEV_RE.match(m.group(1)) else ""

def root_qdisc(dev):
  if not dev: return ""
  rc,o,_=cmd(["tc","qdisc","show","dev",dev])
  m=re.search(r"^qdisc (\S+) \S+ root\b",o,re.M) if rc==0 else None
  return m.group(1) if m else ""

def game_sshd_text(ciphers):
  pc=rjson(PORTS,{"ssh":22,"ssh2":0})
  ports=sorted({22,to_port(pc.get("ssh")) or 22}|({to_port(pc.get("ssh2"))} if to_port(pc.get("ssh2")) else set()))
  t="# generated by the CK.VPN panel (Game Profile). Compression/UseDNS/Ciphers can only be global in sshd; IPQoS is limited to the panel's SSH ports.\nCompression no\nUseDNS no\n"
  if ciphers: t+="Ciphers "+GAME_CIPHERS+"\n"
  for p in ports: t+="Match LocalPort %d\n  IPQoS lowdelay\n"%p
  return t

def game_state():
  g=rjson(GAMEF,{}); dev=wan_dev(); bb=bbr_state()
  keys=[{"k":k,"want":v,"cur":sysctl_get(k)} for k,v in GAME_SYSCTL]
  try: st=open(GAME_SSHD).read()
  except OSError: st=""
  return {"on":bool(g.get("on")),"keys":keys,"dev":dev,"qdisc":root_qdisc(dev),"bbr_avail":bb["avail"],"notes":g.get("notes",[]),
          "sshd":{"on":bool(st),"ciphers":bool(re.search(r"(?m)^Ciphers ",st))}}

def game_apply(on):
  g=rjson(GAMEF,{}); notes=[]
  if on:
    prev=g.get("prev") or {}
    if not g.get("on"):                                                    # remember what was there: disabling restores exactly this
      prev={k:sysctl_get(k) for k,_ in GAME_SYSCTL}; dev=wan_dev(); prev["_qdisc"]={"dev":dev,"kind":root_qdisc(dev)}
    bbr_state()                                                            # loads tcp_bbr when it exists
    applied=[]
    for k,v in GAME_SYSCTL:
      if not sysctl_get(k): notes.append("%s: not available on this kernel"%k); continue
      if k.endswith("congestion_control") and not bbr_state()["avail"]: notes.append("BBR is not available on this kernel"); continue
      cmd(["sysctl","-w","%s=%s"%(k,v)])
      if sysctl_get(k)==v: applied.append((k,v))
      else: notes.append("%s: could not be set"%k)
    open(GAME_SYSF,"w").write("# generated by the CK.VPN panel: Game Profile\n"+"".join("%s = %s\n"%kv for kv in applied))
    MOD="/etc/modules-load.d/sshplus-bbr.conf"
    if ("net.ipv4.tcp_congestion_control","bbr") in applied and not os.path.exists(MOD):      # load tcp_bbr at boot too (removed again when the profile is turned off)
      os.makedirs("/etc/modules-load.d",exist_ok=True); open(MOD,"w").write("tcp_bbr\n"); prev["_mod"]=1
    dev=wan_dev()
    if dev and root_qdisc(dev)!="fq":                                      # default_qdisc only affects qdiscs created later: replace the root qdisc of the WAN interface too
      cmd(["tc","qdisc","replace","dev",dev,"root","fq"])
      if root_qdisc(dev)!="fq": notes.append("fq could not be set on %s (it stays %s)"%(dev,root_qdisc(dev) or "unknown"))
    wjson(GAMEF,{"on":True,"prev":prev,"notes":notes,"ts":int(time.time())})
  else:
    prev=g.get("prev") or {}
    for k,_ in GAME_SYSCTL:
      v=str(prev.get(k,"")).strip()
      if v and re.match(r"^[A-Za-z0-9_ .-]{1,40}\Z",v): cmd(["sysctl","-w","%s=%s"%(k,v)])
    try: os.remove(GAME_SYSF)
    except OSError: pass
    if prev.get("_mod") and not os.path.exists(BBRF):
      try: os.remove("/etc/modules-load.d/sshplus-bbr.conf")
      except OSError: pass
    q=prev.get("_qdisc") or {}; dev=str(q.get("dev","")); kind=str(q.get("kind",""))
    if DEV_RE.match(dev) and root_qdisc(dev)=="fq":
      if QD_RE.match(kind) and kind not in ("noqueue",): cmd(["tc","qdisc","replace","dev",dev,"root",kind])
      if root_qdisc(dev)=="fq": cmd(["tc","qdisc","del","dev",dev,"root"])    # kind unknown or not restorable: back to the kernel default
    wjson(GAMEF,{"on":False,"prev":{},"notes":[]})
  return 200,dict(game_state(),ok=1,notes=notes)

def game_sshd_apply(d):
  # explicit, separate action: it needs an sshd reload (the same sshd serves every SSH port, a main one included)
  on=bool(d.get("on")); cip=bool(d.get("ciphers")); old=None
  try: old=open(GAME_SSHD).read()
  except OSError: pass
  new=game_sshd_text(cip) if on else None
  if new==old: return 200,dict(game_state(),ok=1,reloaded=False)
  try:
    if new is None: os.remove(GAME_SSHD)
    else: open(GAME_SSHD,"w").write(new)
    if cmd(["sshd","-t"])[0]!=0: raise ValueError("sshd -t failed")
  except Exception as e:
    try:
      if old is None: os.remove(GAME_SSHD)
      else: open(GAME_SSHD,"w").write(old)
    except OSError: pass
    return 400,{"ok":0,"msg":"OpenSSH settings rejected (rolled back): "+str(e)[:100]}
  if cmd(["systemctl","reload","ssh"])[0]!=0: cmd(["systemctl","restart","ssh"])
  SSHP["t"]=0
  return 200,dict(game_state(),ok=1,reloaded=True)


# ---------- exit through the tunnel for Snell / AmneziaWG / Reality accounts ("Out = server 2", like the SSH accounts) ----------
# The tunnel script (sshplus-tunnel-net) already routes everything carrying fwmark 0x64 into table 100 (default via tun99, "unreachable" when the tunnel is down:
# fail-closed) and masquerades out of tun99. Each protocol only has to get its tunnel accounts' outgoing traffic marked:
#   Reality   : routing rule by account (email) -> a "freedom" outbound whose sockets carry mark 100 (needs CAP_NET_ADMIN, set in the unit)
#   Snell     : every tunnel account's process runs as the system user sshplus-tun; the script marks NEW outgoing connections of that user (replies of client
#               connections stay unmarked)
#   AmneziaWG : `ip rule from <peer address> lookup 100`, plus the existing MASQUERADE on tun99
# "In = server 2" (entering through the exit server) is NOT offered for these protocols.
TUN_USER="sshplus-tun"; TUN_TABLE=100; TUN_MARK_DEC=100
def tm_norm(v): return "tunnel" if str(v)=="tunnel" else "direct"
def tun_conf_ok(): return bool(tconf().get("TUN_HOST"))
def tun_table_ok():
  # table 100 holds a default route (the tunnel's, or the fail-closed "unreachable" one): without it a fwmark rule would fall through to the main table = leak
  rc,o,_=cmd(["ip","route","show","table",str(TUN_TABLE)]); return rc==0 and bool(o.strip())
def tun_user_ensure():
  if cmd(["id","-u",TUN_USER])[0]!=0: cmd(["useradd","-r","-M","-s","/usr/sbin/nologin",TUN_USER])
TUN_NEED_IN_MSG="Entry via the second server needs the tunnel (open the Tunnel tab first)"
REV_LOCK=threading.Lock()
def en_norm(v): return "B" if str(v).upper()=="B" else "A"
def en_check(d,cur):
  # In = A (this server) / B (the exit server forwards the port through the tunnel); returns (value, error response or None)
  v=en_norm(d["en"]) if "en" in d else cur
  if v=="B" and not tun_conf_ok(): return v,(400,{"ok":0,"msg":TUN_NEED_IN_MSG})
  return v,None
def in_ep(en,port,host,udp=False):
  # address a client of an In=B account connects to: the exit server and the port it forwards to this server
  if en!="B": return host,port
  t=tconf(); th=t.get("TUN_HOST","")
  if not th: return host,port
  mp={}
  for x in t.get("REV_MAP","").split(","):
    a,_,b=x.partition(":")
    if a.isdigit() and b.isdigit(): mp[int(a)]=int(b)
  return th,(port if udp else mp.get(port,port))
def in_skipped(en,port):
  # True when the exit server could not take this port over (something there already listens on it): the account cannot be entered through server 2
  if en!="B": return False
  return str(port) in tconf().get("REV_SKIPPED","").split(",")

def rev_resync():
  # the exit server forwards the ports of In=B accounts: re-apply in the background (it is an ssh round trip)
  def run():
    with REV_LOCK:
      try:
        if tconf().get("TUN_HOST") and not TS["run"]: tunnel_route_apply("both")
      except Exception: pass
  threading.Thread(target=run,daemon=True).start()
TUN_NEED_MSG="The tunnel is not set up: open the Tunnel tab first (an account that leaves through server 2 needs it)"

# ---------- Snell: Surge's proxy protocol (one shared PSK), opt-in. snell-server is closed source and may not be redistributed:
# it is downloaded from Surge's own server when the admin presses "Install". SSH, Dropbear and UDPGW are not touched. ----------
SNELLF="/etc/SSHPlus/snell.json"; SNELL_CONF="/etc/SSHPlus/snell-server.conf"; SNELL_BIN="/usr/local/bin/snell-server"
SNELL_DEF_PORT=20443; SNELL_VERS=("1","2","3","4","5","6"); SNELL_OBFS=("off","http","tls")
SNELLS={"run":False,"steps":[],"ok":None}; SNELLL=threading.Lock()
SNELL_DL="https://dl.nssurge.com/snell/snell-server-%s-linux-%s.zip"          # %s = v5.0.1 style version, %s = amd64 | aarch64 (as used by the common install scripts; not verified against Surge's docs)
SNELL_REL={"6":"v6.0.0","5":"v5.0.1","4":"v4.1.1","3":"v3.0.1","2":"v3.0.1","1":"v3.0.1"}                                       # only these two releases are known to me; any other version needs the exact release typed in (v1-v3: no official notes found, v6: a beta seen in third-party docs)
SNELL_REL_RE=re.compile(r"^v[0-9]{1,2}(\.[0-9]{1,3}){1,2}[A-Za-z0-9.-]{0,12}\Z")
# Snell v1-v3: Surge never published a Linux server for them that the panel could rely on; the open source port "open-snell" (GPLv3, icpz) serves v1, v2 and v3
# clients with the same ini file. It is downloaded at install time like the official server. Only the amd64 asset name is known.
SNELL_OSS=("1","2","3"); SNELL_OSS_DL="https://github.com/icpz/open-snell/releases/download/%s/snell-server-linux-%s.zip"
SNELL_ARCH={"x86_64":"amd64","amd64":"amd64","aarch64":"aarch64","arm64":"aarch64"}
SNELL_PSK_RE=re.compile(r"^[A-Za-z0-9]{16,64}\Z")

def snell_cfg():
  d=rjson(SNELLF,{}); psk=dec(d.get("psk",""))
  return {"on":bool(d.get("on")),"port":to_port(d.get("port")) or SNELL_DEF_PORT,"psk":psk if SNELL_PSK_RE.match(psk) else "",
          "obfs":d.get("obfs") if d.get("obfs") in SNELL_OBFS else "off","ver":d.get("ver") if d.get("ver") in SNELL_VERS else "5"}

def snell_save(c):
  d=rjson(SNELLF,{})                                  # keep "keys" and "accts": this call only owns the shared-server settings
  d.update({"on":c["on"],"port":c["port"],"psk":enc(c["psk"]),"obfs":c["obfs"],"ver":c["ver"]}); wjson(SNELLF,d)

SNELL_MODES=("default","unshaped")                   # v6 server "mode": default = traffic shaping + AES, unshaped = AES only ("unsafe-raw" sends plaintext: not offered)
def snell_conf_text(c):
  v6=c.get("ver")=="6"
  # v6: Surge replaced the IPv6 switch by new network-stack keys (not verified which), so the old `ipv6 = false` line is left out there
  t="[snell-server]\nlisten = 0.0.0.0:%d\npsk = %s\n"%(c["port"],c["psk"])+("" if v6 else "ipv6 = false\n")
  if v6 and c.get("mode","default")!="default": t+="mode = %s\n"%c["mode"]
  if c["obfs"]!="off": t+="obfs = %s\n"%c["obfs"]
  return t

def snell_client_line(c,host):
  # Surge-style proxy line (Surge / Shadowrocket / Stash / Loon accept this shape)
  c=dict(c,obfs=snell_obfs_for(c["ver"],c["obfs"]))
  return "CK-Snell = snell, %s, %d, psk=%s, version=%s%s"%(host,c["port"],c["psk"],c["ver"],(", obfs=%s"%c["obfs"]) if c["obfs"]!="off" else "")

def snell_write(c):
  old=os.umask(0o027)
  try: open(SNELL_CONF,"w").write(snell_conf_text(c))
  finally: os.umask(old)
  cmd(["chgrp","nogroup",SNELL_CONF]); os.chmod(SNELL_CONF,0o640)

def snell_fw(port,add=True):
  k=fw_kind()
  if k=="ufw":
    for pr in ("tcp","udp"): cmd(["ufw"]+([] if add else ["delete"])+["allow",f"{port}/{pr}"])
  elif k=="firewalld":
    for pr in ("tcp","udp"):
      o="--add-port=%d/%s"%(port,pr) if add else "--remove-port=%d/%s"%(port,pr)
      cmd(["firewall-cmd","--permanent",o]); cmd(["firewall-cmd",o])
  return k

def snell_state(host=""):
  c=snell_cfg(); h=host if re.match(r"^[A-Za-z0-9.-]{1,253}\Z",host or "") else ""
  with SNELLL: job=json.loads(json.dumps(SNELLS))
  tbl=snell_ips_by_port(); up=cmd(["systemctl","is-active","sshplus-snell"])[0]==0
  return {"fp":snell_psk_fp(c["psk"]),"installed":os.path.exists(SNELL_BIN),"on":c["on"],"up":up,"port":c["port"],"obfs":c["obfs"],"ver":c["ver"],"psk":c["psk"],"fw":fw_kind(),"job":job,"bins":{v:snell_exact_bin(v) for v in SNELL_VERS},
          "line":snell_client_line(c,h or pub_ip()[0] or "SERVER_IP") if c["psk"] else "",
          "accts":[snell_acct_row(a,h or pub_ip()[0] or "SERVER_IP",tbl) for a in snell_accts()],
          "keys":[{"id":k["id"],"port":k["port"],"obfs":k["obfs"],"ver":k["ver"],"mode":k.get("mode","default"),"fp":snell_psk_fp(k["psk"]),"exact":snell_exact_bin(k["ver"]),"acct":next((a["name"] for a in snell_accts() if a["key"]==k["id"]),"")} for k in snell_keys()],"kill_ok":SNELL_LIM["kill_ok"]}

SNELL_ALL=(("5","v5.0.1"),("4","v4.1.1"),("3","v3.0.1"),("6","v6.0.0"))      # "install all": v5 (default server), v4, and open-snell for v1-v3 side by side (v6 needs a typed release, so it is not in here)

def snell_install_one(ver,rel,step,run):
  # installs ONE server binary: /usr/local/bin/snell-server-v<N> (open-snell serves v1, v2 and v3 as snell-server-v3). Returns True when it is in place
  arch=SNELL_ARCH.get(cmd(["uname","-m"])[1]); oss=ver in SNELL_OSS
  if not arch: step("unsupported CPU: "+cmd(["uname","-m"])[1],False); return False
  if oss and arch!="amd64": step("open-snell (Snell v1-v3): only the amd64 download is known to the panel, this CPU is "+arch,False); return False
  if not shutil.which("unzip",path=ENV["PATH"]) and not run("install unzip",["apt-get","install","-y","-qq","unzip"]): return False
  import tempfile
  tmp=tempfile.mkdtemp(prefix="snell")
  try:
    z=tmp+"/s.zip"
    if not run("download "+("open-snell " if oss else "snell-server ")+rel+" ("+arch+")",["curl","-fsSL","--max-time","120","-o",z,(SNELL_OSS_DL if oss else SNELL_DL)%(rel,arch)]): return False
    if not run("unpack",["unzip","-o","-q",z,"-d",tmp]): return False
    src=tmp+"/snell-server"
    if not os.path.exists(src): step("snell-server is not inside the archive",False); return False
    os.chmod(src,0o755); vb="/usr/local/bin/snell-server-v%s"%("3" if oss else ver)
    shutil.copy(src,vb+".new"); os.replace(vb+".new",vb)                         # one binary per major version: a key of that version runs it
    if (ver=="5" or not os.path.exists(SNELL_BIN)) and not oss: shutil.copy(vb,SNELL_BIN+".new"); os.replace(SNELL_BIN+".new",SNELL_BIN)   # the default one (shared server, fallback)
  finally: shutil.rmtree(tmp,ignore_errors=True)
  step("snell-server %s installed at %s"%(rel,"/usr/local/bin/snell-server-v3 (serves Snell v1, v2 and v3 clients)" if oss else "/usr/local/bin/snell-server-v"+ver),True)
  return True

def _snell_job(pairs):
  def step(label,ok,txt=""):
    with SNELLL: SNELLS["steps"].append({"t":label,"ok":ok,"x":txt[-300:]})
  def run(label,c,t=300):
    try: r=subprocess.run(c,capture_output=True,text=True,timeout=t,env=dict(ENV,DEBIAN_FRONTEND="noninteractive")); ok=r.returncode==0; out=r.stdout+r.stderr
    except Exception as e: ok=False; out=str(e)
    step(label,ok,out); return ok
  try:
    for ver,rel in pairs:
      try: snell_install_one(ver,rel,step,run)
      except Exception as e: step("install of v%s failed: %s"%(ver,str(e)[:100]),False)       # the next version is still tried
  finally:
    with SNELLL: SNELLS["run"]=False; SNELLS["ok"]=bool(SNELLS["steps"]) and all(s["ok"] for s in SNELLS["steps"])

def snell_install_job(ver,rel): _snell_job([(ver,rel)])
def snell_install_all_job(): _snell_job(list(SNELL_ALL))

def snell_install(d):
  if str(d.get("ver",""))=="all":
    with SNELLL:
      if SNELLS["run"]: return 200,{"ok":1,"running":True}
      SNELLS.update(run=True,steps=[],ok=None)
    threading.Thread(target=snell_install_all_job,daemon=True).start()
    return 200,{"ok":1}
  ver=str(d.get("ver","")) if str(d.get("ver","")) in SNELL_VERS else "5"
  rel=str(d.get("rel","")).strip() or SNELL_REL.get(ver,"")
  if not rel: return 400,{"ok":0,"msg":"No known release for this version: type the exact release (for example v3.0.1)"}
  if not SNELL_REL_RE.match(rel): return 400,{"ok":0,"msg":"Release looks like v5.0.1"}
  with SNELLL:
    if SNELLS["run"]: return 200,{"ok":1,"running":True}
    SNELLS.update(run=True,steps=[],ok=None)
  c=snell_cfg(); c["ver"]=ver; snell_save(c)
  threading.Thread(target=snell_install_job,args=(ver,rel),daemon=True).start()
  return 200,{"ok":1}

def snell_exact_bin(ver):
  # True when a binary of exactly this Snell version is installed; otherwise the default server (v5) would run the account (see sshplus-snell-run)
  if os.path.exists("/usr/local/bin/snell-server-v%s"%("3" if ver in SNELL_OSS else ver)): return True
  return ver=="5" and os.path.exists(SNELL_BIN)

def snell_ports_used():
  # every port Snell owns: the shared server (while enabled), the keys and the accounts (a stopped account keeps its port)
  c=snell_cfg(); d=rjson(SNELLF,{})
  rc_=rjson(RLF,{}); rl_p={to_port(rc_.get("port"))} if rc_.get("on") else set()
  return rl_p|({c["port"]} if c["on"] else set())|{to_port(k.get("port")) for k in d.get("keys",[]) if isinstance(k,dict)}|{to_port(a.get("port")) for a in d.get("accts",[]) if isinstance(a,dict)}

def snell_port_taken(pt):
  pc=rjson(PORTS,{})
  if any(pt in (x["port"],x.get("tport",0)) and x["on"] for x in (awg_cfg(),wgu_cfg(),hy_cfg()) if pt): return True   # the AmneziaWG / WireGuard / Hysteria UDP ports (Snell v5 also listens on UDP)
  return pt in {22,2053}|set(sshd_ports())|{to_port(x) for k in ("db","tdb","gdb") for x in pc.get(k,[])}|set(tls_taken())|snell_ports_used()

def snell_toggle(d):
  with SNELL_LOCK: return _snell_toggle_impl(d)

def _snell_toggle_impl(d):
  c=snell_cfg()
  if not d.get("on"):
    cmd(["systemctl","disable","--now","sshplus-snell"],60)
    if c["on"]: snell_fw(c["port"],False)
    c["on"]=False; snell_save(c); return 200,dict(snell_state(),ok=1)
  if not os.path.exists(SNELL_BIN): return 400,{"ok":0,"msg":"snell-server is not installed (press Install first)"}
  pt=to_port(d.get("port")) or c["port"]
  if pt<1024 or (snell_port_taken(pt) and not (c["on"] and pt==c["port"])): return 400,{"ok":0,"msg":"Port must be 1024 or higher and not used by SSH/Dropbear/TLS/panel or another Snell key/account"}
  ob=str(d.get("obfs",c["obfs"]))
  if ob not in SNELL_OBFS: return 400,{"ok":0,"msg":"Invalid obfs"}
  if pt!=c["port"] and c["on"]: snell_fw(c["port"],False)
  c.update(port=pt,obfs=ob)
  if not c["psk"]: c["psk"]=secrets.token_hex(16)
  c["on"]=True; snell_save(c); snell_write(c); snell_fw(pt,True)
  cmd(["systemctl","enable","sshplus-snell"]); cmd(["systemctl","restart","sshplus-snell"],60); time.sleep(2)
  if cmd(["systemctl","is-active","sshplus-snell"])[0]!=0:
    _,j,_=cmd(["journalctl","-u","sshplus-snell","-n","6","--no-pager","-o","cat"])
    return 500,dict(snell_state(),ok=0,msg="Snell did not start: "+j[-250:])
  return 200,dict(snell_state(),ok=1)

def snell_regen():
  with SNELL_LOCK: return _snell_regen_impl()

def _snell_regen_impl():
  c=snell_cfg()
  if not c["on"]: return 400,{"ok":0,"msg":"Enable Snell first"}
  c["psk"]=secrets.token_hex(16); snell_save(c); snell_write(c); cmd(["systemctl","restart","sshplus-snell"],60)
  return 200,dict(snell_state(),ok=1)


# ---- Snell accounts: one snell-server process per account (own port and PSK) so that volume, expiry and a device limit can be enforced.
# Snell itself has no accounts; the panel counts the bytes of each process (systemd IP accounting) and stops it when the account is over.
SNELL_DIR="/etc/SSHPlus/snell"; SNELL_UNIT="sshplus-snell@"
SNELL_PORTS=range(21000,22000)
USAGE_TICK=5                                          # seconds between two reads of the volume counters (Snell, AmneziaWG, Reality); the tabs redraw every 5 s as well
SNELL_LASTC={}; SNELL_SEEN={}; SNELL_LIM={"kill_ok":None}
SNELL_NAME_RE=re.compile(r"^[A-Za-z][A-Za-z0-9_-]{0,23}\Z")

def snell_accts():
  out=[]
  for a in rjson(SNELLF,{}).get("accts",[]):
    if not isinstance(a,dict) or not SNELL_NAME_RE.match(str(a.get("name",""))): continue
    psk=dec(a.get("psk",""))
    if not SNELL_PSK_RE.match(psk) or not to_port(a.get("port")): continue
    out.append({"name":a["name"],"port":to_port(a["port"]),"psk":psk,"q":max(0.0,float(a.get("q",0) or 0)),"exp":int(a.get("exp",0) or 0),
                "lim":max(1,int(a.get("lim",1) or 1)),"used":int(a.get("used",0) or 0),"key":str(a.get("key","")),"tm":tm_norm(a.get("tm")),"en":en_norm(a.get("en")),
                "obfs":a.get("obfs") if a.get("obfs") in SNELL_OBFS else snell_cfg()["obfs"],"ver":a.get("ver") if a.get("ver") in SNELL_VERS else snell_cfg()["ver"],"mode":a.get("mode") if a.get("mode") in SNELL_MODES else "default"})
  return out

# Keys: ready-made (port, PSK, obfs, version) sets the admin creates first; an account is then made on one free key.
# One key serves exactly one account: Snell has no users, so the key's own process is what carries that account's volume, expiry and device limit.
SNELL_KEY_RE=re.compile(r"^k[0-9]{1,4}\Z")
def snell_keys():
  out=[]
  for k in rjson(SNELLF,{}).get("keys",[]):
    if not isinstance(k,dict) or not SNELL_KEY_RE.match(str(k.get("id",""))): continue
    psk=dec(k.get("psk",""))
    if SNELL_PSK_RE.match(psk) and to_port(k.get("port")):
      out.append({"id":k["id"],"port":to_port(k["port"]),"psk":psk,"obfs":k.get("obfs") if k.get("obfs") in SNELL_OBFS else "off","ver":k.get("ver") if k.get("ver") in SNELL_VERS else "5","mode":k.get("mode") if k.get("mode") in SNELL_MODES else "default"})
  return out

def snell_keys_save(keys):
  d=rjson(SNELLF,{}); d["keys"]=[{"id":k["id"],"port":k["port"],"psk":enc(k["psk"]),"obfs":k["obfs"],"ver":k["ver"],"mode":k.get("mode","default")} for k in keys]; wjson(SNELLF,d)

def snell_key_add(d):
  with SNELL_LOCK: return _snell_key_add_impl(d)

def _snell_key_add_impl(d):
  if not os.path.exists(SNELL_BIN): return 400,{"ok":0,"msg":"snell-server is not installed (Snell tab > Install)"}
  keys=snell_keys(); accts=snell_accts()
  ob=str(d.get("obfs","off")); ver=str(d.get("ver","5"))
  if ob not in SNELL_OBFS or ver not in SNELL_VERS: return 400,{"ok":0,"msg":"Invalid obfs or version"}
  if ver=="6" and ob!="off": return 400,{"ok":0,"msg":"Snell v6 has no obfs layer (it replaces it with traffic shaping): choose obfs off"}
  if ver in ("4","5") and ob=="tls": return 400,{"ok":0,"msg":"obfs tls does not work with Snell v4/v5 (field test with the reference client against Surge's v4.1.1 and v5.0.1 servers: tls failed, http and off worked). Use obfs off or http, or Snell v3 for tls"}
  mode=str(d.get("mode","default")) if ver=="6" else "default"
  if mode not in SNELL_MODES: return 400,{"ok":0,"msg":"Invalid v6 mode (default or unshaped)"}
  if len(keys)>=200: return 400,{"ok":0,"msg":"Too many keys"}
  pt=to_port(d.get("port")) if str(d.get("port","")).strip() else snell_acct_free_port(accts,keys)
  if not pt: return 400,{"ok":0,"msg":"No free port in 21000-21999" if not str(d.get("port","")).strip() else "Invalid port"}
  if pt<1024 or snell_port_taken(pt) or pt==snell_cfg()["port"] or pt in {a["port"] for a in accts}|{k["port"] for k in keys} or pt in listen_ports():
    return 400,{"ok":0,"msg":"Port must be 1024 or higher and not in use"}
  n=1+max([int(k["id"][1:]) for k in keys]+[0])
  keys.append({"id":"k%d"%n,"port":pt,"psk":secrets.token_hex(16),"obfs":ob,"ver":ver,"mode":mode}); snell_keys_save(keys); snell_fw(pt,True)
  return 200,{"ok":1,"id":"k%d"%n}

def snell_key_del(d):
  with SNELL_LOCK: return _snell_key_del_impl(d)

def _snell_key_del_impl(d):
  keys=snell_keys(); k=next((x for x in keys if x["id"]==str(d.get("id",""))),None)
  if not k: return 404,{"ok":0,"msg":"Not found"}
  if any(a["key"]==k["id"] for a in snell_accts()): return 400,{"ok":0,"msg":"This key belongs to an account: delete the account first"}
  keys.remove(k); snell_keys_save(keys); snell_fw(k["port"],False); return 200,{"ok":1}

def snell_accts_save(accts):
  d=rjson(SNELLF,{}); d["accts"]=[{"name":a["name"],"port":a["port"],"psk":enc(a["psk"]),"q":a["q"],"exp":a["exp"],"lim":a["lim"],"used":a["used"],"key":a.get("key",""),"obfs":a["obfs"],"ver":a["ver"],"mode":a.get("mode","default"),"tm":a.get("tm","direct"),"en":a.get("en","A")} for a in accts]
  wjson(SNELLF,d)

def snell_acct_over(a,today=None):
  today=int(time.time()//86400) if today is None else today
  return (a["q"]>0 and a["used"]>=int(a["q"]*1073741824)) or (a["exp"]>0 and a["exp"]<=today)

def snell_acct_conf(a,c):
  return snell_conf_text(dict(c,port=a["port"],psk=a["psk"],obfs=snell_obfs_for(a["ver"],a["obfs"]),ver=a["ver"],mode=a.get("mode","default")))

def snell_acct_write(a,c):
  os.makedirs(SNELL_DIR,exist_ok=True); os.chmod(SNELL_DIR,0o750); cmd(["chgrp","nogroup",SNELL_DIR])
  p="%s/%s.conf"%(SNELL_DIR,a["name"]); old=os.umask(0o027)
  try: open(p,"w").write(snell_acct_conf(a,c))
  finally: os.umask(old)
  cmd(["chgrp","nogroup",p]); os.chmod(p,0o640)
  vp="%s/%s.ver"%(SNELL_DIR,a["name"]); open(vp,"w").write(a["ver"]+"\n"); os.chmod(vp,0o644)       # tells sshplus-snell-run which binary to start

def snell_acct_free_port(accts,keys=None):
  taken={a["port"] for a in accts}|{k["port"] for k in (snell_keys() if keys is None else keys)}|set(listen_ports())
  for p in SNELL_PORTS:
    if p not in taken and not snell_port_taken(p) and p!=snell_cfg()["port"]: return p
  return 0

SNELL_LOCK=threading.RLock()                      # every read-modify-write of snell.json goes through this lock (the monitor loop runs in its own thread)

def snell_unit_info(accts):
  # one systemctl call for all accounts: name -> {"active": bool, "bytes": int | None} (bytes = IP accounting in + out of the process)
  units=[SNELL_UNIT+a["name"]+".service" for a in accts]
  if not units: return {}
  _,o,_=cmd(["systemctl","show","-p","Id","-p","ActiveState","-p","IPIngressBytes","-p","IPEgressBytes"]+units,30)
  info={}
  for blk in o.split("\n\n"):
    v=dict(l.split("=",1) for l in blk.splitlines() if "=" in l)
    m=re.match(r"^"+re.escape(SNELL_UNIT)+r"(.+)\.service\Z",v.get("Id",""))
    if not m: continue
    try: ib,eb=int(v["IPIngressBytes"]),int(v["IPEgressBytes"]); b=ib+eb if max(ib,eb)<1<<62 else None      # "not set" is the maximum value
    except (KeyError,ValueError): b=None
    info[m.group(1)]={"active":v.get("ActiveState")=="active","bytes":b}
  return info

def snell_ips_by_port(text=None):
  # one `ss` call: local port -> distinct client addresses, in the order the kernel lists them
  if text is None: _,text,_=cmd(["ss","-tnH","state","established"],15)
  m={}
  for l in text.splitlines():
    f=l.split()
    if len(f)<4: continue
    lp=f[2].rpartition(":")[2]; ip=f[3].rpartition(":")[0].strip("[]").replace("::ffff:","")
    if lp.isdigit() and ip:
      ips=m.setdefault(int(lp),[])
      if ip not in ips: ips.append(ip)
  return m

def snell_client_ips(port): return snell_ips_by_port().get(port,[])

def ip_sort_key(i):
  try: v=ipaddress.ip_address(i); return (v.version,int(v))
  except ValueError: return (9,0)

def snell_limit_victims(ips,seen,lim):
  # keep the `lim` addresses seen first, return the rest (newest first-sighting) to be cut; a tie (addresses first seen in the same pass) is broken by the
  # numeric address, so the choice is stable
  order=sorted(ips,key=lambda i:(seen.get(i,1<<62),ip_sort_key(i))); return order[max(1,lim):]

SNELL_SEEN_F="/run/sshplus-ipseen-snell.json"; RL_SEEN_F="/run/sshplus-ipseen-reality.json"
def ipseen_load(path):
  # first-seen times of client addresses survive a restart of the panel (they live in /run: gone at reboot, when every connection is new anyway);
  # without them every connected address would be "new" after a restart and the cut address could be an old, working device
  try:
    d=json.load(open(path))
    return {str(n):{str(i):float(t) for i,t in m.items()} for n,m in d.items() if isinstance(m,dict)}
  except (OSError,ValueError,AttributeError,TypeError): return {}

def ipseen_save(path,d):
  try: wjson(path,{n:m for n,m in d.items() if m})
  except OSError: pass

def snell_acct_tick(a,c,info,table,now=None):
  """one pass for one account (info = snell_unit_info row, table = snell_ips_by_port): count bytes, stop/start the process, enforce the device limit.
  `a["used"]` is raised in this copy; the number of new bytes is returned so the caller can add it to the stored file under the lock."""
  n=a["name"]; unit=SNELL_UNIT+n+".service"; delta=0; b=info.get("bytes")
  if b is not None:
    prv=SNELL_LASTC.get(n); SNELL_LASTC[n]=b
    delta=(b-prv if b>=prv else b) if prv is not None else 0                               # counters restart with the process
    a["used"]+=delta
  active=bool(info.get("active"))
  if snell_acct_over(a):
    if active: cmd(["systemctl","stop",unit])
    return delta
  if not active:
    snell_acct_write(a,snell_cfg()); cmd(["systemctl","start",unit]); SNELL_LASTC.pop(n,None); return delta
  ips=table.get(a["port"],[]); t=now or time.time(); seen=SNELL_SEEN.setdefault(n,{})
  for i in ips: seen.setdefault(i,t)
  for i in [i for i in seen if i not in ips]: seen.pop(i,None)
  for ip in snell_limit_victims(ips,seen,a["lim"]):
    rc=cmd(["ss","-K","state","established","sport","=",":%d"%a["port"],"dst",ip])[0]
    SNELL_LIM["kill_ok"]=(rc==0)
  return delta

def snell_loop_once():
  if not os.path.exists(SNELL_BIN): return
  accts=snell_accts()
  if not accts: return
  if not SNELL_LIM.get("loaded"): SNELL_SEEN.update(ipseen_load(SNELL_SEEN_F)); SNELL_LIM["loaded"]=True
  c=snell_cfg(); info=snell_unit_info(accts); table=snell_ips_by_port(); deltas={}
  for a in accts:
    d=snell_acct_tick(a,c,info.get(a["name"],{}),table)
    if d>0: deltas[a["name"]]=d
  if deltas:
    with SNELL_LOCK:                                                                     # re-read: an edit or delete made meanwhile must not be overwritten
      cur=snell_accts()
      for x in cur: x["used"]+=deltas.get(x["name"],0)
      snell_accts_save(cur)
  ipseen_save(SNELL_SEEN_F,SNELL_SEEN)

def snell_loop():
  while True:
    try: snell_loop_once()
    except Exception: pass
    time.sleep(USAGE_TICK)

def snell_acct_row(a,host,table=None):
  ips=(snell_ips_by_port() if table is None else table).get(a["port"],[])
  left=max(0,a["exp"]-int(time.time()//86400)) if a["exp"] else 0
  return {"u":a["name"],"port":a["port"],"q":a["q"],"ugb":fmt_traffic(a["used"]),"exp":(datetime(1970,1,1)+timedelta(days=a["exp"])).strftime("%Y-%m-%d") if a["exp"] else "Never",
          "dl":left,"lim":a["lim"],"ips":ips,"over":snell_acct_over(a),"key":a["key"],"tm":a.get("tm","direct"),"en":a.get("en","A"),"inw":in_skipped(a.get("en"),a["port"]),"fp":snell_psk_fp(a["psk"]),"line":snell_client_line(dict(snell_cfg(),port=in_ep(a.get("en"),a["port"],host)[1],psk=a["psk"],obfs=a["obfs"],ver=a["ver"]),in_ep(a.get("en"),a["port"],host)[0]).replace("CK-Snell","CK-"+a["name"],1)}

SNELL_OBFS_HOST="www.apple.com"
SNELL_FORMATS={"clash":("yaml","Clash / Mihomo"),"stash":("yaml","Stash"),"surge":("conf","Surge / Shadowrocket"),"loon":("conf","Loon"),"line":("txt","Surge line"),"text":("txt","Plain details"),"json":("json","JSON")}

def snell_view(a,host,ver=None):
  # one account as the values every format is built from; ver = protocol version the client file should speak (3, 4 or 5)
  h=host if re.match(r"^[A-Za-z0-9.-]{1,253}\Z",host or "") else "SERVER_IP"
  return {"name":a["name"],"label":"CK-"+a["name"],"host":h,"port":a["port"],"psk":a["psk"],"ver":ver if ver in SNELL_VERS else a["ver"],"obfs":a["obfs"],"mode":a.get("mode","default")}

def snell_psk_fp(psk):
  # first 8 hex digits of sha256(psk): lets the admin compare a client's PSK with the server's without showing either one
  # (same formula as the CK Client log line: printf %s "$PSK" | sha256sum | cut -c1-8)
  return hashlib.sha256(str(psk).encode()).hexdigest()[:8] if psk else ""

SNELL_V6_MIN_PSK=12                                                  # mihomo (snell v6): the PSK must be 12..255 bytes

def snell_wire_version(ver):
  # what a Clash-style core must be told: mihomo treats "version: 5" as 4 (same wire protocol; v5's QUIC mode is not implemented there) and older cores
  # reject 5 altogether, so the YAML says 4 for a v5 key. Surge-style lines keep 5.
  return "4" if ver=="5" else ver

def snell_obfs_for(ver,obfs):
  # v6 replaced the simple-obfs layer by PSK-derived traffic shaping: no obfs there (mihomo refuses "version 6 + obfs")
  return "off" if ver=="6" else obfs

def snell_clash_yaml(a,host,ver=None,stash=False):
  # Clash / Mihomo profile (the layout people already use for Snell); Stash reads the same YAML
  v=snell_view(a,host,ver); v["ver"]=snell_wire_version(v["ver"]); v["obfs"]=snell_obfs_for(v["ver"],v["obfs"])
  t="# CK.VPN Snell profile for %s (%s). Snell v4/v5 support depends on the client core version.\nproxies:\n  - name: \"%s\"\n    type: snell\n    server: %s\n    port: %d\n    psk: %s\n"%(v["name"],"Stash" if stash else "Clash / Mihomo",v["label"],v["host"],v["port"],v["psk"])
  if v["obfs"]!="off": t+="    obfs-opts:\n      mode: %s\n      host: %s\n"%(v["obfs"],SNELL_OBFS_HOST)
  if v["ver"]=="6" and v.get("mode","default")!="default": t+="    mode: %s\n"%v["mode"]          # mihomo: v6 only, must match the server's mode
  return t+"    version: %s\n\nproxy-groups:\n  - name: \"PROXY\"\n    type: select\n    proxies:\n      - \"%s\"\n\nrules:\n  - MATCH,PROXY\n"%(v["ver"],v["label"])

def snell_surge_conf(a,host,ver=None):
  v=snell_view(a,host,ver); v["obfs"]=snell_obfs_for(v["ver"],v["obfs"]); ob=", obfs=%s, obfs-host=%s"%(v["obfs"],SNELL_OBFS_HOST) if v["obfs"]!="off" else ""
  return "# CK.VPN Snell profile for %s (Surge; Shadowrocket reads the same lines)\n[Proxy]\n%s = snell, %s, %d, psk=%s, version=%s%s\n\n[Proxy Group]\nPROXY = select, %s\n\n[Rule]\nFINAL,PROXY\n"%(v["name"],v["label"],v["host"],v["port"],v["psk"],v["ver"],ob,v["label"])

def snell_loon_line(a,host,ver=None):
  v=snell_view(a,host,ver); v["obfs"]=snell_obfs_for(v["ver"],v["obfs"]); ob=",obfs-name=%s,obfs-host=%s"%(v["obfs"],SNELL_OBFS_HOST) if v["obfs"]!="off" else ""
  return "%s = Snell,%s,%d,psk=%s,version=%s%s\n"%(v["label"],v["host"],v["port"],v["psk"],v["ver"],ob)

def snell_text(a,host,ver=None):
  v=snell_view(a,host,ver); v["obfs"]=snell_obfs_for(v["ver"],v["obfs"])
  note="UDP: %s"%("not supported by Snell v1/v2" if v["ver"] in ("1","2") else "supported (v3 and later)")
  if v["ver"]=="5": note+="\nClash-style cores: write version 4 (v5 is the same wire protocol)"
  if v["ver"]=="6": note+="\nv6: no obfs layer; PSK 12-255 bytes; mode %s (must match the server); only v6 clients can connect"%v.get("mode","default")
  return "CK.VPN Snell account %s\nServer : %s\nPort   : %d\nPSK    : %s\nVersion: %s\nObfs   : %s%s\n%s\n"%(v["name"],v["host"],v["port"],v["psk"],v["ver"],v["obfs"],(" (host %s)"%SNELL_OBFS_HOST) if v["obfs"]!="off" else "",note)

def snell_json(a,host,ver=None):
  v=snell_view(a,host,ver); v["obfs"]=snell_obfs_for(v["ver"],v["obfs"])
  d={"name":v["label"],"type":"snell","server":v["host"],"port":v["port"],"psk":v["psk"],"version":int(v["ver"]),"obfs":v["obfs"]}
  if v["ver"]=="6": d["mode"]=v.get("mode","default")
  if v["obfs"]!="off": d["obfs-host"]=SNELL_OBFS_HOST
  return json.dumps(d,indent=2)+"\n"

def snell_acct_file(name,fmt,host,ver=None):
  a=next((x for x in snell_accts() if x["name"]==name),None)
  if not a or fmt not in SNELL_FORMATS: return None
  h=host if re.match(r"^[A-Za-z0-9.-]{1,253}\Z",host or "") else (pub_ip()[0] or "SERVER_IP")
  h,pt=in_ep(a.get("en"),a["port"],h); a=dict(a,port=pt)
  ext=SNELL_FORMATS[fmt][0]
  if fmt=="clash": t=snell_clash_yaml(a,h,ver)
  elif fmt=="stash": t=snell_clash_yaml(a,h,ver,True)
  elif fmt=="surge": t=snell_surge_conf(a,h,ver)
  elif fmt=="loon": t=snell_loon_line(a,h,ver)
  elif fmt=="text": t=snell_text(a,h,ver)
  elif fmt=="json": t=snell_json(a,h,ver)
  else: t=snell_client_line(dict(snell_cfg(),port=a["port"],psk=a["psk"],obfs=a["obfs"],ver=snell_view(a,h,ver)["ver"]),h).replace("CK-Snell","CK-"+a["name"],1)+"\n"
  return t,"ck-%s%s.%s"%(name,"" if fmt in ("clash","line","text","json") else "-"+fmt,ext)

def parse_tcp_frame(buf,hatype,proto,pkttype,port):
  # one captured frame -> (client ip, client port, direction "c2s"/"s2c", payload bytes, flags) for IPv4 TCP to/from local `port`, else None
  if hatype==1:
    if proto!=0x0800 or len(buf)<14+40: return None
    ip=buf[14:]
  else:
    if not buf or buf[0]>>4!=4: return None
    ip=buf
  ihl=(ip[0]&15)*4
  if len(ip)<ihl+20 or ip[9]!=6 or ip[6]&0x1f or ip[7]: return None
  tl=ip[ihl:]; sp=(tl[0]<<8)|tl[1]; dp=(tl[2]<<8)|tl[3]; off=(tl[12]>>4)*4; fl=tl[13]
  ln=max(0,((ip[2]<<8)|ip[3])-ihl-off)
  src=".".join(map(str,ip[12:16])); dst=".".join(map(str,ip[16:20]))
  if pkttype==0 and dp==port: return (src,sp,"c2s",ln,fl)
  if pkttype==4 and sp==port: return (dst,dp,"s2c",ln,fl)
  return None

def snell_capture(port,secs=10):
  # records the TCP packets to/from one Snell port (headers only, no payload is read) and says, per client connection, how far the conversation went
  secs=min(max(int(secs),3),20)
  try: sk=socket.socket(socket.AF_PACKET,socket.SOCK_RAW,socket.htons(3)); sk.settimeout(0.4)
  except Exception as e: return 500,{"ok":0,"msg":"Packet capture is not available: "+str(e)[:80]}
  agg={}; end=time.time()+secs
  try:
    while time.time()<end:
      try: buf,a=sk.recvfrom(65535)
      except socket.timeout: continue
      if a[0]=="lo": continue
      r=parse_tcp_frame(buf,a[3],a[1],a[2],port)
      if not r: continue
      ip,cp,d,ln,fl=r; e=agg.setdefault((ip,cp),{"syn":False,"c2s":0,"s2c":0,"fin_srv":False,"rst_srv":False,"pk_c2s":0,"pk_s2c":0})
      e[d]+=ln; e["pk_"+d]+=1
      if d=="c2s" and fl&2: e["syn"]=True
      if d=="s2c" and fl&1: e["fin_srv"]=True
      if d=="s2c" and fl&4: e["rst_srv"]=True
  finally: sk.close()
  rows=[dict(ip=k[0],port=k[1],**v) for k,v in agg.items()]; rows.sort(key=lambda r:-(r["c2s"]+r["s2c"]))
  return 200,{"ok":1,"secs":secs,"conns":len(rows),"verdict":snell_verdict(rows),"rows":rows[:20]}

SNELL_V4_FIRST_FLIGHT=256                                            # mihomo: a v4+ client opens with 256..511 random padding bytes before the request header

def snell_client_generation(c2s,obfs):
  # Heuristic from the open source clients: with obfs off, a v1-v3 request (salt + two AEAD blocks + host) is under ~150 bytes, a v4/v5/v6 first flight is padded to >= 256.
  # With obfs on (TLS / HTTP framing) the size says nothing, so no guess is made.
  if obfs!="off" or c2s<=0: return ""
  return "v4+" if c2s>=SNELL_V4_FIRST_FLIGHT else "v1-v3"

def snell_ver_class(ver): return "v4+" if ver in ("4","5","6") else "v1-v3"

def snell_psk_mismatch(lines):
  # open-snell: "message authentication failed"; Surge's official server (v4/v5): "<WARN> Decryption failed, from: <ip>".
  # Both mean: the connection was read but could not be decrypted (wrong PSK, or a record layer that does not match the server's version)
  return any("message authentication failed" in l or "Decryption failed" in l for l in lines)

def snell_server_log(name):
  # last server log lines of an account's process; open-snell prints handshake failures, the official server prints nothing
  _,o,_=cmd(["journalctl","-u",SNELL_UNIT+name+".service","-n","20","--no-pager","-o","cat"])
  return [l[:160] for l in o.splitlines() if re.search(r"handshake|fail|error|auth",l,re.I)][-5:]

def snell_verdict(rows):
  # plain-language reading of a capture (an interpretation, not proof)
  if not rows: return "none"                                   # nothing reached the port: the client did not connect (or something in between blocks it)
  if any(r["s2c"]>0 for r in rows): return "answered"          # the server sent data back: the handshake got a reply
  if any(r["c2s"]>0 for r in rows): return "silent"            # the client sent data, the server stayed silent: PSK / obfs / protocol version do not match
  return "no_data"                                             # TCP connected but the client sent nothing

def snell_capture_api(d):
  a=next((x for x in snell_accts() if x["name"]==str(d.get("u",""))),None)
  port=a["port"] if a else (snell_cfg()["port"] if str(d.get("u",""))=="" else 0)
  if not port: return 404,{"ok":0,"msg":"Not found"}
  c,r=snell_capture(port,d.get("secs",10))
  if c==200 and a:
    top=max([x["c2s"] for x in r.get("rows",[])]+[0]); g=snell_client_generation(top,snell_obfs_for(a["ver"],a["obfs"]))
    r["fp"]=snell_psk_fp(a["psk"]); r["client_gen"]=g; r["key_gen"]=snell_ver_class(a["ver"]); r["gen_mismatch"]=bool(g and g!=r["key_gen"])
    r["log"]=snell_server_log(a["name"])
    if snell_psk_mismatch(r["log"]): r["verdict"]="psk"                                  # open-snell logs "message authentication failed" when the PSK (or the obfs) is wrong
  return c,r

SNELL_SYSTEMD="/etc/systemd/system"
def snell_dropin(name): return "%s/sshplus-snell@%s.service.d/tunnel.conf"%(SNELL_SYSTEMD,name)

def snell_tun_apply(name,tm):
  # a tunnel account's process runs as the system user sshplus-tun (the tunnel script marks that user's outgoing connections); the config stays readable through group nogroup
  p=snell_dropin(name)
  if tm=="tunnel":
    tun_user_ensure(); os.makedirs(os.path.dirname(p),exist_ok=True)
    open(p,"w").write("# written by the CK.VPN panel: this account leaves through the tunnel\n[Service]\nUser=%s\nSupplementaryGroups=nogroup\n"%TUN_USER)
  else:
    try: os.remove(p)
    except OSError: pass
    try: os.rmdir(os.path.dirname(p))
    except OSError: pass
  cmd(["systemctl","daemon-reload"])
  if tm=="tunnel" and os.path.exists(TNET): cmd([TNET,"mark"])

def snell_acct_save(d):
  with SNELL_LOCK: return _snell_acct_save_impl(d)

def _snell_acct_save_impl(d):
  n=str(d.get("u","")).strip(); edit=bool(d.get("edit")); accts=snell_accts(); a=next((x for x in accts if x["name"]==n),None); c=snell_cfg()
  if not os.path.exists(SNELL_BIN): return 400,{"ok":0,"msg":"snell-server is not installed (Snell tab > Install)"}
  if edit and not a: return 404,{"ok":0,"msg":"Not found"}
  if not edit:
    if not SNELL_NAME_RE.match(n): return 400,{"ok":0,"msg":"Name: letters, digits, _ and - (starts with a letter, max 24)"}
    if a: return 400,{"ok":0,"msg":"An account with this name exists"}
    kid=str(d.get("key","")); keys=snell_keys()
    if kid:
      k=next((x for x in keys if x["id"]==kid),None)
      if not k: return 400,{"ok":0,"msg":"Key not found"}
      if any(x["key"]==kid for x in accts): return 400,{"ok":0,"msg":"This key already has an account; choose a free key"}
    else:                                                                    # no key chosen: make a fresh one with the default settings
      rc,r=snell_key_add({"obfs":snell_cfg()["obfs"],"ver":snell_cfg()["ver"]})
      if rc!=200: return rc,r
      k=next(x for x in snell_keys() if x["id"]==r["id"])
    a={"name":n,"port":k["port"],"psk":k["psk"],"q":0.0,"exp":0,"lim":1,"used":0,"key":k["id"],"obfs":k["obfs"],"ver":k["ver"],"mode":k.get("mode","default"),"tm":"direct","en":"A"}; accts.append(a)
  old_tm=a.get("tm","direct"); new_tm=tm_norm(d["tm"]) if "tm" in d else old_tm
  if new_tm=="tunnel" and not tun_conf_ok(): return 400,{"ok":0,"msg":TUN_NEED_MSG}
  a["tm"]=new_tm
  old_en=a.get("en","A"); new_en,er=en_check(d,old_en)
  if er: return er
  a["en"]=new_en
  newk=str(d.get("key","")) if edit else ""
  if newk and newk!=a["key"]:                                                # move the account to another free key (new port and PSK)
    k=next((x for x in snell_keys() if x["id"]==newk),None)
    if not k: return 400,{"ok":0,"msg":"Key not found"}
    if any(x["key"]==newk for x in accts): return 400,{"ok":0,"msg":"This key already has an account; choose a free key"}
    if not a["key"]: snell_fw(a["port"],False)                               # an account of v1.9.1 owned its port; a key keeps its (open) port
    a.update(port=k["port"],psk=k["psk"],obfs=k["obfs"],ver=k["ver"],key=k["id"],mode=k.get("mode","default")); SNELL_SEEN.pop(n,None); SNELL_LASTC.pop(n,None)
  try:
    if str(d.get("q","")).strip()!="": a["q"]=min(max(float(d["q"]),0.0),100000.0)
    if str(d.get("l","")).strip()!="": a["lim"]=min(max(int(float(d["l"])),1),50)
    days=int(float(d.get("d") or 0))
  except (ValueError,TypeError): return 400,{"ok":0,"msg":"Invalid number"}
  if not edit and days<=0: days=30
  if days>0: a["exp"]=int(time.time()//86400)+min(days,36500)
  if edit and d.get("never"): a["exp"]=0
  if d.get("rst"): a["used"]=0; SNELL_LASTC.pop(n,None)
  snell_accts_save(accts); snell_acct_write(a,c)
  if new_en!=old_en: rev_resync()
  if new_tm!=old_tm or (not edit and new_tm=="tunnel"): snell_tun_apply(n,new_tm)                 # before the (re)start: the unit's user changes
  if not edit and not a["key"]: snell_fw(a["port"],True)
  if not snell_acct_over(a): cmd(["systemctl","restart" if edit else "start",SNELL_UNIT+n+".service"],60)
  else: cmd(["systemctl","stop",SNELL_UNIT+n+".service"])
  return 200,{"ok":1,"u":n}

def snell_acct_del(d):
  with SNELL_LOCK: return _snell_acct_del_impl(d)

def _snell_acct_del_impl(d):
  n=str(d.get("u","")); accts=snell_accts(); a=next((x for x in accts if x["name"]==n),None)
  if not a: return 404,{"ok":0,"msg":"Not found"}
  cmd(["systemctl","disable","--now",SNELL_UNIT+n+".service"],60)
  if not a.get("key"): snell_fw(a["port"],False)                              # accounts made before keys existed own their port; a key keeps its (open) port for the next account
  for ext in ("conf","ver"):
    try: os.remove("%s/%s.%s"%(SNELL_DIR,n,ext))
    except OSError: pass
  if a.get("tm")=="tunnel": snell_tun_apply(n,"direct")
  accts.remove(a); snell_accts_save(accts); SNELL_LASTC.pop(n,None); SNELL_SEEN.pop(n,None)
  return 200,{"ok":1}


# ---------- AmneziaWG 3.1: obfuscated WireGuard (UDP), own interface awg0; one WireGuard peer per account (volume, expiry, 1 key = 1 device) ----------
# Opt-in: nothing is installed or opened until the admin presses "Install" / "Enable". SSH, Dropbear, UDPGW and Snell are not touched.
# Key names and formats checked in the source of amnezia-vpn/amneziawg-tools (config.c): Jc Jmin Jmax S1-S4 H1-H4 (u32 ranges) I1-I5 HeaderProtectionKey
# ContentPaddingAddition (u16 range); the 3.1 profile values follow the (third-party) bivlked/amneziawg-installer documentation.
AWGF="/etc/SSHPlus/awg.json"; AWG_CONF="/etc/SSHPlus/awg0.conf"; AWG_ENV="/etc/SSHPlus/awg.env"; AWG_DEV="awg0"; AWG_NET="10.77.0."
AWG_MTU=1280
AWGS={"run":False,"steps":[],"ok":None}; AWGL=threading.Lock(); AWG_LOCK=threading.RLock(); AWG_LASTC={}
AWG_PROFILES=("3.1","2.0")
AWG_NAME_RE=re.compile(r"^[A-Za-z][A-Za-z0-9_-]{0,23}\Z"); AWG_B64_RE=re.compile(r"^[A-Za-z0-9+/]{43}=\Z")
AWG_RNG_RE=re.compile(r"^(\d{1,10})(?:-(\d{1,10}))?\Z")
AWG_CPS_RE=re.compile(r"^(<(b 0x[0-9A-Fa-f]{2,400}|r \d{1,4}|rc \d{1,4}|rd \d{1,4}|t)>){1,16}\Z")
AWG_FORMATS={"conf":("conf","AmneziaWG / WireGuard config"),"text":("txt","Plain details"),"json":("json","JSON")}

def awg_rng(t):
  m=AWG_RNG_RE.match(str(t).strip())
  if not m: return None
  lo=int(m.group(1)); hi=int(m.group(2)) if m.group(2) is not None else lo
  return (lo,hi) if lo<=hi else None

def awg_params_new(profile="3.1",hpk=""):
  # profile 3.1: header protection key, H1-H4 = 1-4, S3/S4 from 12, ContentPaddingAddition 32-128. profile 2.0: random non-overlapping H ranges, S3 from 8, S4 from 4
  import random
  r=random.SystemRandom(); v31=profile=="3.1"
  jmin=r.randint(40,89); jmax=jmin+r.randint(50,250)
  while True:
    s1=r.randint(15,150); s2=r.randint(15,150)
    if s1+56!=s2: break
  while True:
    s3=r.randint(12 if v31 else 8,55)
    if s3!=s2+28: break
  while True:
    s4=r.randint(12 if v31 else 4,27)
    if s4!=16: break
  if v31: h=["1","2","3","4"]
  else:
    n=sorted(r.sample(range(5,2147483647),8)); h=["%d-%d"%(n[0],n[1]),"%d-%d"%(n[2],n[3]),"%d-%d"%(n[4],n[5]),"%d-%d"%(n[6],n[7])]
    r.shuffle(h)
  return {"jc":r.randint(3,6),"jmin":jmin,"jmax":jmax,"s1":s1,"s2":s2,"s3":s3,"s4":s4,"h1":h[0],"h2":h[1],"h3":h[2],"h4":h[3],
          "i1":"","hpk":hpk if v31 else "","cpa":"32-128" if v31 else ""}

def awg_params_ok(p,profile="3.1"):
  # (clean params, error)
  if profile not in AWG_PROFILES: return None,"Unknown profile"
  v31=profile=="3.1"
  try: v={k:int(p[k]) for k in ("jc","jmin","jmax","s1","s2","s3","s4")}
  except Exception: return None,"Invalid obfuscation parameters"
  if not 0<=v["jc"]<=122: return None,"Jc must be 0..122 (amneziawg-go clients crash above that)"
  if not 0<=v["jmin"]<v["jmax"]<=1280: return None,"Jmin must be below Jmax and Jmax at most 1280"
  lo=12 if v31 else 0
  if not (lo<=v["s1"]<=1132 and lo<=v["s2"]<=1188 and lo<=v["s3"]<=1188 and lo<=v["s4"]<=1188): return None,"S1..S4 out of range (3.1 needs at least 12: the header key's nonce comes from them)"
  if v["s1"]+56==v["s2"]: return None,"S1+56 must differ from S2"
  if v["s3"]==v["s2"]+28: return None,"S3 must differ from S2+28"
  if v["s4"]==16: return None,"S4 must not be 16"
  hs=[]
  for k in ("h1","h2","h3","h4"):
    g=awg_rng(p.get(k,""))
    if not g or g[1]>4294967295 or g[0]<1: return None,"H1..H4 must be numbers or lo-hi ranges between 1 and 4294967295"
    if not v31 and g[0]<5: return None,"In the 2.0 profile H1..H4 start at 5"
    hs.append(g); v[k]="%d"%g[0] if g[0]==g[1] else "%d-%d"%g
  for i in range(4):
    for j in range(i+1,4):
      if hs[i][0]<=hs[j][1] and hs[j][0]<=hs[i][1]: return None,"H1..H4 must not overlap"
  v["i1"]=str(p.get("i1","") or "").strip()
  if v["i1"] and not AWG_CPS_RE.match(v["i1"]): return None,"I1 must use only the tags <b 0xHEX> <r N> <rc N> <rd N> <t>"
  v["hpk"]=str(p.get("hpk","") or "").strip(); v["cpa"]=str(p.get("cpa","") or "").strip()
  if v31:
    if not AWG_B64_RE.match(v["hpk"]): return None,"HeaderProtectionKey must be a 32-byte base64 key (awg genkey)"
    if v["cpa"]:
      g=awg_rng(v["cpa"])
      if not g or g[1]>65535: return None,"ContentPaddingAddition must be N or lo-hi (0..65535)"
  else: v["hpk"]=""; v["cpa"]=""
  return v,""

def awg_cfg():
  d=rjson(AWGF,{}); profile=d.get("profile") if d.get("profile") in AWG_PROFILES else "3.1"
  p,_=awg_params_ok(d.get("params") or {},profile)
  peers=[]
  for x in d.get("peers",[]):
    if not isinstance(x,dict) or not AWG_NAME_RE.match(str(x.get("name",""))) or not AWG_B64_RE.match(str(x.get("pub",""))): continue
    if not re.match(r"^10\.77\.0\.\d{1,3}\Z",str(x.get("ip",""))): continue
    try: peers.append({"name":x["name"],"pub":x["pub"],"priv":str(x.get("priv","")),"ip":x["ip"],"q":max(0.0,float(x.get("q",0) or 0)),
                       "exp":int(x.get("exp",0) or 0),"used":int(x.get("used",0) or 0),"tm":tm_norm(x.get("tm")),"en":en_norm(x.get("en"))})
    except (ValueError,TypeError): continue
  return {"port":to_port(d.get("port")),"on":bool(d.get("on")),"profile":profile,"params":p,"spub":str(d.get("spub","")),"spriv":str(d.get("spriv","")),"peers":peers}

def awg_save(c):
  wjson(AWGF,{"port":c["port"],"on":c["on"],"profile":c["profile"],"params":c["params"],"spub":c["spub"],"spriv":c["spriv"],"peers":c["peers"]})

def awg_bin(): return shutil.which("awg",path=ENV["PATH"]) or ""
def awg_module(): return cmd(["modinfo","amneziawg"])[0]==0
def awg_userspace(): return bool(shutil.which("amneziawg-go",path=ENV["PATH"]))

def awg_kernel_ok31():
  # the 3.1 profile needs a third-line module: x86_64 / ARM64 with kernel 6.7 or newer (installer documentation); older kernels get 2.0
  m=re.match(r"^(\d+)\.(\d+)",cmd(["uname","-r"])[1] or "")
  return bool(m) and (int(m.group(1)),int(m.group(2)))>=(6,7)

def awg_genkey():
  r=subprocess.run([awg_bin(),"genkey"],capture_output=True,text=True,env=ENV,timeout=15); k=r.stdout.strip()
  return (k,"") if r.returncode==0 and AWG_B64_RE.match(k) else ("","awg genkey failed")

def awg_keypair():
  pr,er=awg_genkey()
  if er: return "","",er
  r=subprocess.run([awg_bin(),"pubkey"],input=pr+"\n",capture_output=True,text=True,env=ENV,timeout=15); pub=r.stdout.strip()
  if r.returncode!=0 or not AWG_B64_RE.match(pub): return "","","awg pubkey failed"
  return pr,pub,""

def awg_ip_next(peers):
  used={x.get("ip") for x in peers}
  for i in range(2,254):
    if AWG_NET+str(i) not in used: return AWG_NET+str(i)
  return ""

def awg_over(x,today=None):
  today=int(time.time()//86400) if today is None else today
  return (x["q"]>0 and x["used"]>=int(x["q"]*1073741824)) or (x["exp"]>0 and x["exp"]<=today)

def awg_obf(p,profile):
  t="Jc = %d\nJmin = %d\nJmax = %d\nS1 = %d\nS2 = %d\nS3 = %d\nS4 = %d\nH1 = %s\nH2 = %s\nH3 = %s\nH4 = %s\n"%(p["jc"],p["jmin"],p["jmax"],p["s1"],p["s2"],p["s3"],p["s4"],p["h1"],p["h2"],p["h3"],p["h4"])
  if p.get("i1"): t+="I1 = %s\n"%p["i1"]
  if profile=="3.1":
    t+="HeaderProtectionKey = %s\n"%p["hpk"]
    if p.get("cpa"): t+="ContentPaddingAddition = %s\n"%p["cpa"]
  return t

AWG_TUNLIST="/etc/SSHPlus/awg-tun.list"
def awg_tun_ok(c):
  return True if not any(x.get("tm")=="tunnel" for x in c["peers"]) else (tun_conf_ok() and tun_table_ok())

def awg_blocked(x,tun_ok): return x.get("tm")=="tunnel" and not tun_ok          # fail-closed: a tunnel account never leaves through this server's own address

def awg_tun_sync(c): tun_list_sync(c)

def awg_server_conf(c,today=None,tun_ok=True):
  # for `awg setconf`; accounts that are over their volume / date are left out (no handshake is possible for them)
  t="[Interface]\nPrivateKey = %s\nListenPort = %d\n"%(dec(c["spriv"]),c["port"])+awg_obf(c["params"],c["profile"])
  for x in c["peers"]:
    if not awg_over(x,today) and not awg_blocked(x,tun_ok): t+="\n[Peer]\n# %s\nPublicKey = %s\nAllowedIPs = %s/32\n"%(x["name"],x["pub"],x["ip"])
  return t

def awg_client_conf(c,x,host):
  t="[Interface]\nPrivateKey = %s\nAddress = %s/32\nDNS = 1.1.1.1, 8.8.8.8\nMTU = %d\n"%(dec(x["priv"]),x["ip"],AWG_MTU)+awg_obf(c["params"],c["profile"])
  return t+"\n[Peer]\nPublicKey = %s\nEndpoint = %s:%d\nAllowedIPs = 0.0.0.0/0, ::/0\nPersistentKeepalive = 25\n"%(c["spub"],host,c["port"])

def awg_write(c):
  old=os.umask(0o077)
  try:
    open(AWG_CONF,"w").write(awg_server_conf(c,tun_ok=awg_tun_ok(c)))
    open(AWG_ENV,"w").write("AWG_PORT=%d\nAWG_MTU=%d\nAWG_NET=%s\n"%(c["port"],AWG_MTU,AWG_NET+"0/24"))
  finally: os.umask(old)

def awg_fw(port,add=True):
  k=fw_kind()
  if k=="ufw": cmd(["ufw"]+([] if add else ["delete"])+["allow",f"{port}/udp"])
  elif k=="firewalld":
    o="--add-port=%d/udp"%port if add else "--remove-port=%d/udp"%port
    cmd(["firewall-cmd","--permanent",o]); cmd(["firewall-cmd",o])
  return k

def awg_dump():
  # pub -> {"ep": endpoint ip, "hs": last handshake (epoch, 0 = never), "rx", "tx"}; None when the interface does not exist
  if not awg_bin(): return None
  rc,o,_=cmd([awg_bin(),"show",AWG_DEV,"dump"],10)
  if rc!=0: return None
  rows={}
  for i,l in enumerate(o.splitlines()):
    f=l.split("\t")
    if i==0 or len(f)<8: continue
    ep=f[2].rpartition(":")[0].strip("[]") if f[2] not in ("(none)","") else ""
    try: rows[f[0]]={"ep":ep,"hs":int(f[4]),"rx":int(f[5]),"tx":int(f[6])}
    except ValueError: continue
  return rows

def awg_peer_row(x,dump,now=None):
  now=int(time.time()) if now is None else now; r=(dump or {}).get(x["pub"],{})
  left=max(0,x["exp"]-int(now//86400)) if x["exp"] else 0
  return {"u":x["name"],"ip":x["ip"],"q":x["q"],"ugb":fmt_traffic(x["used"]),"exp":(datetime(1970,1,1)+timedelta(days=x["exp"])).strftime("%Y-%m-%d") if x["exp"] else "Never",
          "dl":left,"over":awg_over(x),"tm":x.get("tm","direct"),"en":x.get("en","A"),"inw":in_skipped(x.get("en"),awg_cfg()["port"]),"hs":(now-r["hs"]) if r.get("hs") else None,"ep":r.get("ep",""),"present":x["pub"] in (dump or {})}

def awg_state():
  c=awg_cfg(); dump=awg_dump(); up=cmd(["ip","link","show",AWG_DEV])[0]==0 if awg_bin() else False
  with AWGL: job=json.loads(json.dumps(AWGS))
  p=c["params"]; pub=None
  if p: pub={k:v for k,v in p.items() if k!="hpk"}; pub["hpk_fp"]=hashlib.sha256(p["hpk"].encode()).hexdigest()[:8] if p.get("hpk") else ""
  ver=cmd([awg_bin(),"--version"])[1][:60] if awg_bin() else ""
  return {"installed":bool(awg_bin()),"module":awg_module(),"userspace":awg_userspace(),"ver":ver,"kernel":cmd(["uname","-r"])[1],"ok31":awg_kernel_ok31(),
          "on":c["on"],"up":up,"port":c["port"],"profile":c["profile"],"params":pub,"fw":fw_kind(),"job":job,"net":AWG_NET+"0/24","mtu":AWG_MTU,
          "peers":[awg_peer_row(x,dump) for x in c["peers"]]}

def awg_install_job():
  env=dict(ENV,DEBIAN_FRONTEND="noninteractive")
  def step(label,ok,txt=""):
    with AWGL: AWGS["steps"].append({"t":label,"ok":ok,"x":txt[-300:]})
  def run(label,c,t=600):
    try: r=subprocess.run(c,capture_output=True,text=True,timeout=t,env=env); ok=r.returncode==0; out=r.stdout+r.stderr
    except Exception as e: ok=False; out=str(e)
    step(label,ok,out); return ok
  try:
    if not shutil.which("apt-get"): step("apt-get not found (Ubuntu/Debian only)",False); return
    kh="linux-headers-"+(cmd(["uname","-r"])[1] or "generic")
    for label,c,t in (("apt-get update",["apt-get","update","-qq"],300),
                      ("prerequisites (software-properties-common, gnupg2, kernel headers)",["apt-get","install","-y","-qq","software-properties-common","gnupg2",kh],900),
                      ("add the Amnezia PPA",["add-apt-repository","-y","ppa:amnezia/ppa"],120),
                      ("apt-get update (PPA)",["apt-get","update","-qq"],300)):
      if not run(label,c,t): return
    if not run("install amneziawg-dkms + amneziawg-tools",["apt-get","install","-y","-qq","amneziawg-dkms","amneziawg-tools"],1500):
      if not run("install amneziawg + amneziawg-tools (other package name)",["apt-get","install","-y","-qq","amneziawg","amneziawg-tools"],1500): return
    if not awg_bin(): step("the awg command is still missing after the install",False); return
    if not awg_module() and not awg_userspace():
      cmd(["modprobe","amneziawg"])
      if not awg_module(): step("no amneziawg kernel module for this kernel (DKMS build failed?) and no amneziawg-go",False); return
    step("AmneziaWG is installed (%s)%s"%(cmd([awg_bin(),"--version"])[1][:40],"" if awg_kernel_ok31() else "; kernel older than 6.7: only the 2.0 profile is offered"),True)
  finally:
    with AWGL: AWGS["run"]=False; AWGS["ok"]=bool(AWGS["steps"]) and all(s["ok"] for s in AWGS["steps"])

def awg_kernel_job():
  # installs a 6.7+ kernel (Ubuntu HWE) for the 3.1 profile. It never reboots: the new kernel runs after the owner restarts the server
  env=dict(ENV,DEBIAN_FRONTEND="noninteractive")
  def step(label,ok,txt=""):
    with AWGL: AWGS["steps"].append({"t":label,"ok":ok,"x":txt[-300:]})
  def run(label,c,t=1800):
    try: r=subprocess.run(c,capture_output=True,text=True,timeout=t,env=env); ok=r.returncode==0; out=r.stdout+r.stderr
    except Exception as e: ok=False; out=str(e)
    step(label,ok,out); return ok
  try:
    if not shutil.which("apt-get"): step("apt-get not found (Ubuntu/Debian only)",False); return
    if cmd(["systemd-detect-virt","-c"])[0]==0: step("this is a container: its kernel belongs to the host and cannot be changed here",False); return
    osr={}
    try:
      for l in open("/etc/os-release"):
        k,_,v=l.strip().partition("="); osr[k]=v.strip('"')
    except OSError: pass
    if osr.get("ID")!="ubuntu" or not re.match(r"^\d\d\.\d\d\Z",osr.get("VERSION_ID","")): step("automatic kernel install is for Ubuntu only: install a 6.7+ kernel yourself (Debian: backports)",False); return
    v=osr["VERSION_ID"]
    for label,c in (("dpkg --configure -a (repair an interrupted install)",["dpkg","--configure","-a"]),
                    ("apt-get update",["apt-get","update","-qq"]),
                    ("install linux-generic-hwe-%s + headers"%v,["apt-get","install","-y","-qq","-o","Dpkg::Options::=--force-confdef","-o","Dpkg::Options::=--force-confold","linux-generic-hwe-"+v,"linux-headers-generic-hwe-"+v])):
      if not run(label,c): return
    new=(cmd(["bash","-c","ls /boot/vmlinuz-* | sed 's|.*/vmlinuz-||' | sort -V | tail -n1"])[1] or "").strip()
    m=re.match(r"^(\d+)\.(\d+)",new)
    if not m or (int(m.group(1)),int(m.group(2)))<(6,7): step("newest installed kernel is %s: still older than 6.7 (this Ubuntu release has no newer HWE kernel)"%(new or "unknown"),False); return
    step("kernel %s installed. Restart the server yourself (the panel never restarts it), then install AmneziaWG here"%new,True)
  finally:
    with AWGL: AWGS["run"]=False; AWGS["ok"]=bool(AWGS["steps"]) and all(s["ok"] for s in AWGS["steps"])

def awg_kernel_install():
  with AWGL:
    if AWGS["run"]: return 200,{"ok":1,"running":True}
    AWGS.update(run=True,steps=[],ok=None)
  threading.Thread(target=awg_kernel_job,daemon=True).start()
  return 200,{"ok":1}

def awg_install():
  with AWGL:
    if AWGS["run"]: return 200,{"ok":1,"running":True}
    AWGS.update(run=True,steps=[],ok=None)
  threading.Thread(target=awg_install_job,daemon=True).start()
  return 200,{"ok":1}

def awg_udp_listeners():
  _,o,_=cmd(["ss","-lunH"],10); s=set()
  for l in o.splitlines():
    f=l.split()
    if len(f)>=4 and f[3].rpartition(":")[2].isdigit(): s.add(int(f[3].rpartition(":")[2]))
  return s

def udp_taken(pt,mine,own=0):
  # UDP: the saved ports of the other UDP protocols (AmneziaWG / WireGuard / Hysteria 2; `mine` = the asking one, its own saved port is fine), Snell v5 (QUIC next to its TCP port),
  # UDPGW (7300/7301, loopback) and any other UDP listener (`own` = the port the asking protocol currently listens on)
  for k,f in (("awg",awg_cfg),("wgu",wgu_cfg)):
    if k!=mine and f()["port"]==pt: return True
  h=hy_cfg()
  if (mine!="hy2" and pt in (h["port"],h.get("tport",0))) or (mine=="hy2" and pt==h.get("tport",0)): return True          # Hysteria 2 also keeps a second UDP port for its tunnel process
  return pt in snell_ports_used() or pt in (7300,7301) or (pt in awg_udp_listeners() and pt!=own)

def awg_port_taken(pt,own=0): return udp_taken(pt,"awg",own)

def awg_random_port():
  import random
  for _ in range(200):
    p=random.SystemRandom().randint(10000,59999)
    if p not in (51820,51821) and not awg_port_taken(p) and not snell_port_taken(p): return p
  return 0

def awg_toggle(d):
  with AWG_LOCK: return _awg_toggle_impl(d)

def _awg_toggle_impl(d):
  c=awg_cfg()
  if not d.get("on"):
    cmd(["systemctl","disable","--now","sshplus-awg"],60)
    if c["on"] and c["port"]: awg_fw(c["port"],False)
    c["on"]=False; awg_save(c); return 200,dict(awg_state(),ok=1)
  if not awg_bin(): return 400,{"ok":0,"msg":"AmneziaWG is not installed (press Install first)"}
  profile=str(d.get("profile") or c["profile"] or "3.1")
  if profile not in AWG_PROFILES: return 400,{"ok":0,"msg":"Unknown profile"}
  if profile=="3.1" and not awg_kernel_ok31(): return 400,{"ok":0,"msg":"The 3.1 profile needs kernel 6.7 or newer (this one is %s): use the 2.0 profile"%(cmd(["uname","-r"])[1])}
  pt=to_port(d.get("port")) or c["port"] or awg_random_port()
  if not pt: return 400,{"ok":0,"msg":"No free UDP port found"}
  if pt<1024 or awg_port_taken(pt,c["port"] if c["on"] else 0): return 400,{"ok":0,"msg":"Port must be 1024 or higher and not used by another UDP listener, Snell or UDPGW"}
  if c["on"] and pt!=c["port"]: awg_fw(c["port"],False)
  regen=profile!=c["profile"] or not c["params"]
  if regen:
    hpk=""
    if profile=="3.1":
      hpk,er=awg_genkey()
      if er: return 500,{"ok":0,"msg":er}
    c["params"]=awg_params_new(profile,hpk)
  c["profile"]=profile; c["port"]=pt
  if not c["spriv"]:
    pr,pub,er=awg_keypair()
    if er: return 500,{"ok":0,"msg":er}
    c["spriv"]=enc(pr); c["spub"]=pub
  c["on"]=True; awg_save(c); awg_write(c); awg_fw(pt,True)
  cmd(["systemctl","enable","sshplus-awg"]); cmd(["systemctl","restart","sshplus-awg"],60); time.sleep(2)
  if cmd(["systemctl","is-active","sshplus-awg"])[0]!=0:
    _,j,_=cmd(["journalctl","-u","sshplus-awg","-n","6","--no-pager","-o","cat"])
    return 500,dict(awg_state(),ok=0,msg="AmneziaWG did not start: "+j[-250:])
  return 200,dict(awg_state(),ok=1,regenerated=regen)

def awg_params_regen():
  with AWG_LOCK:
    c=awg_cfg()
    if not c["spub"]: return 400,{"ok":0,"msg":"Enable AmneziaWG once first"}
    hpk=""
    if c["profile"]=="3.1":
      hpk,er=awg_genkey()
      if er: return 500,{"ok":0,"msg":er}
    c["params"]=awg_params_new(c["profile"],hpk); awg_save(c); awg_write(c)
    if c["on"]: cmd(["systemctl","restart","sshplus-awg"],60)
    return 200,dict(awg_state(),ok=1)

def awg_peer_apply(c,x):
  # make the running interface follow the account: over volume / date = peer removed, otherwise present
  if not awg_bin() or cmd(["ip","link","show",AWG_DEV])[0]!=0: return
  if awg_over(x) or awg_blocked(x,awg_tun_ok(c)): cmd([awg_bin(),"set",AWG_DEV,"peer",x["pub"],"remove"])
  else: cmd([awg_bin(),"set",AWG_DEV,"peer",x["pub"],"allowed-ips",x["ip"]+"/32"])

def awg_peer_save(d):
  with AWG_LOCK: return _awg_peer_save_impl(d)

def _awg_peer_save_impl(d):
  c=awg_cfg(); n=str(d.get("u","")).strip(); edit=bool(d.get("edit")); x=next((y for y in c["peers"] if y["name"]==n),None)
  if not awg_bin(): return 400,{"ok":0,"msg":"AmneziaWG is not installed (AmneziaWG tab > Install)"}
  if not c["params"] or not c["spub"]: return 400,{"ok":0,"msg":"Enable AmneziaWG once first (AmneziaWG tab)"}
  if edit and not x: return 404,{"ok":0,"msg":"Not found"}
  if not edit:
    if not AWG_NAME_RE.match(n): return 400,{"ok":0,"msg":"Name: letters, digits, _ and - (starts with a letter, max 24)"}
    if x: return 400,{"ok":0,"msg":"An account with this name exists"}
    ip=awg_ip_next(c["peers"])
    if not ip: return 400,{"ok":0,"msg":"No free address left"}
    pr,pub,er=awg_keypair()
    if er: return 500,{"ok":0,"msg":er}
    x={"name":n,"pub":pub,"priv":enc(pr),"ip":ip,"q":0.0,"exp":0,"used":0,"tm":"direct","en":"A"}; c["peers"].append(x)
  elif d.get("newkey"):
    pr,pub,er=awg_keypair()
    if er: return 500,{"ok":0,"msg":er}
    if awg_bin() and cmd(["ip","link","show",AWG_DEV])[0]==0: cmd([awg_bin(),"set",AWG_DEV,"peer",x["pub"],"remove"])
    x["pub"]=pub; x["priv"]=enc(pr); AWG_LASTC.pop(n,None)
  if "tm" in d:
    if tm_norm(d["tm"])=="tunnel" and not tun_conf_ok(): return 400,{"ok":0,"msg":TUN_NEED_MSG}
    x["tm"]=tm_norm(d["tm"])
  old_en=x.get("en","A"); new_en,er=en_check(d,old_en)
  if er: return er
  x["en"]=new_en
  try:
    if str(d.get("q","")).strip()!="": x["q"]=min(max(float(d["q"]),0.0),100000.0)
    days=int(float(d.get("d") or 0))
  except (ValueError,TypeError): return 400,{"ok":0,"msg":"Invalid number"}
  if not edit and days<=0: days=30
  if days>0: x["exp"]=int(time.time()//86400)+min(days,36500)
  if edit and d.get("never"): x["exp"]=0
  if d.get("rst"): x["used"]=0; AWG_LASTC.pop(n,None)
  awg_save(c); awg_write(c); awg_tun_sync(c); awg_peer_apply(c,x)
  if new_en!=old_en: rev_resync()
  return 200,{"ok":1,"u":n}

def awg_peer_del(d):
  with AWG_LOCK:
    c=awg_cfg(); x=next((y for y in c["peers"] if y["name"]==str(d.get("u",""))),None)
    if not x: return 404,{"ok":0,"msg":"Not found"}
    c["peers"].remove(x); awg_save(c); awg_write(c); awg_tun_sync(c); AWG_LASTC.pop(x["name"],None)
    if awg_bin() and cmd(["ip","link","show",AWG_DEV])[0]==0: cmd([awg_bin(),"set",AWG_DEV,"peer",x["pub"],"remove"])
    return 200,{"ok":1}

def awg_peer_file(name,fmt,host):
  c=awg_cfg(); x=next((y for y in c["peers"] if y["name"]==name),None)
  if not x or not c["params"] or fmt not in AWG_FORMATS: return None
  h=host if re.match(r"^[A-Za-z0-9.-]{1,253}\Z",host or "") else (pub_ip()[0] or "SERVER_IP")
  h,_pt=in_ep(x.get("en"),c["port"],h,True)                            # UDP: the exit server forwards the same port number
  if fmt=="conf": t=awg_client_conf(c,x,h)
  elif fmt=="json":
    p=c["params"]; t=json.dumps({"name":"CK-"+name,"server":h,"port":c["port"],"profile":c["profile"],"address":x["ip"]+"/32","mtu":AWG_MTU,
      "private_key":dec(x["priv"]),"server_public_key":c["spub"],"params":p},indent=2)+"\n"
  else:
    p=c["params"]; t="CK.VPN AmneziaWG account %s\nServer : %s\nUDP port: %d\nAddress: %s/32\nProfile: %s\nMTU    : %d\nImport the .conf file in the AmneziaWG app (a client with %s support is required)\n"%(name,h,c["port"],x["ip"],c["profile"],AWG_MTU,"3.1" if c["profile"]=="3.1" else "2.0")
  return t,"ck-%s%s.%s"%(name,"" if fmt=="conf" else "-"+fmt,AWG_FORMATS[fmt][0])

def awg_loop_once():
  c=awg_cfg()
  if not c["on"] or not c["peers"] or not awg_bin(): return
  dump=awg_dump()
  if dump is None: return
  today=int(time.time()//86400); deltas={}; tok=awg_tun_ok(c)
  awg_tun_sync(c)
  for x in c["peers"]:
    r=dump.get(x["pub"]); d=0
    if r:
      b=r["rx"]+r["tx"]; prv=AWG_LASTC.get(x["name"]); AWG_LASTC[x["name"]]=b
      d=(b-prv if b>=prv else b) if prv is not None else 0
      if d>0: deltas[x["name"]]=d
    else: AWG_LASTC.pop(x["name"],None)
    cur=dict(x,used=x["used"]+d)
    blk=awg_over(cur,today) or awg_blocked(x,tok)
    if blk and r: cmd([awg_bin(),"set",AWG_DEV,"peer",x["pub"],"remove"])
    elif not blk and not r: cmd([awg_bin(),"set",AWG_DEV,"peer",x["pub"],"allowed-ips",x["ip"]+"/32"])
  with AWG_LOCK:
    c=awg_cfg()
    if deltas:
      for x in c["peers"]: x["used"]+=deltas.get(x["name"],0)
      awg_save(c)
    try:
      if open(AWG_CONF).read()!=awg_server_conf(c,tun_ok=tok): awg_write(c)                # the file a restart would read follows the accounts
    except OSError: pass

def awg_loop():
  while True:
    try: awg_loop_once()
    except Exception: pass
    time.sleep(USAGE_TICK)

def udp_sniff(port,secs):
  # records the UDP packets to `port` (headers only) for `secs` seconds: [{"ip","in","out","bin","bout"}] busiest first, or an error string
  secs=min(max(int(secs),3),20); local=local_addrs()
  try: s=socket.socket(socket.AF_PACKET,socket.SOCK_RAW,socket.htons(3)); s.settimeout(0.4)
  except Exception as e: return None,"Packet capture is not available: "+str(e)[:80]
  agg={}; end=time.time()+secs
  try:
    while time.time()<end:
      try: buf,a=s.recvfrom(65535)
      except socket.timeout: continue
      if a[0]=="lo": continue
      r=parse_udp_frame(buf,a[3],a[1],a[2],local)
      if not r: continue
      dr,rip,rp,lp,ln=r
      if lp!=port: continue
      e=agg.setdefault(rip,{"in":0,"out":0,"bin":0,"bout":0}); e[dr]+=1; e["b"+dr]+=ln
  finally: s.close()
  rows=[dict(ip=k,**v) for k,v in agg.items()]; rows.sort(key=lambda r:-(r["in"]+r["out"]))
  return rows[:20],""

def awg_capture(name,secs=10):
  # records the UDP packets to the AmneziaWG port while the client connects, and reads the peer's state from `awg show dump`
  c=awg_cfg(); x=next((y for y in c["peers"] if y["name"]==name),None)
  if not x or not c["port"]: return 404,{"ok":0,"msg":"Not found"}
  rows,er=udp_sniff(c["port"],secs)
  if er: return 500,{"ok":0,"msg":er}
  dump=awg_dump() or {}; row=dump.get(x["pub"],{}); now=int(time.time())
  hs=(now-row["hs"]) if row.get("hs") else None
  return 200,{"ok":1,"secs":min(max(int(secs),3),20),"rows":rows,"hs":hs,"ep":row.get("ep",""),"rx":row.get("rx",0),"tx":row.get("tx",0),"present":bool(row),
              "verdict":awg_verdict(sum(r["in"] for r in rows),bool(row),row.get("ep",""),hs,awg_over(x))}

def wgu_capture(name,secs=10):
  c=wgu_cfg(); x=next((y for y in c["peers"] if y["name"]==name),None)
  if not x or not c["port"]: return 404,{"ok":0,"msg":"Not found"}
  rows,er=udp_sniff(c["port"],secs)
  if er: return 500,{"ok":0,"msg":er}
  dump=wgu_dump() or {}; row=dump.get(x["pub"],{}); now=int(time.time()); hs=(now-row["hs"]) if row.get("hs") else None; pin=sum(r["in"] for r in rows)
  v="over" if awg_over(x) else "ok" if hs is not None and hs<=180 else "none" if pin==0 else "handshake"
  _,j,_=cmd(["journalctl","-u","sshplus-wgu","-n","5","--no-pager","-o","cat"]); j=ANSI_RE.sub("",j)
  return 200,{"ok":1,"secs":min(max(int(secs),3),20),"rows":rows,"hs":hs,"ep":row.get("ep",""),"rx":row.get("rx",0),"tx":row.get("tx",0),"present":bool(row),"verdict":v,"log":j[-400:],
              "up":cmd(["ip","link","show",WGU_DEV])[0]==0}

def awg_verdict(pk_in,present,ep,hs,over):
  # plain reading of a capture (an interpretation; the rules come from the installer documentation for AmneziaWG 3.1)
  if over: return "over"                                # the account is over its volume / date: its peer is removed from the interface
  if hs is not None and hs<=180: return "ok"             # a handshake in the last 3 minutes
  if pk_in==0: return "none"                             # no UDP packet reached the port: address, port or a firewall
  if not ep: return "params"                             # packets arrive but the peer's endpoint never changed: S1-S4 / H1-H4 / HeaderProtectionKey differ
  return "handshake"                                     # endpoint changes but no handshake: I1 / obfuscation does not match, or the key is not this account's


# ---------- VLESS + REALITY (Xray-core): own tab. One Xray process, one VLESS client (UUID) per account; volume and expiry from Xray's stats API ----------
# Opt-in: nothing is installed or opened until the buttons are pressed. Config keys follow the Xray documentation (realitySettings: dest, serverNames, privateKey,
# shortIds; client flow xtls-rprx-vision); `xray api statsquery -pattern ... -reset` and `xray x25519` were checked in the Xray-core source.
RLF="/etc/SSHPlus/reality.json"; RL_DIR="/etc/SSHPlus/xray"; RL_CONF=RL_DIR+"/config.json"; RL_BIN="/usr/local/bin/xray"; RL_UNIT="sshplus-xray"
RL_ACCESS="/var/log/sshplus-xray/access.log"; RL_BLOCK_SECS=300; RL_API_PORT=10085; RL_PORTS=(443,8443,4443,2083,2087,2096,9443,10443)
RLS={"run":False,"steps":[],"ok":None}; RLL=threading.Lock(); RL_LOCK=threading.RLock()
RL_NAME_RE=re.compile(r"^[A-Za-z][A-Za-z0-9_-]{0,23}\Z"); RL_HOST_RE=re.compile(r"^[A-Za-z0-9][A-Za-z0-9.-]{0,251}\.[A-Za-z]{2,}\Z")
RL_UUID_RE=re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\Z"); RL_KEY_RE=re.compile(r"^[A-Za-z0-9_-]{43}\Z"); RL_SID_RE=re.compile(r"^[0-9a-f]{2,16}\Z")
RL_FP=("chrome","firefox","safari","ios","android","edge","random")
RL_CANDIDATES=("www.microsoft.com","www.apple.com","www.samsung.com","www.amazon.com","www.nvidia.com","addons.mozilla.org","www.tesla.com","dl.google.com")   # popular TLS 1.3 + HTTP/2 sites; only the server's own test decides
RL_FORMATS={"link":("txt","vless:// link"),"clash":("yaml","Clash / Mihomo"),"xray":("json","Xray client config"),"text":("txt","Plain details")}

def rl_cfg():
  d=rjson(RLF,{}); sni=str(d.get("sni","")); 
  peers=[]
  for x in d.get("peers",[]):
    if not isinstance(x,dict) or not RL_NAME_RE.match(str(x.get("name",""))) or not RL_UUID_RE.match(str(x.get("uuid",""))): continue
    try: peers.append({"name":x["name"],"uuid":x["uuid"],"q":max(0.0,float(x.get("q",0) or 0)),"exp":int(x.get("exp",0) or 0),"used":int(x.get("used",0) or 0),"lim":min(max(int(x.get("lim",0) or 0),0),50),"tm":tm_norm(x.get("tm")),"en":en_norm(x.get("en"))})
    except (ValueError,TypeError): continue
  fp=d.get("fp") if d.get("fp") in RL_FP else "chrome"; pub=str(d.get("pbk","")); sid=str(d.get("sid",""))
  return {"on":bool(d.get("on")),"port":to_port(d.get("port")),"sni":sni if RL_HOST_RE.match(sni) else "","fp":fp,"priv":str(d.get("priv","")),
          "pbk":pub if RL_KEY_RE.match(pub) else "","sid":sid if RL_SID_RE.match(sid) else "","tests":d.get("tests") if isinstance(d.get("tests"),list) else [],"peers":peers}

def rl_save(c): wjson(RLF,{k:c[k] for k in ("on","port","sni","fp","priv","pbk","sid","tests","peers")})

def rl_b64(b): return base64.urlsafe_b64encode(b).decode().rstrip("=")

def rl_parse_x25519(o):
  # `xray x25519` printed "Private key: / Public key:" in older versions and "PrivateKey: / Password (PublicKey): / Hash32:" in newer ones
  a=re.search(r"Private ?key:\s*(\S+)",o,re.I); b=re.search(r"(?:Public ?key|Password \(PublicKey\)|Password):\s*(\S+)",o,re.I)
  return (a.group(1),b.group(1)) if a and b and RL_KEY_RE.match(a.group(1)) and RL_KEY_RE.match(b.group(1)) else None

def rl_keypair():
  # X25519 pair in the base64url form Xray uses; python3-cryptography when present, otherwise `xray x25519` (its output text changed between versions)
  try:
    from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
    from cryptography.hazmat.primitives import serialization as S
    k=X25519PrivateKey.generate()
    return rl_b64(k.private_bytes(S.Encoding.Raw,S.PrivateFormat.Raw,S.NoEncryption())),rl_b64(k.public_key().public_bytes(S.Encoding.Raw,S.PublicFormat.Raw)),""
  except Exception: pass
  rc,o,_=cmd([RL_BIN,"x25519"],15); k=rl_parse_x25519(o) if rc==0 else None
  return (k[0],k[1],"") if k else ("","","could not create an X25519 key (python3-cryptography missing and `xray x25519` unreadable)")

def rl_over(x,today=None):
  today=int(time.time()//86400) if today is None else today
  return (x["q"]>0 and x["used"]>=int(x["q"]*1073741824)) or (x["exp"]>0 and x["exp"]<=today)

def rl_active(x,today=None,tun_ok=True):
  # allowed to connect: not over its volume / date, and a tunnel account only while the tunnel can carry it (fail-closed: otherwise it would leave directly)
  return not rl_over(x,today) and (x.get("tm")!="tunnel" or tun_ok)

def rl_xray_config(c,today=None,tun_ok=True):
  # clients that are over their volume / date are left out; the file is the whole truth of who may connect
  act=[x for x in c["peers"] if rl_active(x,today,tun_ok)]
  cl=[{"id":x["uuid"],"flow":"xtls-rprx-vision","email":x["name"],"level":0} for x in act]
  tun=[x["name"] for x in act if x.get("tm")=="tunnel"]
  return {"log":{"loglevel":"warning","access":RL_ACCESS},"stats":{},"api":{"tag":"api","services":["StatsService"]},
    "policy":{"levels":{"0":{"statsUserUplink":True,"statsUserDownlink":True}},"system":{"statsInboundUplink":True,"statsInboundDownlink":True}},
    "inbounds":[{"tag":"api","listen":"127.0.0.1","port":RL_API_PORT,"protocol":"dokodemo-door","settings":{"address":"127.0.0.1"}},
      {"tag":"reality-in","listen":"0.0.0.0","port":c["port"],"protocol":"vless","settings":{"clients":cl,"decryption":"none"},
       "streamSettings":{"network":"tcp","security":"reality","realitySettings":{"show":False,"dest":c["sni"]+":443","xver":0,"serverNames":[c["sni"]],"privateKey":dec(c["priv"]),"shortIds":[c["sid"]]}}}],
    "outbounds":[{"protocol":"freedom","tag":"direct"},{"protocol":"blackhole","tag":"block"}]
      +([{"protocol":"freedom","tag":"tunnel","settings":{"domainStrategy":"UseIPv4"},"streamSettings":{"sockopt":{"mark":TUN_MARK_DEC}}}] if tun else []),
    "routing":{"rules":[{"type":"field","inboundTag":["api"],"outboundTag":"api"}]+([{"type":"field","user":tun,"outboundTag":"tunnel"}] if tun else [])}}

def rl_tun_ok(c):
  # the tunnel only matters while some tunnel account exists
  return True if not any(x.get("tm")=="tunnel" for x in c["peers"]) else (tun_conf_ok() and tun_table_ok())

def rl_write(c):
  os.makedirs(RL_DIR,exist_ok=True); os.chmod(RL_DIR,0o750); cmd(["chgrp","nogroup",RL_DIR]); old=os.umask(0o027)
  try: open(RL_CONF,"w").write(json.dumps(rl_xray_config(c,tun_ok=rl_tun_ok(c)),indent=2)+"\n")
  finally: os.umask(old)
  cmd(["chgrp","nogroup",RL_CONF]); os.chmod(RL_CONF,0o640)

def rl_link(c,x,host):
  from urllib.parse import quote
  q="encryption=none&flow=xtls-rprx-vision&security=reality&sni=%s&fp=%s&pbk=%s&sid=%s&type=tcp&headerType=none"%(c["sni"],c["fp"],c["pbk"],c["sid"])
  return "vless://%s@%s:%d?%s#%s"%(x["uuid"],host,c["port"],q,quote("CK-"+x["name"]))

def rl_clash(c,x,host):
  return ('# CK.VPN VLESS Reality profile for %s (Clash / Mihomo)\nproxies:\n  - name: "CK-%s"\n    type: vless\n    server: %s\n    port: %d\n    uuid: %s\n    network: tcp\n    tls: true\n    udp: true\n'
          '    flow: xtls-rprx-vision\n    servername: %s\n    client-fingerprint: %s\n    reality-opts:\n      public-key: %s\n      short-id: %s\n\nproxy-groups:\n  - name: "PROXY"\n    type: select\n    proxies:\n      - "CK-%s"\n\nrules:\n  - MATCH,PROXY\n'
          %(x["name"],x["name"],host,c["port"],x["uuid"],c["sni"],c["fp"],c["pbk"],c["sid"],x["name"]))

def rl_xray_client(c,x,host):
  return json.dumps({"log":{"loglevel":"warning"},"inbounds":[{"listen":"127.0.0.1","port":10808,"protocol":"socks","settings":{"udp":True}}],
    "outbounds":[{"protocol":"vless","tag":"proxy","settings":{"vnext":[{"address":host,"port":c["port"],"users":[{"id":x["uuid"],"encryption":"none","flow":"xtls-rprx-vision"}]}]},
      "streamSettings":{"network":"tcp","security":"reality","realitySettings":{"serverName":c["sni"],"fingerprint":c["fp"],"publicKey":c["pbk"],"shortId":c["sid"],"spiderX":"/"}}}]},indent=2)+"\n"

def rl_peer_file(name,fmt,host):
  c=rl_cfg(); x=next((y for y in c["peers"] if y["name"]==name),None)
  if not x or not c["pbk"] or fmt not in RL_FORMATS: return None
  h=host if re.match(r"^[A-Za-z0-9.-]{1,253}\Z",host or "") else (pub_ip()[0] or "SERVER_IP")
  h,pt=in_ep(x.get("en"),c["port"],h); c=dict(c,port=pt)
  if fmt=="link": t=rl_link(c,x,h)+"\n"
  elif fmt=="clash": t=rl_clash(c,x,h)
  elif fmt=="xray": t=rl_xray_client(c,x,h)
  else: t="CK.VPN VLESS Reality account %s\nServer : %s\nPort   : %d\nUUID   : %s\nFlow   : xtls-rprx-vision\nSecurity: reality\nSNI    : %s\nFingerprint: %s\nPublic key: %s\nShort ID: %s\nNetwork: tcp\n"%(name,h,c["port"],x["uuid"],c["sni"],c["fp"],c["pbk"],c["sid"])
  return t,"ck-%s%s.%s"%(name,"" if fmt=="link" else "-"+fmt,RL_FORMATS[fmt][0])

def rl_test_site(host):
  # one site: TLS 1.3 forced, HTTP/2 wanted; returns {"host","ok","ms","h2"}
  rc,o,_=cmd(["curl","-sS","-o","/dev/null","--tlsv1.3","--http2","--max-time","6","-w","%{http_version} %{time_appconnect}","https://"+host+"/"],10)
  m=re.match(r"^(\S+) ([0-9.]+)$",o.strip())
  if rc not in (0,22) or not m: return {"host":host,"ok":False,"ms":0,"h2":False}
  ms=int(float(m.group(2))*1000); return {"host":host,"ok":ms>0,"ms":ms,"h2":m.group(1)=="2"}

def rl_pick_site(results):
  # best = TLS 1.3 and HTTP/2 both working, then the lowest handshake time; None when nothing qualifies
  good=[r for r in results if r["ok"] and r["h2"]]
  return min(good,key=lambda r:r["ms"])["host"] if good else ""

def rl_scan(hosts=None):
  from concurrent.futures import ThreadPoolExecutor
  hs=list(hosts or RL_CANDIDATES)
  with ThreadPoolExecutor(max_workers=len(hs)) as ex: res=list(ex.map(rl_test_site,hs))
  return res,rl_pick_site(res)

def rl_pick_port(want=0):
  tcp=set(listen_ports())|snell_ports_used()|tls_taken()|{22,2053}|set(sshd_ports())|{to_port(x) for k in ("db","tdb","gdb") for x in rjson(PORTS,{}).get(k,[])}
  if want: return want if want not in tcp or want==rl_cfg()["port"] else 0
  return next((p for p in RL_PORTS if p not in tcp),0)

def rl_fw(port,add=True):
  k=fw_kind()
  if k=="ufw": cmd(["ufw"]+([] if add else ["delete"])+["allow",f"{port}/tcp"])
  elif k=="firewalld":
    o="--add-port=%d/tcp"%port if add else "--remove-port=%d/tcp"%port
    cmd(["firewall-cmd","--permanent",o]); cmd(["firewall-cmd",o])
  return k

def rl_stats(reset=True):
  # {"email": bytes up+down} from the Xray stats API (with -reset the values are the bytes since the last query)
  if not os.path.exists(RL_BIN): return None
  rc,o,_=cmd([RL_BIN,"api","statsquery","--server=127.0.0.1:%d"%RL_API_PORT,"-pattern","user>>>"]+(["-reset"] if reset else []),10)
  if rc!=0: return None
  try: st=json.loads(o).get("stat") or []
  except ValueError: return None
  out={}
  for e in st:
    m=re.match(r"^user>>>(.+)>>>traffic>>>(uplink|downlink)\Z",str(e.get("name","")))
    try: v=int(e.get("value",0) or 0)
    except (ValueError,TypeError): continue
    if m: out[m.group(1)]=out.get(m.group(1),0)+v
  return out

RL_IPSEEN={}; RL_BLOCKED={}                                  # email -> {ip: first seen}; ip -> (email, until)
RL_ACC_RE=re.compile(r"from (\[?[0-9A-Fa-f:.]+\]?):\d+ accepted .*?email: (\S+)")

def rl_attribution(text):
  # {client ip: email of the LAST accepted connection from that ip}; Xray's access log lines look like "... from 1.2.3.4:5555 accepted tcp:host:443 [reality-in >> direct] email: name"
  m={}
  for l in text.splitlines():
    g=RL_ACC_RE.search(l)
    if g: m[g.group(1).strip("[]")]=g.group(2)
  return m

def rl_log_tail(limit=524288):
  try:
    with open(RL_ACCESS,"rb") as f:
      f.seek(0,2); n=f.tell(); f.seek(max(0,n-limit)); t=f.read().decode("utf-8","replace")
    if n>33554432: os.truncate(RL_ACCESS,0)                   # the log never grows past 32 MB (Xray opens it in append mode)
    return t
  except OSError: return ""

def rl_connected(c,text=None):
  # {email: [client ips currently connected]}: the kernel's connection table (ss) gives the ips, the access log says which account each ip used last
  attr=rl_attribution(rl_log_tail() if text is None else text); per={}
  for ip in snell_ips_by_port().get(c["port"],[]):
    e=attr.get(ip)
    if e: per.setdefault(e,[]).append(ip)
  return per

def rl_block(c,ip,email,now=None):
  now=time.time() if now is None else now
  if ip in RL_BLOCKED or ":" in ip: return                      # Reality listens on IPv4 only; an IPv6 address would need ip6tables
  cmd(["iptables","-I","INPUT","-s",ip,"-p","tcp","--dport",str(c["port"]),"-m","comment","--comment","sshplus-rl","-j","DROP"])
  cmd(["ss","-K","state","established","sport","=",":%d"%c["port"],"dst",ip])
  RL_BLOCKED[ip]=(email,now+RL_BLOCK_SECS,c["port"])

def rl_unblock(ip):
  e=RL_BLOCKED.pop(ip,None)
  if e: cmd(["iptables","-D","INPUT","-s",ip,"-p","tcp","--dport",str(e[2]),"-m","comment","--comment","sshplus-rl","-j","DROP"])

def rl_unblock_all():
  # also removes rules left by an earlier run of the panel (they carry the comment sshplus-rl)
  for ip in list(RL_BLOCKED): rl_unblock(ip)
  _,o,_=cmd(["iptables","-S","INPUT"])
  for l in o.splitlines():
    if "sshplus-rl" in l and l.startswith("-A "): cmd(["iptables","-D"]+shlex.split(l)[1:])

def rl_limit_tick(c,text=None,now=None):
  """cut the NEWEST extra client addresses of every account that has a limit (the first `lim` addresses seen keep working); blocked addresses
  come back after RL_BLOCK_SECS. Returns the addresses blocked in this pass."""
  now=time.time() if now is None else now
  for ip in [i for i,(e,u,pt) in RL_BLOCKED.items() if now>=u]: rl_unblock(ip)
  lims={x["name"]:x["lim"] for x in c["peers"] if x.get("lim",0)>0}
  if not lims: return []
  per=rl_connected(c,text); cut=[]
  for name,lim in lims.items():
    ips=per.get(name,[]); seen=RL_IPSEEN.setdefault(name,{})
    for i in ips: seen.setdefault(i,now)
    for i in [i for i in seen if i not in ips]: seen.pop(i,None)
    for ip in snell_limit_victims(ips,seen,lim):
      if ip in RL_BLOCKED: continue                                    # already cut: the rule is in place
      rl_block(c,ip,name,now); cut.append(ip)
  return cut

RL_SEEN={}
def rl_collect():
  # one stats query with reset: the bytes are added to every account's `used`, and to a running total the connection test compares
  st=rl_stats(True)
  if st is None: return None
  with RL_LOCK:
    c=rl_cfg()
    for x in c["peers"]:
      d=st.get(x["name"],0); x["used"]+=d; RL_SEEN[x["name"]]=RL_SEEN.get(x["name"],0)+d
    if st: rl_save(c)
  return st

def rl_restart_if_changed(c):
  # rewrite the config when the set of allowed clients changed and restart (connections of all users reconnect within a second)
  try: cur=open(RL_CONF).read()
  except OSError: cur=""
  new=json.dumps(rl_xray_config(c,tun_ok=rl_tun_ok(c)),indent=2)+"\n"
  if cur!=new:
    rl_write(c)
    if c["on"]: cmd(["systemctl","restart",RL_UNIT],60)
    return True
  return False

def rl_loop_once():
  c=rl_cfg()
  if not c["on"] or not os.path.exists(RL_BIN) or not c["pbk"]: return
  rl_collect()
  with RL_LOCK: rl_restart_if_changed(rl_cfg())
  if not RL_SEEN.get("_cleaned"): rl_unblock_all(); RL_IPSEEN.update(ipseen_load(RL_SEEN_F)); RL_SEEN["_cleaned"]=1               # rules of an earlier run; first-seen times
  rl_limit_tick(rl_cfg()); ipseen_save(RL_SEEN_F,RL_IPSEEN)

def rl_loop():
  while True:
    try: rl_loop_once()
    except Exception: pass
    time.sleep(USAGE_TICK)

def rl_state():
  c=rl_cfg(); now=int(time.time())
  with RLL: job=json.loads(json.dumps(RLS))
  ver=((cmd([RL_BIN,"version"])[1].splitlines() or [""])[0][:60]) if os.path.exists(RL_BIN) else ""
  per=rl_connected(c) if c["on"] else {}
  rows=[{"u":x["name"],"lim":x.get("lim",0),"ips":per.get(x["name"],[]),"blocked":sorted(i for i,(e,u,pt) in RL_BLOCKED.items() if e==x["name"]),"tm":x.get("tm","direct"),"en":x.get("en","A"),"inw":in_skipped(x.get("en"),c["port"]),"ugb":fmt_traffic(x["used"]),"q":x["q"],"over":rl_over(x),"exp":(datetime(1970,1,1)+timedelta(days=x["exp"])).strftime("%Y-%m-%d") if x["exp"] else "Never",
         "dl":max(0,x["exp"]-int(now//86400)) if x["exp"] else 0,"fp":hashlib.sha256(x["uuid"].encode()).hexdigest()[:8]} for x in c["peers"]]
  return {"installed":os.path.exists(RL_BIN),"ver":ver,"on":c["on"],"up":cmd(["systemctl","is-active",RL_UNIT])[0]==0,"port":c["port"],"sni":c["sni"],"fp":c["fp"],
          "pbk_fp":hashlib.sha256(c["pbk"].encode()).hexdigest()[:8] if c["pbk"] else "","sid":c["sid"],"tests":c["tests"],"job":job,"fw":fw_kind(),"peers":rows,"candidates":list(RL_CANDIDATES)}

def rl_install_job():
  env=dict(ENV,DEBIAN_FRONTEND="noninteractive")
  def step(label,ok,txt=""):
    with RLL: RLS["steps"].append({"t":label,"ok":ok,"x":txt[-300:]})
  def run(label,c,t=300):
    try: r=subprocess.run(c,capture_output=True,text=True,timeout=t,env=env); ok=r.returncode==0; out=r.stdout+r.stderr
    except Exception as e: ok=False; out=str(e)
    step(label,ok,out); return ok
  import tempfile
  try:
    asset={"x86_64":"Xray-linux-64.zip","amd64":"Xray-linux-64.zip","aarch64":"Xray-linux-arm64-v8a.zip","arm64":"Xray-linux-arm64-v8a.zip"}.get(cmd(["uname","-m"])[1])
    if not asset: step("unsupported CPU: "+cmd(["uname","-m"])[1],False); return
    if not shutil.which("unzip",path=ENV["PATH"]) and not run("install unzip",["apt-get","install","-y","-qq","unzip"]): return
    tmp=tempfile.mkdtemp(prefix="xray")
    try:
      base="https://github.com/XTLS/Xray-core/releases/latest/download/"
      z=tmp+"/x.zip"
      if not run("download "+asset+" (latest Xray-core release)",["curl","-fsSL","--max-time","180","-o",z,base+asset],200): return
      rc,dg,_=cmd(["curl","-fsSL","--max-time","30",base+asset+".dgst"],40)
      m=re.search(r"SHA2-256=\s*([0-9a-fA-F]{64})",dg) if rc==0 else None
      real=hashlib.sha256(open(z,"rb").read()).hexdigest()
      if m and m.group(1).lower()!=real: step("checksum MISMATCH: the download is not the published file",False,"expected %s got %s"%(m.group(1),real)); return
      step("checksum "+("verified (SHA-256 matches the published .dgst)" if m else "NOT verified: the .dgst file could not be read"),True)
      if not run("unpack",["unzip","-o","-q",z,"xray","-d",tmp]): return
      if not os.path.exists(tmp+"/xray"): step("xray is not inside the archive",False); return
      os.chmod(tmp+"/xray",0o755); shutil.copy(tmp+"/xray",RL_BIN+".new"); os.replace(RL_BIN+".new",RL_BIN)
    finally: shutil.rmtree(tmp,ignore_errors=True)
    v=cmd([RL_BIN,"version"])[1].splitlines()[:1]
    step("Xray installed: "+(v[0][:60] if v else "?"),True)
  finally:
    with RLL: RLS["run"]=False; RLS["ok"]=bool(RLS["steps"]) and all(s["ok"] for s in RLS["steps"])

def rl_install():
  with RLL:
    if RLS["run"]: return 200,{"ok":1,"running":True}
    RLS.update(run=True,steps=[],ok=None)
  threading.Thread(target=rl_install_job,daemon=True).start()
  return 200,{"ok":1}

def rl_toggle(d):
  with RL_LOCK: return _rl_toggle_impl(d)

def _rl_toggle_impl(d):
  c=rl_cfg()
  if not d.get("on"):
    cmd(["systemctl","disable","--now",RL_UNIT],60); rl_unblock_all()
    if c["on"] and c["port"]: rl_fw(c["port"],False)
    c["on"]=False; rl_save(c); return 200,dict(rl_state(),ok=1)
  if not os.path.exists(RL_BIN): return 400,{"ok":0,"msg":"Xray is not installed (press Install first)"}
  # automatic best config: free port (443 first), the fastest TLS 1.3 + HTTP/2 site as camouflage, fresh keys
  pt=rl_pick_port(to_port(d.get("port"))) if to_port(d.get("port")) else (c["port"] if (c["on"] and c["port"]) else rl_pick_port())
  if not pt: return 400,{"ok":0,"msg":"No free TCP port (443 / 8443 / ...), or the chosen port is in use"}
  sni=str(d.get("sni","")).strip().lower()
  if sni and not RL_HOST_RE.match(sni): return 400,{"ok":0,"msg":"Invalid SNI host name"}
  fp=str(d.get("fp") or c["fp"])
  if fp not in RL_FP: return 400,{"ok":0,"msg":"Invalid fingerprint"}
  if not sni:
    if c["sni"] and not d.get("rescan"): sni=c["sni"]
    else:
      res,sni=rl_scan(); c["tests"]=res
      if not sni: return 400,dict(rl_state(),ok=0,msg="None of the candidate sites answered with TLS 1.3 + HTTP/2 from this server; type an SNI host that does (a site you control or a big site that works here)")
  if not c["priv"] or not c["pbk"]:
    pr,pb,er=rl_keypair()
    if er: return 500,{"ok":0,"msg":er}
    c["priv"]=enc(pr); c["pbk"]=pb
  if not c["sid"]: c["sid"]=secrets.token_hex(4)
  if c["on"] and pt!=c["port"]: rl_fw(c["port"],False)
  c.update(port=pt,sni=sni,fp=fp,on=True); rl_save(c); rl_write(c); rl_fw(pt,True)
  cmd(["systemctl","enable",RL_UNIT]); cmd(["systemctl","restart",RL_UNIT],60); time.sleep(2)
  if cmd(["systemctl","is-active",RL_UNIT])[0]!=0:
    _,j,_=cmd(["journalctl","-u",RL_UNIT,"-n","6","--no-pager","-o","cat"])
    return 500,dict(rl_state(),ok=0,msg="Xray did not start: "+j[-250:])
  return 200,dict(rl_state(),ok=1)

def rl_rescan():
  # re-test the candidate sites (and keep the current choice unless asked)
  res,best=rl_scan()
  with RL_LOCK:
    c=rl_cfg(); c["tests"]=res; rl_save(c)
  return 200,dict(rl_state(),ok=1,best=best)

def rl_regen():
  with RL_LOCK:
    c=rl_cfg()
    pr,pb,er=rl_keypair()
    if er: return 500,{"ok":0,"msg":er}
    c["priv"]=enc(pr); c["pbk"]=pb; c["sid"]=secrets.token_hex(4); rl_save(c); rl_write(c)
    if c["on"]: cmd(["systemctl","restart",RL_UNIT],60)
    return 200,dict(rl_state(),ok=1)

def rl_peer_save(d):
  with RL_LOCK: return _rl_peer_save_impl(d)

def _rl_peer_save_impl(d):
  c=rl_cfg(); n=str(d.get("u","")).strip(); edit=bool(d.get("edit")); x=next((y for y in c["peers"] if y["name"]==n),None)
  if not c["pbk"] or not c["sni"] or not c["port"]: return 400,{"ok":0,"msg":"Enable Reality once first (Reality tab)"}
  if edit and not x: return 404,{"ok":0,"msg":"Not found"}
  if not edit:
    if not RL_NAME_RE.match(n): return 400,{"ok":0,"msg":"Name: letters, digits, _ and - (starts with a letter, max 24)"}
    if x: return 400,{"ok":0,"msg":"An account with this name exists"}
    import uuid
    x={"name":n,"uuid":str(uuid.uuid4()),"q":0.0,"exp":0,"used":0,"lim":0,"tm":"direct","en":"A"}; c["peers"].append(x)
  elif d.get("newid"):
    import uuid
    x["uuid"]=str(uuid.uuid4())
  if "tm" in d:
    if tm_norm(d["tm"])=="tunnel" and not tun_conf_ok(): return 400,{"ok":0,"msg":TUN_NEED_MSG}
    x["tm"]=tm_norm(d["tm"])
  old_en=x.get("en","A"); new_en,er=en_check(d,old_en)
  if er: return er
  x["en"]=new_en
  try:
    if str(d.get("q","")).strip()!="": x["q"]=min(max(float(d["q"]),0.0),100000.0)
    if str(d.get("l","")).strip()!="": x["lim"]=min(max(int(float(d["l"])),0),50)                # simultaneous client IPs, 0 = unlimited
    days=int(float(d.get("d") or 0))
  except (ValueError,TypeError): return 400,{"ok":0,"msg":"Invalid number"}
  if not edit and days<=0: days=30
  if days>0: x["exp"]=int(time.time()//86400)+min(days,36500)
  if edit and d.get("never"): x["exp"]=0
  if d.get("rst"): x["used"]=0
  rl_save(c); rl_restart_if_changed(c)
  if new_en!=old_en: rev_resync()
  return 200,{"ok":1,"u":n}

def rl_peer_del(d):
  with RL_LOCK:
    c=rl_cfg(); x=next((y for y in c["peers"] if y["name"]==str(d.get("u",""))),None)
    if not x: return 404,{"ok":0,"msg":"Not found"}
    c["peers"].remove(x); rl_save(c); rl_restart_if_changed(c); return 200,{"ok":1}

def rl_capture(name,secs=10):
  # listens on the Reality port while the client connects; Reality hides failures from the network, so the verdict comes from the account's traffic counter
  c=rl_cfg(); x=next((y for y in c["peers"] if y["name"]==name),None)
  if not x or not c["port"]: return 404,{"ok":0,"msg":"Not found"}
  secs=min(max(int(secs),3),20)
  try: sk=socket.socket(socket.AF_PACKET,socket.SOCK_RAW,socket.htons(3)); sk.settimeout(0.4)
  except Exception as e: return 500,{"ok":0,"msg":"Packet capture is not available: "+str(e)[:80]}
  rl_collect(); before=RL_SEEN.get(name,0); agg={}; end=time.time()+secs
  try:
    while time.time()<end:
      try: buf,a=sk.recvfrom(65535)
      except socket.timeout: continue
      if a[0]=="lo": continue
      r=parse_tcp_frame(buf,a[3],a[1],a[2],c["port"])
      if not r: continue
      ip,cp,dr,ln,fl=r; e=agg.setdefault((ip,cp),{"c2s":0,"s2c":0}); e[dr]+=ln
  finally: sk.close()
  rl_collect(); after=RL_SEEN.get(name,0)
  rows=[dict(ip=k[0],port=k[1],**v) for k,v in agg.items()]; rows.sort(key=lambda r:-(r["c2s"]+r["s2c"]))
  return 200,{"ok":1,"secs":secs,"rows":rows[:20],"counted":max(0,after-before),"verdict":rl_verdict(len(rows),after-before,rl_over(x))}

def rl_verdict(conns,counted,over):
  # interpretation: Reality answers every connection with the camouflage site's TLS, so only the account's own counter proves that the client authenticated
  if over: return "over"
  if counted>0: return "ok"                # this account's traffic was counted: keys, SNI, short id and UUID are right
  if conns==0: return "none"               # nothing reached the port: address, port or a firewall
  return "auth"                            # connections arrived but nothing was counted: UUID, public key, short id or SNI differ (the server then acts as the camouflage site)


# ---------- Network monitor: ping / jitter / loss from this server to chosen targets, plus per-session TCP stats ----------
NETMON_CF="/etc/SSHPlus/netmon.json"; NETMON_HIST="/etc/SSHPlus/netmon_hist.json"; NM_KEEP=720            # 12 h at one sample per minute and target
NM={"s":{},"n":0}; NML=threading.Lock()
NM_DEFAULT=["1.1.1.1","8.8.8.8"]

def nm_target(x):
  # an IP literal or a plain host name; never anything that could look like an option
  x=str(x).strip().lower()
  try: return str(ipaddress.ip_address(x))
  except ValueError: pass
  return x if HOST_RE.match(x) and "." in x and len(x)<=100 else ""

def netmon_cfg():
  d=rjson(NETMON_CF,{}); tg=[]
  for x in d.get("targets",NM_DEFAULT):
    t=nm_target(x)
    if t and t not in tg: tg.append(t)
  return {"on":bool(d.get("on")),"targets":tg[:3] or list(NM_DEFAULT)}

def netmon_save(d):
  raw=d.get("targets",[])
  if isinstance(raw,str): raw=re.split(r"[\s,;]+",raw)
  if not isinstance(raw,list): return 400,{"ok":0,"msg":"Invalid targets"}
  tg=[]
  for x in raw:
    if str(x).strip()=="": continue
    t=nm_target(x)
    if not t: return 400,{"ok":0,"msg":"Invalid target: "+str(x)[:60]}
    if t not in tg: tg.append(t)
  if len(tg)>3: return 400,{"ok":0,"msg":"At most 3 targets"}
  wjson(NETMON_CF,{"on":bool(d.get("on")),"targets":tg or list(NM_DEFAULT)})
  return 200,{"ok":1,**netmon_state()}

def nm_sample(o):
  # sample = [timestamp, mean rtt ms, jitter ms, loss %, max rtt ms]; jitter = mean absolute difference of consecutive replies
  ts=[float(v) for v in re.findall(r"time[=<]([0-9.]+) ?ms",o)]
  m=re.search(r"(\d+) packets transmitted, (\d+) (?:packets )?received",o)
  sent,rcv=(int(m.group(1)),int(m.group(2))) if m else (0,0)
  loss=round(100.0*(sent-rcv)/sent,1) if sent else 100.0
  if not ts: return [int(time.time()),-1,0,loss,-1]
  jit=sum(abs(b-a) for a,b in zip(ts,ts[1:]))/(len(ts)-1) if len(ts)>1 else 0.0
  return [int(time.time()),round(sum(ts)/len(ts),1),round(jit,1),loss,round(max(ts),1)]

def nm_round():
  cfg=netmon_cfg()
  for t in cfg["targets"]:
    _,o,_=cmd(["ping","-n"]+(["-6"] if ":" in t else [])+["-c","10","-i","0.2","-W","1",t],25)
    smp=nm_sample(o)
    with NML:
      sr=NM["s"].setdefault(t,[]); sr.append(smp); del sr[:-NM_KEEP]
  with NML:
    NM["n"]+=1
    if NM["n"]%5==0: wjson(NETMON_HIST,{k:v for k,v in NM["s"].items() if k in cfg["targets"]})

def netmon_loop():
  with NML: NM["s"]=rjson(NETMON_HIST,{})
  while True:
    t0=time.time()
    try:
      if netmon_cfg()["on"]: nm_round()
    except Exception: pass
    time.sleep(max(5,60-(time.time()-t0)))

def netmon_state():
  cfg=netmon_cfg()
  with NML: ser={t:list(NM["s"].get(t,[])) for t in cfg["targets"]}
  return {"on":cfg["on"],"targets":cfg["targets"],"series":ser,"last":{t:(v[-1] if v else None) for t,v in ser.items()}}


def local_addrs():
  rc,o,_=cmd(["ip","-o","addr","show"])
  return set(re.findall(r"inet6? ([0-9a-fA-F:.]+)/",o)) if rc==0 else set()

UDP_SKIP={53,123,5353,1900,137,138}
def udp_flows(text=None,local=None,limit=40):
  # UDP flows that leave this server (UDPGW traffic of the accounts), from the kernel's connection table: did the far end answer?
  # `[UNREPLIED]` = packets went out and nothing came back, which is what a game that shows no ping looks like
  if text is None:
    try: text=open("/proc/net/nf_conntrack",errors="replace").read()
    except OSError: return {"ok":0,"n":0,"unreplied":0,"rows":[]}
  if local is None: local=local_addrs()
  rows=[]
  for l in text.splitlines():
    f=l.split()
    if len(f)<8 or f[2]!="udp": continue
    kv=dict(re.findall(r"(\bsrc|\bdst|\bsport|\bdport)=(\S+)",l)[:4])             # the first four are the original direction
    src,dst=kv.get("src",""),kv.get("dst","")
    if src not in local or src in ("127.0.0.1","::1") or dst in local or dst.startswith(("127.","224.","239.","255.","ff")): continue
    try: dp=int(kv.get("dport","0")); sp=int(kv.get("sport","0")); ttl=int(f[4])
    except ValueError: continue
    if dp in UDP_SKIP: continue
    rows.append({"dst":dst,"port":dp,"sport":sp,"replied":"[UNREPLIED]" not in l,"ttl":ttl})
  rows.sort(key=lambda r:-r["ttl"])
  return {"ok":1,"n":len(rows),"unreplied":sum(1 for r in rows if not r["replied"]),"rows":rows[:limit]}


UDP_CAP_SKIP={123,5353,1900,137,138,51820}
def parse_udp_frame(buf,hatype,proto,pkttype,local):
  # one captured frame -> (direction "out"/"in", remote ip, remote port, local port, payload bytes) for IPv4 UDP of this host, else None.
  # Ethernet frames carry a 14-byte header; tunnel/raw interfaces start with the IP header
  if hatype==1:
    if proto!=0x0800 or len(buf)<14+28: return None
    ip=buf[14:]
  else:
    if not buf or buf[0]>>4!=4: return None
    ip=buf
  ihl=(ip[0]&15)*4
  if len(ip)<ihl+8 or ip[9]!=17 or ip[6]&0x1f or ip[7]: return None                      # not UDP, or a non-first fragment
  src=".".join(map(str,ip[12:16])); dst=".".join(map(str,ip[16:20]))
  sp=(ip[ihl]<<8)|ip[ihl+1]; dp=(ip[ihl+2]<<8)|ip[ihl+3]; ln=max(0,((ip[ihl+4]<<8)|ip[ihl+5])-8)
  if pkttype==4 and src in local and dst not in local: return ("out",dst,dp,sp,ln)
  if pkttype==0 and dst in local and src not in local: return ("in",src,sp,dp,ln)
  return None

def udp_capture(secs=8):
  # records the UDP packets that cross this server for a few seconds (headers only, no payload is read) and counts, per far end, how many
  # went out and how many came back: "out > 0, in = 0" is a game server that does not answer (or an answer that never reaches us)
  secs=min(max(int(secs),2),15); local=local_addrs()
  try: s=socket.socket(socket.AF_PACKET,socket.SOCK_RAW,socket.htons(3)); s.settimeout(0.4)
  except Exception as e: return 500,{"ok":0,"msg":"Packet capture is not available: "+str(e)[:80]}
  agg={}; dns={"out":0,"in":0}; end=time.time()+secs; total=0
  try:
    while time.time()<end:
      try: buf,a=s.recvfrom(65535)
      except socket.timeout: continue
      if a[0]=="lo": continue
      r=parse_udp_frame(buf,a[3],a[1],a[2],local)
      if not r: continue
      d,rip,rp,lp,ln=r
      if rp==53 or lp==53: dns[d]+=1; continue
      if rp in UDP_CAP_SKIP or lp in UDP_CAP_SKIP: continue
      e=agg.setdefault((rip,rp),{"out":0,"in":0,"bytes_out":0,"bytes_in":0}); e[d]+=1; e["bytes_"+d]+=ln; total+=1
  finally: s.close()
  rows=[dict(dst=k[0],port=k[1],**v) for k,v in agg.items()]
  rows.sort(key=lambda r:-(r["out"]+r["in"]))
  return 200,{"ok":1,"secs":secs,"dns":dns,"flows":len(rows),"out":sum(r["out"] for r in rows),"in":sum(r["in"] for r in rows),
              "silent":sum(1 for r in rows if r["in"]==0),"rows":rows[:30]}

def net_sessions():
  # per-connection TCP stats of the clients on the SSH/Dropbear/TLS ports, taken from this server's own TCP stack (ss -ti):
  # the RTT here includes the client's mobile network, so it separates "the server" from "the path to the client"
  pc=rjson(PORTS,{}); tl=tls_cfg()
  ports=set(sshd_ports())|{to_port(x) for x in pc.get("db",[])}|{to_port(x) for x in pc.get("tdb",[])}|set(game_ports())|((set(tl["ports"])|set(tl["tports"])) if tl["on"] else set())
  ports.discard(None)
  rc,o,_=cmd(["ss","-tinH","state","established"],10)
  byip={}
  for u,ips in IPS.items():
    for ip in ips: byip.setdefault(ip,[]).append(u)
  rows=[]; head=None
  for l in (o.splitlines() if rc==0 else []):
    if l[:1] not in (" ","\t"):
      f=l.split(); head=None
      if len(f)>=4 and ":" in f[-1] and ":" in f[-2]:
        lp=f[-2].rsplit(":",1)[1]; pe=f[-1].rsplit(":",1)[0].strip("[]")
        if lp.isdigit() and int(lp) in ports and pe not in ("127.0.0.1","::1"): head=(int(lp),pe)
      continue
    if head is None: continue
    r=re.search(r"\brtt:([0-9.]+)/([0-9.]+)",l); rt=re.search(r"\bretrans:(\d+)/(\d+)",l)
    if r: rows.append({"port":head[0],"peer":head[1],"user":",".join(byip.get(head[1],[])[:2]),"rtt":float(r.group(1)),"var":float(r.group(2)),"retrans":int(rt.group(2)) if rt else 0})
    head=None
  rows.sort(key=lambda x:-x["rtt"])
  rt=sorted(x["rtt"] for x in rows)
  return {"n":len(rows),"median":rt[len(rt)//2] if rt else None,"with_retrans":sum(1 for x in rows if x["retrans"]>0),"rows":rows[:60]}

# ---------- stats & users ----------
def stats():
  try:
    l1=float(open("/proc/loadavg").read().split()[0])
    cpu=min(100.0,round((l1/(os.cpu_count() or 1))*100,1))
  except Exception: cpu=0.0
  try:
    mi={l.split()[0].rstrip(":"):int(l.split()[1]) for l in open("/proc/meminfo") if len(l.split())>=2}
    tot=mi.get("MemTotal",1); mem=round(((tot-mi.get("MemAvailable",0))/tot)*100,1)
  except Exception: mem=0.0
  rx=tx=0
  try:
    for l in open("/proc/net/dev").readlines()[2:]:
      p=l.replace(":"," ").split()
      if p and p[0]!="lo": rx+=int(p[1]); tx+=int(p[9])
  except Exception: pass
  om,_=on_map()
  return {"cpu":cpu,"mem":mem,"rx":round(rx/1048576,1),"tx":round(tx/1048576,1),
          "bv":cmd(["systemctl","is-active","badvpn"])[0]==0,
          "bvt":cmd(["systemctl","is-active","badvpn-t"])[0]==0,
          "db":cmd(["systemctl","is-active","sshplus-dropbear"])[0]==0,
          "dbt":cmd(["systemctl","is-active","sshplus-dropbear-t"])[0]==0,
          "dbg":cmd(["systemctl","is-active","sshplus-dropbear-g"])[0]==0 if game_ports() else None,
          "ssh":cmd(["systemctl","is-active","ssh"])[0]==0 or cmd(["systemctl","is-active","sshd"])[0]==0,
          "on_tot":sum(len(v) for v in om.values()),"om":{k:len(v) for k,v in om.items()}}

def get_users(om):
  pm=passwd_map(); um=pm; lim=read_limits_db(); meta=rjson(META,{}); sh=shadow_map()
  today=int(time.time()//86400); res=[]
  for u in sorted(um):
    hs,ex=sh.get(u,("",""))
    if ex.isdigit():
      es=(datetime(1970,1,1)+timedelta(days=int(ex))).strftime("%Y-%m-%d"); dl=max(0,int(ex)-today); expd=int(ex)<=today
    else: es="Never"; dl=0; expd=False
    m=meta.get(u,{}); q=float(m.get("q",0)); ub=int(m.get("u",0))
    res.append({"u":u,"pw":dec(m.get("pw","")),"lim":int(m.get("lim",lim.get(u,1))),"on":om.get(u,0),"exp":es,"dl":dl,
                "expd":expd,"q":q,"ugb":fmt_traffic(ub),"qfull":(q>0 and ub>=int(q*1073741824)),
                "pt":str(m.get("pt","All")),"tm":"tunnel" if is_tun(pm[u][1]) else "direct","cx":SHELL_OF.get(pm[u][1],("direct","both"))[1],"en":"B" if m.get("en")=="B" else "A","st":m.get("tok",""),"ips":IPS.get(u,[]),"ipc":IPC.get(u,{}),"dev":GRP.get(u,0),
                "drop":sorted(ip for ip,t in DROP.get(u,{}).items() if time.time()-t<300)})
  return res

def refresh_lock(u):
  hs,ex=shadow_map().get(u,("",""))
  m=rjson(META,{}).get(u,{}); q=float(m.get("q",0)); used=int(m.get("u",0))
  over=(q>0 and used>=int(q*1073741824)) or (ex.isdigit() and int(ex)<=int(time.time()//86400))
  if over and not hs.startswith("!"): cmd(["usermod","-L",u])
  if not over and hs.startswith("!"): cmd(["usermod","-U",u])

def user_save(d):
  u=str(d.get("u","")).strip(); pw=str(d.get("pw","")).strip(); edit=bool(d.get("edit"))
  days=int(float(d.get("d") or 0)); lim=max(1,int(float(d.get("l") or 1)))
  q=max(0.0,float(d.get("q") or 0)); pt=str(d.get("pt","All"))[:40]
  if not NAME_RE.match(u) or u in ("root","admin","ubuntu","nobody"): return 400,{"ok":0,"msg":"Invalid username"}
  if ":" in pw or "\n" in pw: return 400,{"ok":0,"msg":"Invalid password"}
  pm=passwd_map(); um=pm
  if edit and u not in um: return 404,{"ok":0,"msg":"User not found"}
  if not edit and not pw: return 400,{"ok":0,"msg":"Password required"}
  if not edit and days<=0: days=30
  cur=pm.get(u,(0,SHELL))[1]; ctm,ccx=SHELL_OF.get(cur,("direct","both")); tmq=str(d.get("tm","")); cxq=str(d.get("cx",""))
  tm=tmq if tmq in ("tunnel","direct") else ctm; cx=cxq if cxq in ("both","normal","tls","game","all") else ccx
  if cx in ("game","all") and tm=="tunnel": return 400,{"ok":0,"msg":"Game accounts are direct-only (they cannot leave through the exit server)"}
  if cx in ("game","all") and not game_ports() and not (edit and ccx==cx): return 400,{"ok":0,"msg":"No game Dropbear port is set (Settings > ports)"}
  shl=shell_for(tm,cx)                          # account type + connection type = login shell
  if tm=="tunnel" and ctm!="tunnel" and not tconf().get("TUN_HOST"):
    return 400,{"ok":0,"msg":"Tunnel is not set up yet (open the Tunnel tab first)"}
  enq=str(d.get("en","")).upper()
  en="B" if enq=="B" else ("A" if enq=="A" else rjson(META,{}).get(u,{}).get("en","A"))   # A = this server, B = second server
  if en=="B":
    if not tconf().get("TUN_HOST"): return 400,{"ok":0,"msg":"Entry via the second server needs the tunnel (open the Tunnel tab first)"}
    if tconf().get("ROUTE","both")=="forward":                       # old v1.2.0 install: switch forwarding on
      c2,r2=tunnel_route_apply("both")
      if c2!=200: return 400,{"ok":0,"msg":"Could not enable entry via the second server: "+str(r2.get("msg",""))}
  ea=["-e",(datetime.utcnow()+timedelta(days=days)).strftime("%Y-%m-%d")] if days>0 else []
  if edit: rc,_,er=cmd(["usermod","-s",shl]+ea+[u])
  else: rc,_,er=cmd(["useradd","-M","-s",shl]+ea+[u])
  if rc!=0: return 400,{"ok":0,"msg":er or "Failed"}
  if os.path.exists(TNET): cmd([TNET,"sync"])
  if edit and shl!=cur:                       # type changed: cut live sessions so they reconnect on the right path
    _,io=on_map(True)
    for pid in io.get(u,[]): kill_pid(pid)
  if pw:
    r=subprocess.run(["chpasswd"],input=f"{u}:{pw}\n",text=True,capture_output=True,env=ENV)
    if r.returncode!=0:
      if not edit: cmd(["userdel","-f",u])
      return 400,{"ok":0,"msg":(r.stderr or "chpasswd failed")[:120]}
  with ML:
    ls=read_limits_db(); ls[u]=lim; write_limits_db(ls)
    meta=rjson(META,{}); m=meta.setdefault(u,newm(lim))
    m["q"]=q; m["pt"]=pt; m["lim"]=lim; m["en"]=en
    if pw: m["pw"]=enc(pw)
    if not m.get("tok"): m["tok"]=secrets.token_hex(12)
    if d.get("rst"): m["u"]=0
    wjson(META,meta)
  refresh_lock(u); sshd_deny_sync()
  return 200,({"ok":1,"warn":"tls_off"} if cx!="normal" and not tls_cfg()["on"] else {"ok":1})

def user_del(d):
  u=str(d.get("u","")).strip()
  if u not in user_uid_map(): return 404,{"ok":0,"msg":"User not found"}
  _,io=on_map(True)
  for pid in io.get(u,[]): kill_pid(pid)
  cmd(["pkill","-9","-u",u]); cmd(["userdel","-f",u]); DROP.pop(u,None)
  with ML:
    ls=read_limits_db(); ls.pop(u,None); write_limits_db(ls)
    meta=rjson(META,{}); meta.pop(u,None); wjson(META,meta)
  if os.path.exists(TNET): cmd([TNET,"sync"])
  sshd_deny_sync()
  return 200,{"ok":1}

def sshd_deny_sync():
  # TLS-only accounts must not log in on the OpenSSH ports either (OpenSSH does not look at the per-instance /etc/shells)
  names=sorted(u for u,(_,sh) in passwd_map().items() if SHELL_OF.get(sh,("","both"))[1]=="tls")
  want=("# generated by the CK.VPN panel: TLS-only accounts\nDenyUsers "+" ".join(names)+"\n") if names else ""
  try:
    with open(SSHDENY) as f: cur=f.read()
  except Exception: cur=""
  if cur==want: return
  try:
    if want:
      with open(SSHDENY,"w") as f: f.write(want)
    elif os.path.exists(SSHDENY): os.remove(SSHDENY)
    if cmd(["sshd","-t"])[0]!=0:                                   # never leave a broken sshd config behind
      if cur:
        with open(SSHDENY,"w") as f: f.write(cur)
      elif os.path.exists(SSHDENY): os.remove(SSHDENY)
      return
    if cmd(["systemctl","reload","ssh"])[0]!=0: cmd(["systemctl","restart","ssh"])
  except Exception: pass

# ---------- ports & BadVPN ----------
def apply_ports(d):
  old=rjson(PORTS,{"ssh":22,"ssh2":2222,"db":[]})
  s1=to_port(d.get("ssh")) or 22; s2=to_port(d.get("ssh2"))
  ssh_set={22,s1}|({s2} if s2 else set())
  panel=to_port(rjson(CFG,{}).get("port",2053)) or 2053
  bvp=to_port(read_bv().get("UDP_PORT",7300)) or 7300
  managed={22,to_port(old.get("ssh")),to_port(old.get("ssh2"))}
  extra=sshd_ports()-managed-ssh_set          # e.g. 9011, defined outside the panel
  reserved=ssh_set|extra|{panel,bvp,bvp+1,2053}|foreign_ports()|tls_taken()|snell_ports_used()
  db=[]; dropped=[]
  for x in d.get("db",[]):
    if str(x).strip()=="": continue
    v=to_port(x)
    if v and v not in reserved and v not in db: db.append(v)
    else: dropped.append(str(x))
  db=db[:6]
  if not db: return 400,{"ok":0,"msg":"At least one valid Dropbear port is required"}
  tdb=[]                                       # Dropbear ports of the tunnel instance
  for x in (d["tdb"] if "tdb" in d else old.get("tdb",[])):
    if str(x).strip()=="": continue
    v=to_port(x)
    if v and v not in reserved and v not in db and v not in tdb: tdb.append(v)
    else: dropped.append(str(x))
  tdb=tdb[:4]
  if not tdb: return 400,{"ok":0,"msg":"At least one valid tunnel Dropbear port is required"}
  gdb=[]                                       # Dropbear ports of the game instance (0..2); an empty list switches the instance off
  for x in (d["gdb"] if "gdb" in d else old.get("gdb",[])):
    if str(x).strip()=="": continue
    v=to_port(x)
    if v and v not in reserved and v not in db and v not in tdb and v not in gdb: gdb.append(v)
    else: dropped.append(str(x))
  gdb=gdb[:2]
  bak=open(SSHCONF).read() if os.path.exists(SSHCONF) else None
  # Port lines in this file that the panel does not manage (e.g. a main SSH port such as 9011 someone put here) are kept as they are
  keep={q for q in (to_port(m) for m in re.findall(r"(?m)^Port[ \t]+(\d+)[ \t]*$",bak or "")) if q}-managed-ssh_set
  lines=[f"Port {x}" for x in sorted(ssh_set|keep)]+[
    "PasswordAuthentication yes","PermitRootLogin yes","UsePAM yes","AllowTcpForwarding yes",
    "AllowStreamLocalForwarding yes","AllowAgentForwarding no","GatewayPorts no","PermitTunnel yes",
    "TCPKeepAlive yes","ClientAliveInterval 30","ClientAliveCountMax 10","MaxSessions 100","MaxStartups 100:30:200"]
  newtxt="\n".join(lines)+"\n"
  open(SSHCONF,"w").write(newtxt)
  rc,_,er=cmd(["sshd","-t"])
  if rc!=0:
    if bak is not None: open(SSHCONF,"w").write(bak)
    return 400,{"ok":0,"msg":"sshd config invalid: "+er[:120]}
  wjson(PORTS,{"ssh":s1,"ssh2":s2,"db":db,"tdb":tdb,"gdb":gdb}); SSHP["t"]=0
  ufw_open(ssh_set|set(db)|set(tdb)|set(gdb)|{panel})
  if bak!=newtxt:                                   # sshd (and with it every SSH port, 9011 included) is only reloaded when its configuration really changed
    if cmd(["systemctl","reload","ssh"])[0]!=0: cmd(["systemctl","restart","ssh"])
  cmd(["systemctl","restart","sshplus-dropbear"]); cmd(["systemctl","restart","sshplus-dropbear-t"]); game_unit_sync()
  if tconf().get("TUN_HOST"): threading.Thread(target=ports_sync,daemon=True).start()
  return 200,{"ok":1,"db":db,"tdb":tdb,"gdb":gdb,"dropped":dropped}

def game_unit_sync():
  # the game Dropbear instance runs only while it has a port
  if game_ports():
    try: tls_shell_files()
    except Exception: pass
    cmd(["systemctl","enable","sshplus-dropbear-g"]); cmd(["systemctl","restart","sshplus-dropbear-g"])
  else: cmd(["systemctl","disable","--now","sshplus-dropbear-g"])

def save_bv(d):
  p=to_port(d.get("p")) or 7300
  pc=rjson(PORTS,{"ssh":22,"ssh2":0,"db":[]})
  used={22,2053,to_port(pc.get("ssh")),to_port(pc.get("ssh2"))}|set(pc.get("db",[]))|set(pc.get("tdb",[]))|set(game_ports())|sshd_ports()|tls_taken()
  if p in used or p+1 in used or p+1>65535: return 400,{"ok":0,"msg":"Port (or port+1, used by the tunnel UDPGW) is already used by SSH/Dropbear/panel"}
  m=min(max(int(float(d.get("m") or 1500)),576),9000)               # a datagram above this size resets the WHOLE UDPGW session (all UDP flows of that client), so never set it below what games send (up to ~1472)
  c=min(max(int(float(d.get("c") or 1000)),1),10000)
  n=min(max(int(float(d.get("n") or 64)),1),1000)
  b=str(d.get("b","127.0.0.1")); b=b if b in ("127.0.0.1","0.0.0.0") else "127.0.0.1"  # nosec B104 - the admin may choose to expose UDPGW
  sb=d.get("s"); sb=65536 if sb in (None,"") else min(max(int(float(sb)),0),16777216)     # --client-socket-sndbuf <bytes / 0> (0 = system default)
  open(BV,"w").write(f"UDP_PORT={p}\nBIND_ADDR={b}\nUDP_MTU={m}\nMAX_CLIENTS={c}\nMAX_CONN={n}\nSEND_BUFFER={sb}\nMSS_CLAMP=1\n")
  if b=="0.0.0.0": ufw_open({p})  # nosec B104
  cmd(["systemctl","restart","badvpn"]); cmd(["systemctl","restart","badvpn-t"])
  if os.path.exists(TNET): cmd([TNET,"sync"])          # UDPGW redirect for tunnel accounts follows the new port
  return 200,{"ok":1}

# ---------- tunnel ----------
# Layer-3 SSH tunnel (ssh -w) between this server and an "exit" server.
# Tunnel accounts are routed through it (see sshplus-tunnel-net), direct accounts are not.
TCONF="/etc/SSHPlus/tunnel.conf"; TKEY="/etc/SSHPlus/tunnel_key"; TKH="/etc/SSHPlus/tunnel_known_hosts"
TNET="/usr/local/bin/sshplus-tunnel-net"; TUN_DEV="tun99"; TUN_ID=99; TUN_LOCAL="10.99.0.1"; TUN_REMOTE="10.99.0.2"
TS={"run":False,"steps":[],"ok":None}; TSL=threading.Lock(); CLI=[False]
HOST_RE=re.compile(r"^[A-Za-z0-9][A-Za-z0-9.-]{0,252}\Z"); TUSER_RE=re.compile(r"^[a-z_][a-z0-9_-]{0,31}\Z")
IP_RE=re.compile(r"^[0-9a-fA-F:.]{3,45}\Z")

# executed on the exit server (stdin of "bash -s")
REMOTE_SCRIPT=r'''set -e
export DEBIAN_FRONTEND=noninteractive
if [ "${SKIP_APT:-0}" != 1 ] && command -v apt-get >/dev/null 2>&1; then apt-get update -y -qq >/dev/null 2>&1 || true; fi
need=""
command -v ip >/dev/null 2>&1 || need="$need iproute2"
command -v iptables >/dev/null 2>&1 || need="$need iptables"
if [ -n "$need" ]; then
  command -v apt-get >/dev/null 2>&1 || { echo "missing:$need (apt-get not found)"; exit 11; }
  apt-get install -y -qq $need >/dev/null 2>&1 || { echo "cannot install:$need"; exit 11; }
fi
if [ ! -c /dev/net/tun ]; then modprobe tun 2>/dev/null || true; mkdir -p /dev/net; [ -c /dev/net/tun ] || mknod /dev/net/tun c 10 200 2>/dev/null || true; chmod 600 /dev/net/tun 2>/dev/null || true; fi
[ -c /dev/net/tun ] || { echo "the exit server has no /dev/net/tun (OpenVZ/LXC VPS: enable TUN/TAP in its provider panel)"; exit 13; }
mkdir -p /etc/ssh/sshd_config.d
CHK='^permittunnel (yes|point-to-point)'
HAD_TUN=0; sshd -T 2>/dev/null | grep -qiE "$CHK" && HAD_TUN=1          # already effective: sshd must not be reloaded again (it also serves this server's own SSH ports)
echo "PermitTunnel yes" > /etc/ssh/sshd_config.d/01-sshplus-tunnel.conf
if ! sshd -T 2>/dev/null | grep -qiE "$CHK"; then
  cp -a /etc/ssh/sshd_config /etc/ssh/sshd_config.sshplus.bak
  sed -i '1i PermitTunnel yes' /etc/ssh/sshd_config
fi
if ! sshd -t 2>/dev/null; then
  rm -f /etc/ssh/sshd_config.d/01-sshplus-tunnel.conf
  [ -f /etc/ssh/sshd_config.sshplus.bak ] && cp -a /etc/ssh/sshd_config.sshplus.bak /etc/ssh/sshd_config
  echo "sshd config invalid after change (rolled back)"; exit 12
fi
sshd -T 2>/dev/null | grep -qiE "$CHK" || { echo "PermitTunnel could not be enabled"; exit 12; }
[ "$HAD_TUN" = 1 ] || (systemctl reload ssh || systemctl reload sshd) >/dev/null 2>&1 || true
printf 'net.ipv4.ip_forward=1\n' > /etc/sysctl.d/98-sshplus-exit.conf
# ports of THIS server that are forwarded through the tunnel to the panel server ("enter via exit server" routing)
if [ "${REV_PORTS+x}" = x ]; then printf '%s\n' "$REV_PORTS" > /etc/sshplus-exit.ports; fi
if [ "${REV_UDP+x}" = x ]; then printf '%s\n' "$REV_UDP" > /etc/sshplus-exit.udp; fi
cat > /usr/local/bin/sshplus-exit.sh <<'XEOF'
#!/bin/bash
r() { t=$1; c=$2; shift 2; iptables -t "$t" -C "$c" "$@" 2>/dev/null || iptables -t "$t" -I "$c" "$@"; }
sysctl -qw net.ipv4.ip_forward=1
r nat POSTROUTING -s 10.99.0.0/30 ! -o tun99 -j MASQUERADE
r filter FORWARD -i tun99 -j ACCEPT
r filter FORWARD -o tun99 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
r mangle FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
# reverse entry: users connect to THIS server's IP, the connection is carried through the tunnel to the panel server
iptables -t nat -N SSHPLUS_REV 2>/dev/null; iptables -t nat -F SSHPLUS_REV
iptables -N SSHPLUS_REVF 2>/dev/null; iptables -F SSHPLUS_REVF
iptables -t nat -C PREROUTING -j SSHPLUS_REV 2>/dev/null || iptables -t nat -I PREROUTING -j SSHPLUS_REV
iptables -C FORWARD -j SSHPLUS_REVF 2>/dev/null || iptables -I FORWARD -j SSHPLUS_REVF
sk=""; ok=""
# entries are "bport:aport" (this server's public port : port on the panel server); a bare number means the same on both
for e in $(tr ',' ' ' < /etc/sshplus-exit.ports 2>/dev/null); do
  case "$e" in *:*) bp=${e%%:*}; ap=${e##*:};; *) bp=$e; ap=$e;; esac
  case "$bp$ap" in ''|*[!0-9]*) continue;; esac
  [ "$bp" -ge 1 ] && [ "$bp" -le 65535 ] && [ "$ap" -ge 1 ] && [ "$ap" -le 65535 ] || continue
  # never take over a port this server itself uses (admin SSH on 22, any service already listening)
  if [ "$bp" = 22 ] || ss -ltnH "sport = :$bp" 2>/dev/null | grep -q .; then sk="$sk $bp:$ap"; continue; fi
  # only connections addressed to THIS server (not traffic of tunnel users going out to the internet on the same port, e.g. :443)
  iptables -t nat -A SSHPLUS_REV ! -i tun99 -m addrtype --dst-type LOCAL -p tcp --dport "$bp" -j DNAT --to-destination "10.99.0.1:$ap"
  iptables -A SSHPLUS_REVF -o tun99 -p tcp --dport "$ap" -j ACCEPT
  ok="$ok $bp:$ap"
done
# UDP (AmneziaWG, Snell's UDP relay): the same, for the ports listed in /etc/sshplus-exit.udp
for e in $(tr ',' ' ' < /etc/sshplus-exit.udp 2>/dev/null); do
  case "$e" in *:*) bp=${e%%:*}; ap=${e##*:};; *) bp=$e; ap=$e;; esac
  case "$bp$ap" in ''|*[!0-9]*) continue;; esac
  [ "$bp" -ge 1 ] && [ "$bp" -le 65535 ] && [ "$ap" -ge 1 ] && [ "$ap" -le 65535 ] || continue
  if [ "$bp" = 22 ] || ss -lunH "sport = :$bp" 2>/dev/null | grep -q .; then continue; fi
  iptables -t nat -A SSHPLUS_REV ! -i tun99 -m addrtype --dst-type LOCAL -p udp --dport "$bp" -j DNAT --to-destination "10.99.0.1:$ap"
  iptables -A SSHPLUS_REVF -o tun99 -p udp --dport "$ap" -j ACCEPT
  udpok=1
done
{ [ -n "$ok" ] || [ -n "$udpok" ]; } && r nat POSTROUTING -o tun99 -j MASQUERADE
echo "REV_OK:${ok# }"; echo "REV_SKIPPED:${sk# }"
XEOF
chmod 755 /usr/local/bin/sshplus-exit.sh
cat > /etc/systemd/system/sshplus-exit.service <<'XEOF'
[Unit]
Description=SSH Plus exit-server NAT for the tunnel
After=network.target
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/bin/sshplus-exit.sh
[Install]
WantedBy=multi-user.target
XEOF
systemctl daemon-reload >/dev/null 2>&1 || true
systemctl enable sshplus-exit.service >/dev/null 2>&1 || true
EXITOUT=$(/usr/local/bin/sshplus-exit.sh)
printf '%s\n' "$EXITOUT"
# firewall of THIS (exit) server: open the published ports
okp=$(printf '%s\n' "$EXITOUT" | sed -n 's/^REV_OK://p')
FWB=none
if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q '^Status: active'; then
  FWB=ufw; for t in $okp; do ufw allow "${t%%:*}/tcp" >/dev/null 2>&1; done
elif command -v firewall-cmd >/dev/null 2>&1 && systemctl is-active --quiet firewalld 2>/dev/null; then
  FWB=firewalld; for t in $okp; do firewall-cmd --permanent --add-port="${t%%:*}/tcp" >/dev/null 2>&1; firewall-cmd --add-port="${t%%:*}/tcp" >/dev/null 2>&1; done
fi
echo "FW_B:$FWB"
echo SSHPLUS_REMOTE_OK
'''

REMOTE_WG=r'''set -e
export DEBIAN_FRONTEND=noninteractive
command -v wg >/dev/null 2>&1 || {
  command -v apt-get >/dev/null 2>&1 || { echo "wireguard-tools is missing (apt-get not found)"; exit 21; }
  apt-get update -y -qq >/dev/null 2>&1 || true
  apt-get install -y -qq wireguard-tools >/dev/null 2>&1 || { echo "cannot install wireguard-tools"; exit 21; }
}
ip link del sshplus-wgtest 2>/dev/null || true
if ip link add sshplus-wgtest type wireguard 2>/dev/null; then ip link del sshplus-wgtest; WGM=kernel
else
  command -v wireguard-go >/dev/null 2>&1 || apt-get install -y -qq wireguard-go >/dev/null 2>&1 || true
  if command -v wireguard-go >/dev/null 2>&1 && [ -c /dev/net/tun ]; then WGM=go
  else echo "this server has no WireGuard support (no kernel module, no wireguard-go / TUN device)"; exit 22; fi
fi
umask 077
mkdir -p /etc/sshplus-wg
[ -s /etc/sshplus-wg/exit.key ] || wg genkey > /etc/sshplus-wg/exit.key
PUB=$(wg pubkey < /etc/sshplus-wg/exit.key)
ip link del tun99 2>/dev/null || true; sleep 0.5
P=${WG_PORT:-51820}; B=$P
while ss -lunH "sport = :$P" 2>/dev/null | grep -q . && [ "$P" -lt $((B+20)) ]; do P=$((P+1)); done
printf 'PEER_PUB=%s\nWG_PORT=%s\nWG_MTU=%s\n' "$PEER_PUB" "$P" "${WG_MTU:-1380}" > /etc/sshplus-wg/exit.conf
cat > /usr/local/bin/sshplus-exit-wg.sh <<'XEOF'
#!/bin/bash
. /etc/sshplus-wg/exit.conf
ip link del tun99 2>/dev/null
if ! ip link add tun99 type wireguard 2>/dev/null; then wireguard-go tun99 >/dev/null 2>&1; sleep 1; fi
wg set tun99 private-key /etc/sshplus-wg/exit.key listen-port "$WG_PORT" peer "$PEER_PUB" allowed-ips 10.99.0.1/32 || exit 1
ip addr replace 10.99.0.2/30 dev tun99
ip link set tun99 mtu "$WG_MTU" up
sysctl -qw net.ipv4.ip_forward=1
XEOF
chmod 755 /usr/local/bin/sshplus-exit-wg.sh
cat > /etc/systemd/system/sshplus-exit-wg.service <<'XEOF'
[Unit]
Description=SSH Plus exit-server WireGuard link
After=network-online.target
Wants=network-online.target
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/bin/sshplus-exit-wg.sh
ExecStop=/bin/sh -c 'ip link del tun99'
[Install]
WantedBy=multi-user.target
XEOF
systemctl daemon-reload >/dev/null 2>&1 || true
systemctl enable sshplus-exit-wg.service >/dev/null 2>&1 || true
/usr/local/bin/sshplus-exit-wg.sh
if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q '^Status: active'; then ufw allow "$P/udp" >/dev/null 2>&1
elif command -v firewall-cmd >/dev/null 2>&1 && systemctl is-active --quiet firewalld 2>/dev/null; then firewall-cmd --permanent --add-port="$P/udp" >/dev/null 2>&1; firewall-cmd --add-port="$P/udp" >/dev/null 2>&1; fi
echo "WG_EXIT_PUB:$PUB"; echo "WG_PORT:$P"; echo "WG_MODE:$WGM"
echo SSHPLUS_WG_OK
'''

def tconf():
  d={}
  try:
    for l in open(TCONF):
      if "=" in l:
        k,v=l.strip().split("=",1); d[k]=v
  except Exception: pass
  return d

def tconf_write(d):
  t=TCONF+".t"
  with open(t,"w") as f: f.write("".join(f"{k}={v}\n" for k,v in d.items()))
  os.chmod(t,0o600); os.replace(t,TCONF)

def tun_users():
  return sorted(u for u,(_,sh) in passwd_map().items() if is_tun(sh))

def tunnel_status(full=False):
  c=tconf(); conf=bool(c.get("TUN_HOST"))
  svc=conf and cmd(["systemctl","is-active","sshplus-tunnel"])[0]==0
  up=bool(svc) and cmd(["ip","link","show",TUN_DEV])[0]==0
  r={"conf":conf,"mode":c.get("TUN_MODE","ssh"),"host":c.get("TUN_HOST",""),"port":to_port(c.get("TUN_PORT",22)) or 22,"user":c.get("TUN_USER",""),
     "exit":c.get("EXIT_IP",""),"since":int(c.get("SINCE","0") or 0),"svc":bool(svc),"up":up,
     "route":"both","rev_ports":[int(x) for x in c.get("REV_PORTS","").split(",") if x.isdigit()],
     "rev_skipped":[int(x) for x in c.get("REV_SKIPPED","").split(",") if x.isdigit()],
     "rev_map":[{"a":int(a),"b":int(b)} for a,b in (x.split(":",1) for x in c.get("REV_MAP","").split(",") if ":" in x) if a.isdigit() and b.isdigit()]}
  if full:
    if up:
      r["up"]=tun_probe()[0]
    r["tdb"]=rjson(PORTS,{}).get("tdb",[]); r["users"]=tun_users(); r["setup"]=ts_snap()
  return r

# --- progress log of the one-click setup
def ts_snap():
  with TSL: return {"run":TS["run"],"ok":TS["ok"],"steps":[dict(x) for x in TS["steps"]]}

def ts_begin(m):
  with TSL: TS["steps"].append({"m":m,"s":"run","d":""})
  if CLI[0]: print("  ... "+m,flush=True)

def ts_end(ok,d=""):
  st={True:"ok",False:"err","warn":"warn"}[ok]
  with TSL:
    if TS["steps"]: TS["steps"][-1]["s"]=st; TS["steps"][-1]["d"]=str(d)[:900]
  if CLI[0]: print(f"      [{st.upper()}] {d}" if d else f"      [{st.upper()}]",flush=True)

def _scrub(t,pw):
  t=str(t or "")
  return t.replace(pw,"***") if pw else t

def _run(c,inp=None,env=None,t=60):
  try:
    r=subprocess.run(c,input=inp,capture_output=True,text=True,timeout=t,env=env or ENV)
    return r.returncode,r.stdout.strip(),r.stderr.strip()
  except Exception as e: return 1,"",str(e)

def _ssh_o(port,key=True):
  o=["-F","/dev/null","-p",str(port),"-o","LogLevel=ERROR","-o","ConnectTimeout=15","-o","ServerAliveInterval=10",
     "-o","GlobalKnownHostsFile=/dev/null","-o","UserKnownHostsFile="+TKH]
  if key: o+=["-i",TKEY,"-o","BatchMode=yes","-o","StrictHostKeyChecking=yes"]
  else: o+=["-o","StrictHostKeyChecking=accept-new","-o","PubkeyAuthentication=no",
            "-o","PreferredAuthentications=password,keyboard-interactive","-o","NumberOfPasswordPrompts=1"]
  return o

def tun_exit_ip():
  urls=[os.environ["SSHPLUS_IPCHECK_URL"]] if os.environ.get("SSHPLUS_IPCHECK_URL") else \
       ["https://api.ipify.org","https://ifconfig.me/ip","https://icanhazip.com"]
  for u in urls:
    rc,o,_=cmd(["curl","-s","--max-time","8","--interface",TUN_LOCAL,u],12)
    if rc==0 and IP_RE.match(o.strip()): return o.strip()
  return ""

_TP={"t":0.0,"v":(False,0.0)}
def tun_probe(force=False):
  # (is data passing through the tunnel, round-trip ms). ICMP first; many exit servers drop ping (firewall), so a TCP connect to its
  # SSH port through the tunnel counts just as well. Cached for a few seconds: the Tunnel tab polls and a connect per poll would be noise.
  if not force and time.time()-_TP["t"]<10: return _TP["v"]
  rc,o,_=cmd(["ping","-c","1","-W","2","-I",TUN_DEV,TUN_REMOTE],6)
  if rc==0:
    m=re.search(r"time=([\d.]+)",o); v=(True,float(m.group(1)) if m else 0.0)
  else:
    port=to_port(tconf().get("TUN_PORT",22)) or 22; t0=time.time(); v=(False,0.0)
    try:
      sk=socket.socket(); sk.settimeout(3); sk.bind((TUN_LOCAL,0)); sk.connect((TUN_REMOTE,port)); sk.close(); v=(True,round((time.time()-t0)*1000,1))
    except Exception: pass
  _TP["t"]=time.time(); _TP["v"]=v; return v

# ---- WireGuard for end users (plain WireGuard, tab "WireGuard"): own interface / subnet / service, separate from the tunnel's WireGuard (wg_*) and from AmneziaWG (awg_*)
WGUF="/etc/SSHPlus/wgu.json"; WGU_CONF="/etc/SSHPlus/wgu0.conf"; WGU_ENV="/etc/SSHPlus/wgu.env"; WGU_DEV="ckwg0"; WGU_NET="10.78.0."
WGU_MTU=1280
WGUS={"run":False,"steps":[],"ok":None}; WGUL=threading.Lock(); WGU_LOCK=threading.RLock(); WGU_LASTC={}
WGU_FORMATS={"conf":("conf","WireGuard config"),"text":("txt","Plain details"),"json":("json","JSON")}

def wgu_cfg():
  d=rjson(WGUF,{}); peers=[]
  for x in d.get("peers",[]):
    if not isinstance(x,dict) or not AWG_NAME_RE.match(str(x.get("name",""))) or not AWG_B64_RE.match(str(x.get("pub",""))): continue
    if not re.match(r"^10\.78\.0\.\d{1,3}\Z",str(x.get("ip",""))): continue
    try: peers.append({"name":x["name"],"pub":x["pub"],"priv":str(x.get("priv","")),"ip":x["ip"],"q":max(0.0,float(x.get("q",0) or 0)),
                       "exp":int(x.get("exp",0) or 0),"used":int(x.get("used",0) or 0),"tm":tm_norm(x.get("tm")),"en":en_norm(x.get("en"))})
    except (ValueError,TypeError): continue
  return {"port":to_port(d.get("port")),"on":bool(d.get("on")),"spub":str(d.get("spub","")),"spriv":str(d.get("spriv","")),"peers":peers}

def wgu_save(c): wjson(WGUF,{"port":c["port"],"on":c["on"],"spub":c["spub"],"spriv":c["spriv"],"peers":c["peers"]})

def wgu_bin(): return shutil.which("wg",path=ENV["PATH"]) or ""

def wgu_keypair():
  rc,pr,_=_run(["wg","genkey"])
  if rc!=0 or not AWG_B64_RE.match(pr): return "","","wg genkey failed"
  rc,pub,_=_run(["wg","pubkey"],inp=pr+"\n")
  if rc!=0 or not AWG_B64_RE.match(pub): return "","","wg pubkey failed"
  return pr,pub,""

def wgu_ip_next(peers):
  used={x.get("ip") for x in peers}
  for i in range(2,254):
    if WGU_NET+str(i) not in used: return WGU_NET+str(i)
  return ""

def wgu_tun_ok(c): return True if not any(x.get("tm")=="tunnel" for x in c["peers"]) else (tun_conf_ok() and tun_table_ok())

def tun_list_sync(a=None):
  # ONE writer for the tunnel's peer list (AmneziaWG + WireGuard accounts that leave through server 2); the tunnel script keeps one `ip rule from <peer> lookup 100` per line
  want="".join(x["ip"]+"\n" for c in (a or awg_cfg(),wgu_cfg()) for x in c["peers"] if x.get("tm")=="tunnel")
  try:
    if (open(AWG_TUNLIST).read() if os.path.exists(AWG_TUNLIST) else "")==want: return
  except OSError: pass
  try: open(AWG_TUNLIST,"w").write(want)
  except OSError: return
  if os.path.exists(TNET): cmd([TNET,"sync"])

def wgu_server_conf(c,today=None,tun_ok=True):
  t="[Interface]\nPrivateKey = %s\nListenPort = %d\n"%(dec(c["spriv"]),c["port"])
  for x in c["peers"]:
    if not awg_over(x,today) and not awg_blocked(x,tun_ok): t+="\n[Peer]\n# %s\nPublicKey = %s\nAllowedIPs = %s/32\n"%(x["name"],x["pub"],x["ip"])
  return t

def wgu_client_conf(c,x,host):
  return ("[Interface]\nPrivateKey = %s\nAddress = %s/32\nDNS = 1.1.1.1, 8.8.8.8\nMTU = %d\n"%(dec(x["priv"]),x["ip"],WGU_MTU)
          +"\n[Peer]\nPublicKey = %s\nEndpoint = %s:%d\nAllowedIPs = 0.0.0.0/0, ::/0\nPersistentKeepalive = 25\n"%(c["spub"],host,c["port"]))

def wgu_write(c):
  old=os.umask(0o077)
  try:
    open(WGU_CONF,"w").write(wgu_server_conf(c,tun_ok=wgu_tun_ok(c)))
    open(WGU_ENV,"w").write("WGU_PORT=%d\nWGU_MTU=%d\nWGU_NET=%s\n"%(c["port"],WGU_MTU,WGU_NET+"0/24"))
  finally: os.umask(old)

def wgu_dump():
  # pub -> {"ep","hs","rx","tx"}; None when the interface does not exist
  if not wgu_bin(): return None
  rc,o,_=cmd(["wg","show",WGU_DEV,"dump"],10)
  if rc!=0: return None
  rows={}
  for i,l in enumerate(o.splitlines()):
    f=l.split("\t")
    if i==0 or len(f)<8: continue
    ep=f[2].rpartition(":")[0].strip("[]") if f[2] not in ("(none)","") else ""
    try: rows[f[0]]={"ep":ep,"hs":int(f[4]),"rx":int(f[5]),"tx":int(f[6])}
    except ValueError: continue
  return rows

def wgu_peer_row(x,dump,now=None):
  r=awg_peer_row(x,dump,now); r["inw"]=in_skipped(x.get("en"),wgu_cfg()["port"]); return r

_WGSUP={"t":0,"v":""}
def wgu_support():
  # wg_local_support() creates and deletes a test interface: once a minute at most, not on every refresh of the tab
  if time.time()-_WGSUP["t"]>60: _WGSUP.update(t=time.time(),v=wg_local_support())
  return _WGSUP["v"]

def wgu_state():
  c=wgu_cfg(); dump=wgu_dump(); up=cmd(["ip","link","show",WGU_DEV])[0]==0 if wgu_bin() else False
  with WGUL: job=json.loads(json.dumps(WGUS))
  return {"installed":bool(wgu_bin()),"support":wgu_support() if wgu_bin() else "","kernel":cmd(["uname","-r"])[1],"on":c["on"],"up":up,"port":c["port"],
          "fw":fw_kind(),"job":job,"net":WGU_NET+"0/24","mtu":WGU_MTU,"peers":[wgu_peer_row(x,dump) for x in c["peers"]]}

def wgu_install_job():
  env=dict(ENV,DEBIAN_FRONTEND="noninteractive")
  def step(label,ok,txt=""):
    with WGUL: WGUS["steps"].append({"t":label,"ok":ok,"x":txt[-300:]})
  try:
    if not shutil.which("apt-get"): step("apt-get not found (Ubuntu/Debian only)",False); return
    for label,c,t in (("apt-get update",["apt-get","update","-qq"],300),("install wireguard-tools",["apt-get","install","-y","-qq","wireguard-tools"],900)):
      try: r=subprocess.run(c,capture_output=True,text=True,timeout=t,env=env); ok=r.returncode==0; out=r.stdout+r.stderr
      except Exception as e: ok=False; out=str(e)
      step(label,ok,out)
      if not ok: return
    cmd(["modprobe","wireguard"])
    if not wgu_bin(): step("the wg command is still missing after the install",False); return
    sup=wg_local_support()
    step("WireGuard is installed (%s)"%({"kernel":"kernel module","go":"wireguard-go"}.get(sup,"")) if sup else "no WireGuard support on this server (no kernel module and no wireguard-go)",bool(sup))
  finally:
    with WGUL: WGUS["run"]=False; WGUS["ok"]=bool(WGUS["steps"]) and all(s["ok"] for s in WGUS["steps"])

def wgu_install():
  with WGUL:
    if WGUS["run"]: return 200,{"ok":1,"running":True}
    WGUS.update(run=True,steps=[],ok=None)
  threading.Thread(target=wgu_install_job,daemon=True).start()
  return 200,{"ok":1}

def wgu_port_taken(pt,own=0):
  # also the tunnel's own WireGuard port and the usual defaults
  return pt in (51820,51821,to_port(tconf().get("WG_PORT",51820))) or udp_taken(pt,"wgu",own)

def hy_port_taken(pt,own=0): return udp_taken(pt,"hy2",own)

def hy_random_port():
  import random
  for _ in range(200):
    p=random.SystemRandom().randint(10000,59999)
    if not hy_port_taken(p) and not snell_port_taken(p): return p
  return 0

def wgu_random_port():
  import random
  for _ in range(200):
    p=random.SystemRandom().randint(10000,59999)
    if not wgu_port_taken(p) and not snell_port_taken(p): return p
  return 0

def wgu_toggle(d):
  with WGU_LOCK: return _wgu_toggle_impl(d)

def _wgu_toggle_impl(d):
  c=wgu_cfg()
  if not d.get("on"):
    cmd(["systemctl","disable","--now","sshplus-wgu"],60)
    if c["on"] and c["port"]: awg_fw(c["port"],False)
    c["on"]=False; wgu_save(c); return 200,dict(wgu_state(),ok=1)
  if not wgu_bin(): return 400,{"ok":0,"msg":"WireGuard is not installed (press Install first)"}
  if not wg_local_support(): return 400,{"ok":0,"msg":"This server has no WireGuard support (kernel module or wireguard-go)"}
  pt=to_port(d.get("port")) or c["port"] or wgu_random_port()
  if not pt: return 400,{"ok":0,"msg":"No free UDP port found"}
  if pt<1024 or wgu_port_taken(pt,c["port"] if c["on"] else 0): return 400,{"ok":0,"msg":"Port must be 1024 or higher and not used by another UDP listener, AmneziaWG, Snell or UDPGW"}
  if c["on"] and pt!=c["port"]: awg_fw(c["port"],False)
  c["port"]=pt
  if not c["spriv"]:
    pr,pub,er=wgu_keypair()
    if er: return 500,{"ok":0,"msg":er}
    c["spriv"]=enc(pr); c["spub"]=pub
  c["on"]=True; wgu_save(c); wgu_write(c); awg_fw(pt,True)
  cmd(["systemctl","enable","sshplus-wgu"]); cmd(["systemctl","restart","sshplus-wgu"],60); time.sleep(2)
  if cmd(["systemctl","is-active","sshplus-wgu"])[0]!=0:
    _,j,_=cmd(["journalctl","-u","sshplus-wgu","-n","6","--no-pager","-o","cat"])
    return 500,dict(wgu_state(),ok=0,msg="WireGuard did not start: "+j[-250:])
  return 200,dict(wgu_state(),ok=1)

def wgu_peer_apply(c,x):
  if not wgu_bin() or cmd(["ip","link","show",WGU_DEV])[0]!=0: return
  if awg_over(x) or awg_blocked(x,wgu_tun_ok(c)): cmd(["wg","set",WGU_DEV,"peer",x["pub"],"remove"])
  else: cmd(["wg","set",WGU_DEV,"peer",x["pub"],"allowed-ips",x["ip"]+"/32"])

def wgu_peer_save(d):
  with WGU_LOCK: return _wgu_peer_save_impl(d)

def _wgu_peer_save_impl(d):
  c=wgu_cfg(); n=str(d.get("u","")).strip(); edit=bool(d.get("edit")); x=next((y for y in c["peers"] if y["name"]==n),None)
  if not wgu_bin(): return 400,{"ok":0,"msg":"WireGuard is not installed (WireGuard tab > Install)"}
  if not c["spub"]: return 400,{"ok":0,"msg":"Enable WireGuard once first (WireGuard tab)"}
  if edit and not x: return 404,{"ok":0,"msg":"Not found"}
  if not edit:
    if not AWG_NAME_RE.match(n): return 400,{"ok":0,"msg":"Name: letters, digits, _ and - (starts with a letter, max 24)"}
    if x: return 400,{"ok":0,"msg":"An account with this name exists"}
    ip=wgu_ip_next(c["peers"])
    if not ip: return 400,{"ok":0,"msg":"No free address left"}
    pr,pub,er=wgu_keypair()
    if er: return 500,{"ok":0,"msg":er}
    x={"name":n,"pub":pub,"priv":enc(pr),"ip":ip,"q":0.0,"exp":0,"used":0,"tm":"direct","en":"A"}; c["peers"].append(x)
  elif d.get("newkey"):
    pr,pub,er=wgu_keypair()
    if er: return 500,{"ok":0,"msg":er}
    if cmd(["ip","link","show",WGU_DEV])[0]==0: cmd(["wg","set",WGU_DEV,"peer",x["pub"],"remove"])
    x["pub"]=pub; x["priv"]=enc(pr); WGU_LASTC.pop(n,None)
  if "tm" in d:
    if tm_norm(d["tm"])=="tunnel" and not tun_conf_ok(): return 400,{"ok":0,"msg":TUN_NEED_MSG}
    x["tm"]=tm_norm(d["tm"])
  old_en=x.get("en","A"); new_en,er=en_check(d,old_en)
  if er: return er
  x["en"]=new_en
  try:
    if str(d.get("q","")).strip()!="": x["q"]=min(max(float(d["q"]),0.0),100000.0)
    days=int(float(d.get("d") or 0))
  except (ValueError,TypeError): return 400,{"ok":0,"msg":"Invalid number"}
  if not edit and days<=0: days=30
  if days>0: x["exp"]=int(time.time()//86400)+min(days,36500)
  if edit and d.get("never"): x["exp"]=0
  if d.get("rst"): x["used"]=0; WGU_LASTC.pop(n,None)
  wgu_save(c); wgu_write(c); tun_list_sync(); wgu_peer_apply(c,x)
  if new_en!=old_en: rev_resync()
  return 200,{"ok":1,"u":n}

def wgu_peer_del(d):
  with WGU_LOCK:
    c=wgu_cfg(); x=next((y for y in c["peers"] if y["name"]==str(d.get("u",""))),None)
    if not x: return 404,{"ok":0,"msg":"Not found"}
    c["peers"].remove(x); wgu_save(c); wgu_write(c); tun_list_sync(); WGU_LASTC.pop(x["name"],None)
    if wgu_bin() and cmd(["ip","link","show",WGU_DEV])[0]==0: cmd(["wg","set",WGU_DEV,"peer",x["pub"],"remove"])
    return 200,{"ok":1}

def wgu_peer_file(name,fmt,host):
  c=wgu_cfg(); x=next((y for y in c["peers"] if y["name"]==name),None)
  if not x or not c["spub"] or fmt not in WGU_FORMATS: return None
  h=host if re.match(r"^[A-Za-z0-9.-]{1,253}\Z",host or "") else (pub_ip()[0] or "SERVER_IP")
  h,_pt=in_ep(x.get("en"),c["port"],h,True)
  if fmt=="conf": t=wgu_client_conf(c,x,h)
  elif fmt=="json":
    t=json.dumps({"name":"CK-"+name,"server":h,"port":c["port"],"address":x["ip"]+"/32","mtu":WGU_MTU,"private_key":dec(x["priv"]),"server_public_key":c["spub"]},indent=2)+"\n"
  else: t="CK.VPN WireGuard account %s\nServer : %s\nUDP port: %d\nAddress: %s/32\nMTU    : %d\nImport the .conf file in any WireGuard app\n"%(name,h,c["port"],x["ip"],WGU_MTU)
  return t,"ck-wg-%s%s.%s"%(name,"" if fmt=="conf" else "-"+fmt,WGU_FORMATS[fmt][0])

def wgu_loop_once():
  c=wgu_cfg()
  if not c["on"] or not c["peers"] or not wgu_bin(): return
  dump=wgu_dump()
  if dump is None: return
  today=int(time.time()//86400); deltas={}; tok=wgu_tun_ok(c)
  tun_list_sync()
  for x in c["peers"]:
    r=dump.get(x["pub"]); d=0
    if r:
      b=r["rx"]+r["tx"]; prv=WGU_LASTC.get(x["name"]); WGU_LASTC[x["name"]]=b
      d=(b-prv if b>=prv else b) if prv is not None else 0
      if d>0: deltas[x["name"]]=d
    else: WGU_LASTC.pop(x["name"],None)
    blk=awg_over(dict(x,used=x["used"]+d),today) or awg_blocked(x,tok)
    if blk and r: cmd(["wg","set",WGU_DEV,"peer",x["pub"],"remove"])
    elif not blk and not r: cmd(["wg","set",WGU_DEV,"peer",x["pub"],"allowed-ips",x["ip"]+"/32"])
  with WGU_LOCK:
    c=wgu_cfg()
    if deltas:
      for x in c["peers"]: x["used"]+=deltas.get(x["name"],0)
      wgu_save(c)
    try:
      if open(WGU_CONF).read()!=wgu_server_conf(c,tun_ok=tok): wgu_write(c)
    except OSError: pass

def wgu_loop():
  while True:
    try: wgu_loop_once()
    except Exception: pass
    time.sleep(USAGE_TICK)

# ---- Hysteria 2 (QUIC / UDP proxy, tab "Hysteria 2"): one process, user:password accounts, volume counted from its traffic-stats API. No Out = server 2 (one process cannot route per user)
HYF="/etc/SSHPlus/hy2.json"; HY_CONF="/etc/SSHPlus/hy2.yaml"; HY_CRT="/etc/SSHPlus/hy2.crt"; HY_KEY="/etc/SSHPlus/hy2.key"; HY_BIN="/usr/local/bin/hysteria"; HY_UNIT="sshplus-hy2"; HY_API=10086
# Out = server 2: a SECOND Hysteria process (own UDP port) runs as the system user sshplus-tun, so the tunnel script marks what it opens; accounts with tm=tunnel are served only by it
HYT_CONF="/etc/SSHPlus/hy2t.yaml"; HYT_CRT="/etc/SSHPlus/hy2t.crt"; HYT_KEY="/etc/SSHPlus/hy2t.key"; HYT_UNIT="sshplus-hy2t"; HYT_API=10087
HYS={"run":False,"steps":[],"ok":None}; HYL=threading.Lock(); HY_LOCK=threading.RLock()
HY_SNI_RE=re.compile(r"^[A-Za-z0-9][A-Za-z0-9.-]{0,251}\.[A-Za-z]{2,}\Z"); HY_PIN_RE=re.compile(r"^([0-9A-F]{2}:){31}[0-9A-F]{2}\Z")
HY_FORMATS={"link":("txt","hy2:// link"),"clash":("yaml","Clash / Mihomo"),"text":("txt","Plain details")}

def hy_cfg():
  d=rjson(HYF,{}); peers=[]
  for x in d.get("peers",[]):
    if not isinstance(x,dict) or not AWG_NAME_RE.match(str(x.get("name",""))) or not x.get("pw"): continue
    try: peers.append({"name":x["name"],"pw":str(x["pw"]),"q":max(0.0,float(x.get("q",0) or 0)),"exp":int(x.get("exp",0) or 0),"used":int(x.get("used",0) or 0),"en":en_norm(x.get("en")),"tm":tm_norm(x.get("tm"))})
    except (ValueError,TypeError): continue
  sni=str(d.get("sni","")); pin=str(d.get("pin",""))
  return {"on":bool(d.get("on")),"port":to_port(d.get("port")),"tport":to_port(d.get("tport")),"sni":sni if HY_SNI_RE.match(sni) else "","pin":pin if HY_PIN_RE.match(pin) else "","secret":str(d.get("secret","")),"obf":re.sub(r"[^A-Za-z0-9_-]","",str(d.get("obf","")))[:64],"peers":peers}

def hy_save(c): wjson(HYF,{k:c.get(k,"") for k in ("on","port","tport","sni","pin","secret","obf","peers")})
def hy_active(x,today=None): return not awg_over(x,today)

def hy_tun_ok(c): return True if not any(x.get("tm")=="tunnel" for x in c["peers"]) else (tun_conf_ok() and tun_table_ok())

def hy_yaml(c,today=None,tun=False,tun_ok=True):
  # tun=False: the direct process (accounts with Out = server 1); tun=True: the tunnel process (Out = server 2; nobody is served while the tunnel is down = fail-closed)
  act=[x for x in c["peers"] if hy_active(x,today) and (x.get("tm")=="tunnel")==tun and (tun_ok or not tun)]
  t="listen: :%d\ntls:\n  cert: %s\n  key: %s\nauth:\n  type: userpass\n  userpass:\n"%(c["tport"] if tun else c["port"],HYT_CRT if tun else HY_CRT,HYT_KEY if tun else HY_KEY)
  t+="".join('    "%s": "%s"\n'%(x["name"],dec(x["pw"])) for x in act) or '    "nobody-%s": "%s"\n'%(c["secret"][:6],c["secret"])           # an empty list is refused by Hysteria: one account nobody has the password of
  if c.get("obf"): t+="obfs:\n  type: salamander\n  salamander:\n    password: %s\n"%c["obf"]                # scrambles the QUIC packets: plain QUIC is dropped by many ISPs
  return t+"trafficStats:\n  listen: 127.0.0.1:%d\n  secret: %s\nmasquerade:\n  type: proxy\n  proxy:\n    url: https://%s/\n    rewriteHost: true\n"%(HYT_API if tun else HY_API,c["secret"],c["sni"])

def hy_has_tun(c): return bool(c["tport"]) and any(x.get("tm")=="tunnel" for x in c["peers"])

def hy_write(c):
  old=os.umask(0o077)
  try:
    open(HY_CONF,"w").write(hy_yaml(c))
    if hy_has_tun(c):
      # the tunnel process runs as sshplus-tun: it reads its own copy of the certificate and key through group nogroup
      tun_user_ensure()
      for src,dst in ((HY_CRT,HYT_CRT),(HY_KEY,HYT_KEY)):
        try: shutil.copyfile(src,dst); os.chmod(dst,0o640); shutil.chown(dst,"root","nogroup")
        except (OSError,LookupError): pass
      open(HYT_CONF,"w").write(hy_yaml(c,tun=True,tun_ok=hy_tun_ok(c))); os.chmod(HYT_CONF,0o640)
      try: shutil.chown(HYT_CONF,"root","nogroup")
      except (OSError,LookupError): pass
  finally: os.umask(old)

def hy_cert(sni):
  # self-signed ECDSA certificate for the SNI; clients pin its SHA-256 (the link carries it). returns (pin, error)
  rc,_,er=_run(["openssl","req","-x509","-newkey","ec","-pkeyopt","ec_paramgen_curve:prime256v1","-nodes","-days","3650","-subj","/CN="+sni,"-keyout",HY_KEY,"-out",HY_CRT])
  if rc!=0: return "",er or "openssl failed"
  os.chmod(HY_KEY,0o600)
  rc,o,er=_run(["openssl","x509","-noout","-fingerprint","-sha256","-in",HY_CRT])
  pin=o.partition("=")[2].strip().upper()
  return (pin,"") if rc==0 and HY_PIN_RE.match(pin) else ("",er or "fingerprint failed")

def hy_traffic():
  # {name: bytes up+down since the last read, both processes}; None when the direct process's API does not answer
  import urllib.request
  c=hy_cfg(); out=None
  for api,need in ((HY_API,True),(HYT_API,hy_has_tun(c) and cmd(["systemctl","is-active",HYT_UNIT])[0]==0)):
    if not need: continue
    try:
      rq=urllib.request.Request("http://127.0.0.1:%d/traffic?clear=1"%api,headers={"Authorization":c["secret"]})
      d=json.loads(urllib.request.urlopen(rq,timeout=5).read().decode())
      out=out or {}
      for k,v in d.items():
        if isinstance(v,dict): out[k]=out.get(k,0)+int(v.get("tx",0))+int(v.get("rx",0))
    except Exception: pass
  return out

def hy_port_of(c,x): return c["tport"] if x.get("tm")=="tunnel" and c["tport"] else c["port"]

def hy_uri(c,x,host,port):
  from urllib.parse import quote
  ob="&obfs=salamander&obfs-password=%s"%c["obf"] if c.get("obf") else ""
  return "hy2://%s:%s@%s:%d/?sni=%s&insecure=1&pinSHA256=%s%s#%s"%(quote(x["name"],safe=""),quote(dec(x["pw"]),safe=""),host,port,c["sni"],c["pin"],ob,quote("CK-"+x["name"]))

def hy_peer_file(name,fmt,host):
  c=hy_cfg(); x=next((y for y in c["peers"] if y["name"]==name),None)
  if not x or not c["pin"] or fmt not in HY_FORMATS: return None
  h=host if re.match(r"^[A-Za-z0-9.-]{1,253}\Z",host or "") else (pub_ip()[0] or "SERVER_IP")
  h,pt=in_ep(x.get("en"),hy_port_of(c,x),h,True)
  if fmt=="link": t=hy_uri(c,x,h,pt)+"\n"
  elif fmt=="clash":
    t="proxies:\n  - name: CK-%s\n    type: hysteria2\n    server: %s\n    port: %d\n    password: \"%s:%s\"\n    sni: %s\n    skip-cert-verify: true\n"%(name,h,pt,x["name"],dec(x["pw"]),c["sni"])+("    obfs: salamander\n    obfs-password: %s\n"%c["obf"] if c.get("obf") else "")
  else: t="CK.VPN Hysteria 2 account %s\nServer : %s\nUDP port: %d\nAuth   : %s:%s\nSNI    : %s\nCertificate pin (SHA-256): %s\nObfuscation: %s\nUse a Hysteria 2 client (insecure=1 with the pin, because the certificate is self-signed)\n"%(name,h,pt,x["name"],dec(x["pw"]),c["sni"],c["pin"],("salamander, password "+c["obf"]) if c.get("obf") else "none")
  return t,"ck-hy2-%s%s.%s"%(name,"" if fmt=="link" else "-"+fmt,HY_FORMATS[fmt][0])

def hy_version():
  # `hysteria version` prints a block-character logo first; the version is on its "Version:" line
  m=re.search(r"^Version:\s*(\S+)",cmd([HY_BIN,"version"])[1],re.M)
  return m.group(1)[:30] if m else ""

def hy_state():
  c=hy_cfg(); now=int(time.time()); dump_ok=os.path.exists(HY_BIN)
  with HYL: job=json.loads(json.dumps(HYS))
  ver=hy_version() if dump_ok else ""
  rows=[{"u":x["name"],"q":x["q"],"ugb":fmt_traffic(x["used"]),"exp":(datetime(1970,1,1)+timedelta(days=x["exp"])).strftime("%Y-%m-%d") if x["exp"] else "Never",
         "dl":max(0,x["exp"]-int(now//86400)) if x["exp"] else 0,"over":awg_over(x),"en":x.get("en","A"),"tm":x.get("tm","direct"),"inw":in_skipped(x.get("en"),hy_port_of(c,x))} for x in c["peers"]]
  return {"installed":dump_ok,"ver":ver,"on":c["on"],"up":cmd(["systemctl","is-active",HY_UNIT])[0]==0,"port":c["port"],"tport":c["tport"],"tup":cmd(["systemctl","is-active",HYT_UNIT])[0]==0,"sni":c["sni"],"fw":fw_kind(),"job":job,"peers":rows}

def hy_install_job():
  def step(label,ok,txt=""):
    with HYL: HYS["steps"].append({"t":label,"ok":ok,"x":txt[-300:]})
  def run(label,c,t=300):
    try: r=subprocess.run(c,capture_output=True,text=True,timeout=t,env=ENV); ok=r.returncode==0; out=r.stdout+r.stderr
    except Exception as e: ok=False; out=str(e)
    step(label,ok,out); return ok
  import tempfile
  try:
    asset={"x86_64":"hysteria-linux-amd64","amd64":"hysteria-linux-amd64","aarch64":"hysteria-linux-arm64","arm64":"hysteria-linux-arm64"}.get(cmd(["uname","-m"])[1])
    if not asset: step("unsupported CPU: "+cmd(["uname","-m"])[1],False); return
    tmp=tempfile.mkdtemp(prefix="hy2")
    try:
      base="https://github.com/apernet/hysteria/releases/latest/download/"; f=tmp+"/hysteria"
      if not run("download "+asset+" (latest Hysteria 2 release)",["curl","-fsSL","--max-time","180","-o",f,base+asset],200): return
      rc,hs,_=cmd(["curl","-fsSL","--max-time","30",base+"hashes.txt"],40)
      m=re.search(r"([0-9a-fA-F]{64})\s+\S*%s\s*$"%re.escape(asset),hs,re.M) if rc==0 else None
      real=hashlib.sha256(open(f,"rb").read()).hexdigest()
      if m and m.group(1).lower()!=real: step("checksum MISMATCH: the download is not the published file",False,"expected %s got %s"%(m.group(1),real)); return
      step("checksum "+("verified (SHA-256 matches hashes.txt)" if m else "NOT verified: hashes.txt could not be read"),True)
      os.chmod(f,0o755); shutil.copy(f,HY_BIN+".new"); os.replace(HY_BIN+".new",HY_BIN)
    finally: shutil.rmtree(tmp,ignore_errors=True)
    v=hy_version()
    step("Hysteria installed: "+(v or "?"),bool(v))
  finally:
    with HYL: HYS["run"]=False; HYS["ok"]=bool(HYS["steps"]) and all(s["ok"] for s in HYS["steps"])

def hy_install():
  with HYL:
    if HYS["run"]: return 200,{"ok":1,"running":True}
    HYS.update(run=True,steps=[],ok=None)
  threading.Thread(target=hy_install_job,daemon=True).start()
  return 200,{"ok":1}

def hy_toggle(d):
  with HY_LOCK: return _hy_toggle_impl(d)

def _hy_toggle_impl(d):
  c=hy_cfg()
  if not d.get("on"):
    cmd(["systemctl","disable","--now",HY_UNIT],60); cmd(["systemctl","disable","--now",HYT_UNIT],60)
    if c["on"] and c["port"]: awg_fw(c["port"],False)
    if c["on"] and c["tport"]: awg_fw(c["tport"],False)
    c["on"]=False; hy_save(c); return 200,dict(hy_state(),ok=1)
  if not os.path.exists(HY_BIN): return 400,{"ok":0,"msg":"Hysteria is not installed (press Install first)"}
  pt=to_port(d.get("port")) or c["port"] or hy_random_port()                # not 443 by default: QUIC on UDP 443 is the most commonly throttled UDP traffic
  if not pt: return 400,{"ok":0,"msg":"No free UDP port found"}
  if hy_port_taken(pt,c["port"] if c["on"] else 0): return 400,{"ok":0,"msg":"This UDP port is used by another listener, AmneziaWG, WireGuard, Snell or UDPGW"}
  if c["on"] and pt!=c["port"]: awg_fw(c["port"],False)
  if not c["pin"] or not (os.path.exists(HY_CRT) and os.path.exists(HY_KEY)):
    c["sni"]=c["sni"] or "www.bing.com"; pin,er=hy_cert(c["sni"])
    if er: return 500,{"ok":0,"msg":er}
    c["pin"]=pin
  if not c["secret"]: c["secret"]=secrets.token_hex(16)
  if not c["obf"]: c["obf"]=secrets.token_hex(8)
  c["port"]=pt; c["on"]=True; hy_save(c); hy_write(c); awg_fw(pt,True)
  cmd(["systemctl","enable",HY_UNIT]); cmd(["systemctl","restart",HY_UNIT],60); time.sleep(2)
  if cmd(["systemctl","is-active",HY_UNIT])[0]!=0:
    _,j,_=cmd(["journalctl","-u",HY_UNIT,"-n","6","--no-pager","-o","cat"])
    return 500,dict(hy_state(),ok=0,msg="Hysteria did not start: "+j[-250:])
  if c["tport"]: awg_fw(c["tport"],True)
  hy_restart_if_changed(hy_cfg())                                         # starts the tunnel process when an account leaves through server 2
  return 200,dict(hy_state(),ok=1)

def hy_rd(p):
  try: return open(p).read()
  except OSError: return ""

def hy_tport_sync(c):
  # the tunnel process needs its own UDP port while an account leaves through server 2 (and the service is on); freed again when none does
  want=c["on"] and any(x.get("tm")=="tunnel" for x in c["peers"])
  if want and not c["tport"]:
    for _ in range(200):
      p=hy_random_port()
      if p and p!=c["port"]: c["tport"]=p; break
    if not c["tport"]: return
    hy_save(c); awg_fw(c["tport"],True)
  elif not want and c["tport"]:
    awg_fw(c["tport"],False); c["tport"]=0; hy_save(c)

def hy_restart_if_changed(c):
  hy_tport_sync(c)
  tun=hy_has_tun(c); tok=hy_tun_ok(c)
  chg=hy_rd(HY_CONF)!=hy_yaml(c); chgt=tun and hy_rd(HYT_CONF)!=hy_yaml(c,tun=True,tun_ok=tok)
  hy_write(c)
  if not c["on"]: return
  if chg: cmd(["systemctl","restart",HY_UNIT],60)
  if tun:
    if chgt or cmd(["systemctl","is-enabled",HYT_UNIT])[0]!=0:
      if os.path.exists(TNET): cmd([TNET,"mark"])                          # the user sshplus-tun may be new: (re)apply the mark rule
      cmd(["systemctl","enable",HYT_UNIT]); cmd(["systemctl","restart",HYT_UNIT],60)
  elif cmd(["systemctl","is-enabled",HYT_UNIT])[0]==0 or cmd(["systemctl","is-active",HYT_UNIT])[0]==0: cmd(["systemctl","disable","--now",HYT_UNIT],60)

def hy_peer_save(d):
  with HY_LOCK: return _hy_peer_save_impl(d)

def _hy_peer_save_impl(d):
  c=hy_cfg(); n=str(d.get("u","")).strip(); edit=bool(d.get("edit")); x=next((y for y in c["peers"] if y["name"]==n),None)
  if not os.path.exists(HY_BIN) or not c["pin"]: return 400,{"ok":0,"msg":"Enable Hysteria 2 once first (Hysteria 2 tab)"}
  if edit and not x: return 404,{"ok":0,"msg":"Not found"}
  if not edit:
    if not AWG_NAME_RE.match(n): return 400,{"ok":0,"msg":"Name: letters, digits, _ and - (starts with a letter, max 24)"}
    if x: return 400,{"ok":0,"msg":"An account with this name exists"}
    x={"name":n,"pw":enc(secrets.token_urlsafe(16)),"q":0.0,"exp":0,"used":0,"en":"A","tm":"direct"}; c["peers"].append(x)
  elif d.get("newkey"): x["pw"]=enc(secrets.token_urlsafe(16))
  old_tm=x.get("tm","direct")
  if "tm" in d:
    if tm_norm(d["tm"])=="tunnel" and not tun_conf_ok(): return 400,{"ok":0,"msg":TUN_NEED_MSG}
    x["tm"]=tm_norm(d["tm"])
  old_en=x.get("en","A"); new_en,er=en_check(d,old_en)
  if er: return er
  x["en"]=new_en
  try:
    if str(d.get("q","")).strip()!="": x["q"]=min(max(float(d["q"]),0.0),100000.0)
    days=int(float(d.get("d") or 0))
  except (ValueError,TypeError): return 400,{"ok":0,"msg":"Invalid number"}
  if not edit and days<=0: days=30
  if days>0: x["exp"]=int(time.time()//86400)+min(days,36500)
  if edit and d.get("never"): x["exp"]=0
  if d.get("rst"): x["used"]=0
  hy_save(c); hy_restart_if_changed(c)
  if new_en!=old_en or (new_en=="B" and x.get("tm")!=old_tm): rev_resync()
  return 200,{"ok":1,"u":n}

def hy_peer_del(d):
  with HY_LOCK:
    c=hy_cfg(); x=next((y for y in c["peers"] if y["name"]==str(d.get("u",""))),None)
    if not x: return 404,{"ok":0,"msg":"Not found"}
    c["peers"].remove(x); hy_save(c); hy_restart_if_changed(c); return 200,{"ok":1}

ANSI_RE=re.compile(r"\x1b\[[0-9;]*m")
def hy_capture(secs=10):
  c=hy_cfg()
  if not c["port"]: return 404,{"ok":0,"msg":"Enable Hysteria 2 first"}
  rows,er=udp_sniff(c["port"],secs)
  if er: return 500,{"ok":0,"msg":er}
  _,j,_=cmd(["journalctl","-u",HY_UNIT,"-n","8","--no-pager","-o","cat"]); j=ANSI_RE.sub("",j)
  up=cmd(["systemctl","is-active",HY_UNIT])[0]==0; pin=sum(r["in"] for r in rows)
  return 200,{"ok":1,"secs":min(max(int(secs),3),20),"rows":rows,"up":up,"log":j[-600:],"verdict":"down" if not up else "none" if pin==0 else "seen"}

def hy_loop_once():
  c=hy_cfg()
  if not c["on"] or not os.path.exists(HY_BIN) or not c["pin"]: return
  t=hy_traffic()
  with HY_LOCK:
    c=hy_cfg()
    if not c["obf"]: c["obf"]=secrets.token_hex(8); hy_save(c)                 # an install from before v2.2.5: obfuscation on, links must be taken again
    if t:
      for x in c["peers"]: x["used"]+=t.get(x["name"],0)
      hy_save(c)
    hy_restart_if_changed(c)

def hy_loop():
  while True:
    try: hy_loop_once()
    except Exception: pass
    time.sleep(USAGE_TICK)

WGPRIV="/etc/SSHPlus/wg_private"; WGPUB="/etc/SSHPlus/wg_public"
def wg_local_support():
  # "kernel" (module in the kernel), "go" (userspace wireguard-go on /dev/net/tun) or "" (not possible here)
  if cmd(["ip","link","add","sshplus-wgtest","type","wireguard"])[0]==0:
    cmd(["ip","link","del","sshplus-wgtest"]); return "kernel"
  return "go" if shutil.which("wireguard-go",path=ENV["PATH"]) and os.path.exists("/dev/net/tun") else ""

def wg_keys():
  # this server's WireGuard key pair (created once); returns (public_key, error)
  if not (os.path.exists(WGPRIV) and os.path.exists(WGPUB)):
    rc,priv,er=_run(["wg","genkey"])
    if rc!=0 or not priv: return "",er or "wg genkey failed"
    rc,pub,er=_run(["wg","pubkey"],inp=priv+"\n")
    if rc!=0 or not pub: return "",er or "wg pubkey failed"
    for f,v in ((WGPRIV,priv),(WGPUB,pub)):
      fd=os.open(f,os.O_WRONLY|os.O_CREAT|os.O_TRUNC,0o600); os.write(fd,(v+"\n").encode()); os.close(fd)
  return open(WGPUB).read().strip(),""

def wg_handshake():
  rc,o,_=cmd(["wg","show",TUN_DEV,"latest-handshakes"])
  return rc==0 and any(x.isdigit() and int(x)>0 for x in o.split())

def tun_local_check():
  # can this server open /dev/net/tun? returns "" or the reason
  try:
    if not os.path.exists("/dev/net/tun"):
      cmd(["modprobe","tun"]); os.makedirs("/dev/net",exist_ok=True)
      if not os.path.exists("/dev/net/tun"):
        import stat; os.mknod("/dev/net/tun",0o600|stat.S_IFCHR,os.makedev(10,200))
    os.close(os.open("/dev/net/tun",os.O_RDWR)); return ""
  except Exception as e: return str(e)

TUN_NOISE=re.compile(r"^(Started|Stopped|Starting|Stopping)\b|\.service: |Main process exited|Failed with result|Scheduled restart|Consumed .*CPU|Deactivated successfully|systemd\[")
def tun_diag(j):
  # the unit's own messages (ssh errors, SSHPLUS-TUNNEL lines) without systemd's start/stop chatter, plus a hint for the usual causes
  lines=[l.strip() for l in j.splitlines() if l.strip() and not TUN_NOISE.search(l)]
  txt="\n".join(lines[-6:])
  hints=[(r"cannot open /dev/net/tun|Tunnel device open failed|/dev/net/tun|TUN/TAP","سرور TUN ندارد (روی OpenVZ/LXC در پنل VPS گزینه‌ی TUN/TAP را روشن کن) / the server has no TUN device"),
         (r"Could not request tunnel forwarding|tun: Operation not permitted|channel \d+: open failed","سرور مقصد تانل را نمی‌پذیرد (PermitTunnel یا TUN در سرور مقصد) / the exit server refused the tunnel (PermitTunnel or TUN there)"),
         (r"Host key verification failed|REMOTE HOST IDENTIFICATION","کلید هاست سرور مقصد عوض شده؛ تانل را حذف و دوباره نصب کن / the exit server's host key changed"),
         (r"Permission denied \(publickey","کلید تانل روی سرور مقصد پذیرفته نشد؛ دوباره نصب کن / the exit server did not accept the tunnel key"),
         (r"Connection (timed out|refused)|No route to host|Network is unreachable","به سرور مقصد نمی‌رسد (فایروال/پورت SSH؟) / cannot reach the exit server (firewall / SSH port?)")]
  h=next((m for p,m in hints if re.search(p,txt,re.I)),"")
  return txt,h

def tunnel_rollback():
  cmd(["systemctl","disable","--now","sshplus-tunnel"])
  for f in (TCONF,TKH):
    try: os.remove(f)
    except OSError: pass
  cmd([TNET,"down"])

def tunnel_setup_run(host,port,user,pw,mode="ssh"):
  with TSL: TS["run"]=True; TS["steps"]=[]; TS["ok"]=None
  wg=(mode=="wg")
  tgt=f"{user}@{host}"; ctx={}
  old_route="both"
  def S(m,fn):
    ts_begin(m)
    try: ok,d=fn()
    except Exception as e: ok,d=False,str(e)
    ts_end(ok,_scrub(d,pw)); return ok is not False
  def f_tools():
    need=("ssh","ssh-keygen","sshpass","ip","iptables","curl","ping")
    if shutil.which("apt-get",path=ENV["PATH"]): _run(["apt-get","update","-y"],t=300)   # prerequisite on this server
    if [c for c in need if not shutil.which(c,path=ENV["PATH"])]:
      _run(["apt-get","install","-y","sshpass","openssh-client","iproute2","iptables","curl","iputils-ping"],t=300)
    miss=[c for c in need if not shutil.which(c,path=ENV["PATH"])]
    if miss: return False,"missing: "+", ".join(miss)
    if wg:
      if not shutil.which("wg",path=ENV["PATH"]): _run(["apt-get","install","-y","wireguard-tools"],t=300)
      if not shutil.which("wg",path=ENV["PATH"]): return False,"wireguard-tools could not be installed (apt-get install wireguard-tools)"
      if not wg_local_support():
        _run(["apt-get","install","-y","wireguard-go"],t=300)
        if not wg_local_support(): return False,"this server cannot create a WireGuard interface (no kernel module and no wireguard-go / TUN). Use the SSH tunnel type instead."
    return True,""
  def f_key():
    if not os.path.exists(TKEY):
      rc,_,er=_run(["ssh-keygen","-q","-t","ed25519","-N","","-f",TKEY,"-C","sshplus-tunnel"])
      if rc!=0: return False,er
    os.chmod(TKEY,0o600); ctx["pub"]=open(TKEY+".pub").read().strip()
    return True,""
  def f_login():
    try: os.remove(TKH)
    except OSError: pass
    env=dict(ENV); env["SSHPASS"]=pw
    rem='K=$(cat); umask 077; mkdir -p ~/.ssh; touch ~/.ssh/authorized_keys; grep -qxF "$K" ~/.ssh/authorized_keys || echo "$K" >> ~/.ssh/authorized_keys; id -u'
    rc,o,er=_run(["sshpass","-e","ssh"]+_ssh_o(port,False)+[tgt,rem],inp=ctx["pub"]+"\n",env=env,t=60)
    if rc==5 or "Permission denied" in er: return False,"رمز عبور یا نام کاربری اشتباه است (wrong password/user)"
    if rc!=0: return False,"اتصال SSH برقرار نشد: "+(er or o or "rc=%d"%rc)[-250:]
    if o.strip().splitlines()[-1:]!=["0"]: return False,"کاربر باید root باشد (برای ساخت کارت شبکه تانل)"
    return True,"کلید SSH روی سرور مقصد نصب شد (رمز ذخیره نمی‌شود)"
  def f_verify():
    rc,o,er=_run(["ssh"]+_ssh_o(port)+[tgt,"echo ok"],t=40)
    return (True,"") if rc==0 and o.endswith("ok") else (False,"ورود با کلید ناموفق: "+(er or o)[-250:])
  def f_remote():
    fixed=ports_autofix(); ufw_open(set(rjson(PORTS,{}).get("db",[]))|set(rjson(PORTS,{}).get("tdb",[]))|set(game_ports()))   # this server first
    if not wg: _run(["ssh"]+_ssh_o(port)+[tgt,"systemctl disable --now sshplus-exit-wg.service >/dev/null 2>&1; ip link show tun99 2>/dev/null | grep -q . && [ -f /etc/sshplus-wg/exit.conf ] && ip link del tun99; true"],t=40)
    mp=rev_map_calc(rev_ports(),remote_listeners(host,port,user))
    ent=",".join("%d:%d"%(b,a) for a,b in sorted(mp.items()))
    rc,o,er=_run(["ssh"]+_ssh_o(port)+[tgt,"bash -s"],inp="export REV_PORTS=%s REV_UDP=%s\n"%(ent,",".join("%d:%d"%(mp.get(p,p),p) for p in rev_udp_ports()))+REMOTE_SCRIPT,t=400)
    if rc!=0 or "SSHPLUS_REMOTE_OK" not in o: return False,(o.splitlines()[-1:] or [er or "failed"])[0][-250:]
    ctx["okm"]={}; ctx["sk"]=[]
    for l in o.splitlines():
      if l.startswith("REV_OK:"):
        for t in l.split(":",1)[1].split():
          b,_,a=t.partition(":")
          if a.isdigit() and b.isdigit(): ctx["okm"][int(a)]=int(b)
      elif l.startswith("REV_SKIPPED:"): ctx["sk"]=[t.partition(":")[2] for t in l.split(":",1)[1].split()]
    if fixed: return True,"تداخل پورت روی این سرور رفع شد: "+", ".join("%d←%d"%(c["from"],c["to"]) for c in fixed)
    return True,"PermitTunnel + ip_forward + NAT روی سرور مقصد فعال شد"
  def f_wg():
    pub,er=wg_keys()
    if er: return False,"WireGuard key: "+er
    env="export WG_PORT=51820 PEER_PUB=%s WG_MTU=1380\n"%pub
    rc,o,er=_run(["ssh"]+_ssh_o(port)+[tgt,"bash -s"],inp=env+REMOTE_WG,t=300)
    if rc!=0 or "SSHPLUS_WG_OK" not in o: return False,(o.splitlines()[-1:] or [er or "failed"])[0][-250:]
    for l in o.splitlines():
      if l.startswith("WG_EXIT_PUB:"): ctx["wgpub"]=l.split(":",1)[1].strip()
      elif l.startswith("WG_PORT:"): ctx["wgport"]=l.split(":",1)[1].strip()
      elif l.startswith("WG_MODE:"): ctx["wgmode"]=l.split(":",1)[1].strip()
    if not ctx.get("wgpub") or not ctx.get("wgport","").isdigit(): return False,"the exit server did not report its WireGuard key / port"
    return True,"WireGuard (%s) UDP %s"%(ctx.get("wgmode","?"),ctx["wgport"])
  def f_local():
    tn=tun_local_check()
    if tn: return False,"این سرور نمی‌تواند /dev/net/tun را باز کند: %s (روی OpenVZ/LXC در پنل VPS گزینه‌ی TUN/TAP را روشن کن)"%tn
    tconf_write({"TUN_HOST":host,"TUN_PORT":port,"TUN_USER":user,"TUN_DEV":TUN_DEV,"TUN_ID":TUN_ID,
                 "TUN_LOCAL":TUN_LOCAL,"TUN_REMOTE":TUN_REMOTE,"SINCE":int(time.time()),"ROUTE":old_route,
                 "TUN_MODE":"wg" if wg else "ssh","TUN_MTU":1380 if wg else 1400,
                 **({"WG_PORT":ctx["wgport"],"WG_EXIT_PUB":ctx["wgpub"]} if wg else {}),
                 "REV_PORTS":",".join(map(str,sorted(ctx.get("okm",{})))),
                 "REV_MAP":",".join("%d:%d"%(a,b) for a,b in sorted(ctx.get("okm",{}).items())),
                 "REV_SKIPPED":",".join(ctx.get("sk",[]))})
    cmd([TNET,"sync"]); cmd(["systemctl","daemon-reload"])
    cmd(["systemctl","enable","sshplus-tunnel"]); cmd(["systemctl","restart","sshplus-tunnel"],30)
    return True,""
  def f_wait():
    if wg:
      for _ in range(45):
        if cmd(["systemctl","is-active","sshplus-tunnel"])[0]==0 and wg_handshake(): break
        time.sleep(1)
      else:
        _,j,_=cmd(["journalctl","-u","sshplus-tunnel","-n","40","--no-pager","-o","cat"],10); txt,_h=tun_diag(j)
        sh=cmd(["wg","show",TUN_DEV])[1].replace("\n"," | ")[:260]
        return False,"WireGuard: no handshake with the exit server. UDP port %s is probably blocked (provider firewall / security group / ufw): open UDP %s on the exit server, or choose the SSH tunnel type. / %s\n%s"%(ctx.get("wgport"),ctx.get("wgport"),sh,txt[-200:])
    for _ in range(40):
      if cmd(["systemctl","is-active","sshplus-tunnel"])[0]==0 and \
         tun_probe(True)[0]:
        return True,f"{TUN_LOCAL} <-> {TUN_REMOTE}"
      time.sleep(1)
    _,j,_=cmd(["journalctl","-u","sshplus-tunnel","-n","60","--no-pager","-o","cat"],10)
    txt,h=tun_diag(j); tn=tun_local_check(); virt=cmd(["systemd-detect-virt"])[1]
    extra=("TUN: "+tn+" | " if tn else "")+("virt: "+virt if virt else "")
    # the link may be up while nothing passes through it: collect what both ends look like (the key login works at this point)
    act=cmd(["systemctl","is-active","sshplus-tunnel"])[0]==0
    if act:
      pg=cmd(["ping","-c","1","-W","2","-I",TUN_DEV,TUN_REMOTE],6); pl=[x for x in (pg[1]+"\n"+pg[2]).splitlines() if x.strip()][-1:]+["tcp:"+("ok" if tun_probe(True)[0] else "fail")]
      loc=cmd(["ip","-br","addr","show",TUN_DEV])[1] or "no "+TUN_DEV
      rem=_run(["ssh"]+_ssh_o(port)+[tgt,"ip -br addr show %s 2>&1; ufw status 2>/dev/null | head -1; iptables -S INPUT 2>/dev/null | head -3"%TUN_DEV],t=30)[1]
      extra+="\nلینک SSH برقرار است ولی داخل تانل ping جواب نمی‌دهد / the SSH link is up but nothing passes: local: %s | ping: %s | exit server: %s"%(loc," ".join(pl),rem.replace("\n"," / ")[:240])
    return False,("تانل بالا نیامد: "+(h+"\n" if h else "")+(extra+"\n" if extra else "")+txt[-300:])
  def f_exit():
    ip=tun_exit_ip()
    if not ip:
      # the link works but nothing reaches the internet through it: say where it stops (DNS? routing here? forwarding / NAT on the exit server?)
      cu=cmd(["curl","-sS","-m","8","--interface",TUN_LOCAL,"-o","/dev/null","-w","%{http_code}","http://1.1.1.1/"],12)
      byip="HTTP "+cu[1] if cu[0]==0 else (cu[2] or "no answer")[-90:]
      rg=cmd(["ip","-4","route","get","1.1.1.1","from",TUN_LOCAL])[1].replace("\n"," ")[:110]
      rem=_run(["ssh"]+_ssh_o(port)+[tgt,"echo ip_forward=$(sysctl -n net.ipv4.ip_forward); iptables -t nat -S POSTROUTING 2>&1 | head -3; iptables -S FORWARD 2>&1 | head -3; ip -4 route show default | head -1"],t=30)[1].replace("\n"," / ")[:330]
      return "warn","تانل برقرار است ولی تست اینترنت از مسیر تانل جواب نداد (سرور مقصد اینترنت دارد؟) / the link is up but the internet is not reachable through it. direct-IP test: %s | route here: %s | exit server: %s"%(byip,rg,rem)
    c=tconf(); c["EXIT_IP"]=ip; tconf_write(c)
    return True,"IP خروجی تانل: "+ip
  try:
    steps=[("بررسی ابزارهای لازم",f_tools),("ساخت کلید SSH مخصوص تانل",f_key),
           (f"اتصال به {host}:{port} با رمز و نصب کلید",f_login),("تست ورود با کلید",f_verify),
           ("آماده‌سازی سرور مقصد (PermitTunnel / فوروارد / NAT)",f_remote)]+([("آماده‌سازی WireGuard روی سرور مقصد",f_wg)] if wg else [])
    ok=True
    for m,f in steps:
      if not S(m,f): ok=False; break
    if ok:
      for m,f in [("راه‌اندازی تانل روی این سرور",f_local),("انتظار برای برقراری تانل",f_wait)]:
        if not S(m,f): ok=False; tunnel_rollback(); break
    if ok: S("تست خروجی اینترنت از مسیر تانل",f_exit)
  except Exception as e:
    ok=False; ts_begin("خطای داخلی"); ts_end(False,_scrub(e,pw))
  with TSL: TS["ok"]=bool(ok); TS["run"]=False
  return bool(ok)

def rev_ports():
  # panel-server ports that can be reached through the exit server's IP: Dropbear ports (direct + tunnel) + 2nd OpenSSH port
  pc=rjson(PORTS,{}); out=[]
  tl=tls_cfg(); extra=(tl["ports"]+tl["tports"]) if tl["on"] else []              # SSH over TLS: the public TLS ports too
  for x in list(pc.get("db",[]))+list(pc.get("tdb",[]))+game_ports()+[pc.get("ssh2",0)]+extra:
    v=to_port(x)
    if v and v!=22 and v not in out: out.append(v)
  for v in rev_extra_tcp():
    if v not in out: out.append(v)
  return out

def rev_extra_tcp():
  # Snell account ports and the Reality port, for accounts that are entered through the exit server
  out=[a["port"] for a in snell_accts() if a.get("en")=="B"]
  rc=rl_cfg()
  if rc["port"] and any(x.get("en")=="B" for x in rc["peers"]): out.append(rc["port"])
  return sorted({v for v in out if v and v!=22})

def rev_udp_ports():
  # UDP: Snell's UDP relay (same port as its TCP) and the AmneziaWG port
  out=[a["port"] for a in snell_accts() if a.get("en")=="B"]
  for ac in (awg_cfg(),wgu_cfg()):
    if ac["port"] and any(x.get("en")=="B" for x in ac["peers"]): out.append(ac["port"])
  hc=hy_cfg()
  out+=[hy_port_of(hc,x) for x in hc["peers"] if x.get("en")=="B" and hy_port_of(hc,x)]
  return sorted({v for v in out if v and v!=22})

def ports_autofix():
  # Dropbear ports (direct + tunnel) that another program already listens on are replaced by free ports
  pc=rjson(PORTS,{"ssh":22,"ssh2":0,"db":[],"tdb":[]}); lis=listen_ports(); foreign=foreign_ports()
  panel=to_port(rjson(CFG,{}).get("port",2053)) or 2053; bvp=to_port(read_bv().get("UDP_PORT",7300)) or 7300
  used=set(lis)|{22,panel,2053,bvp,bvp+1,to_port(pc.get("ssh")),to_port(pc.get("ssh2"))}|sshd_ports()|set(pc.get("db",[]))|set(pc.get("tdb",[]))|set(game_ports())|tls_taken()
  changes=[]
  for key in ("db","tdb","gdb"):
    out=[]
    for x in pc.get(key,[]):
      v=to_port(x)
      if v and v in foreign:
        q=next((q for q in range(v+1,min(v+500,65535)) if q not in used),0)
        if q:
          used.add(q); out.append(q)
          changes.append({"from":v,"to":q,"kind":key,"by":",".join(sorted(lis.get(v,[])))}); continue
      out.append(x)
    pc[key]=out
  if changes:
    wjson(PORTS,pc); SSHP["t"]=0
    ufw_open({c["to"] for c in changes})
    cmd(["systemctl","restart","sshplus-dropbear"]); cmd(["systemctl","restart","sshplus-dropbear-t"]); game_unit_sync()
  return changes

def remote_listeners(host,port,user):
  # TCP ports the exit server already listens on (None if it cannot be asked)
  rc,o,_=_run(["ssh"]+_ssh_o(port)+[f"{user}@{host}","ss -ltnH"],t=40)
  if rc!=0: return None
  res=set()
  for l in o.splitlines():
    f=l.split(); m=re.search(r":(\d+)$",f[3]) if len(f)>=4 else None
    if m: res.add(int(m.group(1)))
  return res

def rev_map_calc(aports,blis):
  # this server's port -> port on the exit server. Same number whenever it is free there; otherwise a nearby free one
  used=set(blis or ())|{22}; m={}
  for p in aports:
    if p not in used: m[p]=p; used.add(p)
  for p in aports:
    if p in m: continue
    for q in [p+10000,p-10000]+list(range(p+1,p+400)):
      if 0<q<65536 and q not in used: m[p]=q; used.add(q); break
  return m

def tunnel_push(mapping,host=None,port=None,user=None,udp=None):
  # (re)applies the exit-server side: NAT, the forwards {a_port: b_port} and the exit server's firewall
  c=tconf(); host=host or c.get("TUN_HOST",""); port=port or to_port(c.get("TUN_PORT",22)) or 22; user=user or c.get("TUN_USER","root")
  ent=",".join("%d:%d"%(b,a) for a,b in sorted(mapping.items()))
  if udp is None: udp=rev_udp_ports()
  pre="export SKIP_APT=1 REV_PORTS=%s REV_UDP=%s\n"%(ent,",".join("%d:%d"%(mapping.get(p,p),p) for p in udp))
  rc,o,er=_run(["ssh"]+_ssh_o(port)+[f"{user}@{host}","bash -s"],inp=pre+REMOTE_SCRIPT,t=120)
  if rc!=0 or "SSHPLUS_REMOTE_OK" not in o: return False,{},[],"",(o.splitlines()[-1:] or [er or "failed"])[0][-200:]
  okm={}; sk=[]; fw="none"
  for l in o.splitlines():
    if l.startswith("REV_OK:"):
      for t in l.split(":",1)[1].split():
        b,_,a=t.partition(":")
        if a.isdigit() and b.isdigit(): okm[int(a)]=int(b)
    elif l.startswith("REV_SKIPPED:"):
      sk=[int(t.partition(":")[2]) for t in l.split(":",1)[1].split() if t.partition(":")[2].isdigit()]
    elif l.startswith("FW_B:"): fw=l.split(":",1)[1].strip() or "none"
  return True,okm,sk,fw,""

def tunnel_route_apply(mode):
  c=tconf()
  if not c.get("TUN_HOST"): return 400,{"ok":0,"msg":"Tunnel is not set up"}
  if mode=="reverse": mode="both"
  if mode not in ("forward","both"): return 400,{"ok":0,"msg":"Invalid routing mode"}
  ports=rev_ports() if mode=="both" else []
  mapping={}
  if ports:
    port=to_port(c.get("TUN_PORT",22)) or 22
    mapping=rev_map_calc(ports,remote_listeners(c.get("TUN_HOST",""),port,c.get("TUN_USER","root")))
  ok,okm,sk,fw,er=tunnel_push(mapping)
  if not ok: return 400,{"ok":0,"msg":"Exit server: "+er}
  c=tconf(); c["ROUTE"]=mode; c["REV_PORTS"]=",".join(map(str,sorted(okm)))
  c["REV_MAP"]=",".join("%d:%d"%(a,b) for a,b in sorted(okm.items())); c["REV_SKIPPED"]=",".join(map(str,sk)); tconf_write(c)
  return 200,{"ok":1,"map":[{"a":a,"b":b} for a,b in sorted(okm.items())],"skipped":sk,"fw_b":fw}

def tunnel_exit_update():
  # rewrites the exit server's scripts/rules from this panel's current version (no re-install, the tunnel and its settings stay) - the
  # exit side is only written at setup, so a panel update that changes it needs this
  c=tconf()
  if not c.get("TUN_HOST"): return 400,{"ok":0,"msg":"Tunnel is not set up"}
  if TS["run"]: return 409,{"ok":0,"msg":"Setup is running"}
  return tunnel_route_apply("forward" if c.get("ROUTE")=="forward" else "both")

def ports_sync():
  # 1) conflicts on this server  2) conflicts / mapping on the exit server  3) firewalls of BOTH servers
  rep={"ok":1,"a_changes":ports_autofix(),"map":[],"skipped":[],"fw_b":"-"}
  pc=rjson(PORTS,{})
  tl=tls_cfg(); rep["fw_a"]=ufw_open(set(pc.get("db",[]))|set(pc.get("tdb",[]))|set(game_ports())|sshd_ports()|((set(tl["ports"])|set(tl["tports"])) if tl["on"] else set()))
  if tconf().get("TUN_HOST"):
    c,r=tunnel_route_apply("both")
    if r.get("ok"): rep["map"]=r["map"]; rep["skipped"]=r["skipped"]; rep["fw_b"]=r.get("fw_b","none")
    else: rep["err"]=r.get("msg","")
  return 200,rep

def tunnel_params(d):
  host=str(d.get("host","")).strip(); port=to_port(d.get("port") or 22); user=str(d.get("user") or "root").strip()
  pw=str(d.get("pw","")).replace("\r","").replace("\n","")
  if not HOST_RE.match(host): return None,(400,{"ok":0,"msg":"Invalid server address"})
  if not port: return None,(400,{"ok":0,"msg":"Invalid SSH port"})
  if not TUSER_RE.match(user): return None,(400,{"ok":0,"msg":"Invalid SSH user"})
  if not pw: return None,(400,{"ok":0,"msg":"Password required"})
  return (host,port,user,pw),None

def tunnel_setup_start(d):
  p,err=tunnel_params(d)
  if err: return err
  p=p+(("wg" if str(d.get("mode","")).lower()=="wg" else "ssh"),)
  with TSL:
    if TS["run"]: return 409,{"ok":0,"msg":"Setup is already running"}
    TS["run"]=True; TS["steps"]=[]; TS["ok"]=None
  threading.Thread(target=tunnel_setup_run,args=p,daemon=True).start()
  return 200,{"ok":1}

def tunnel_restart():
  if not tconf().get("TUN_HOST"): return 400,{"ok":0,"msg":"Tunnel is not set up"}
  cmd(["systemctl","restart","sshplus-tunnel"],30)
  return 200,{"ok":1}

def tunnel_test():
  if not tconf().get("TUN_HOST"): return 400,{"ok":0,"msg":"Tunnel is not set up"}
  if not tun_probe(True)[0]: return 200,{"ok":0,"msg":"Tunnel link is down"}
  ip=tun_exit_ip()
  if not ip: return 200,{"ok":0,"msg":"Link is up but there is no internet through the tunnel"}
  c=tconf(); c["EXIT_IP"]=ip; tconf_write(c)
  return 200,{"ok":1,"ip":ip}

# ---------- Telegram MTProto proxy (Telemt): Fake-TLS, one port, one secret per account; volume / expiry / device limit are enforced by Telemt itself
MTP_BIN="/usr/local/bin/telemt"; MTP_DIR="/etc/CK.VPN/telemt"; MTP_DIR_OLD="/etc/telemt"; MTP_CONF=MTP_DIR+"/telemt.toml"; MTPF="/etc/SSHPlus/mtp.json"; MTP_UNIT="sshplus-mtp"; MTP_HOME="/opt/telemt"
MTP_SVC="/etc/systemd/system/sshplus-mtp.service"; MTP_API="http://127.0.0.1:9091"; MTP_PORTS=(443,8443,2096,2083,4443,9443)
MTPS={"run":False,"steps":[],"ok":None}; MTPL=threading.Lock(); MTP_LOCK=threading.RLock()
MTP_NAME_RE=re.compile(r"^[A-Za-z][A-Za-z0-9_-]{0,23}\Z")

def mtp_cfg():
  d=rjson(MTPF,{}); users=[]
  for x in d.get("users",[]):
    if not isinstance(x,dict) or not MTP_NAME_RE.match(str(x.get("name",""))): continue
    try: users.append({"name":x["name"],"secret":str(x.get("secret","")),"q":max(0.0,float(x.get("q",0) or 0)),"exp":int(x.get("exp",0) or 0),"lim":min(max(int(x.get("lim",0) or 0),0),50)})
    except (ValueError,TypeError): continue
  return {"on":bool(d.get("on")),"port":to_port(d.get("port")),"domain":str(d.get("domain","")),"users":users}

def mtp_save(c):
  wjson(MTPF,{"on":c["on"],"port":c["port"],"domain":c["domain"],"users":c["users"]})

def mtp_exp_str(days): return (datetime(1970,1,1)+timedelta(days=days)).strftime("%Y-%m-%dT00:00:00Z")

MTP_MIDDLE=False                                      # True = through Telegram's middle-end relays (an extra hop = higher ping); False = straight to the data centres

def mtp_toml(c,host=""):
  t=['[general]','use_middle_proxy = %s'%('true' if MTP_MIDDLE else 'false'),'log_level = "normal"','','[general.modes]','classic = false','secure = false','tls = true','',
     '[general.links]','show = "*"']
  if host: t.append('public_host = "%s"'%host)
  t+=['','[server]','port = %d'%c["port"],'','[server.api]','enabled = true','listen = "127.0.0.1:9091"','whitelist = ["127.0.0.1/32", "::1/128"]',
      'minimal_runtime_enabled = false','minimal_runtime_cache_ttl_ms = 1000','','[[server.listeners]]','ip = "0.0.0.0"','',
      '[censorship]','tls_domain = "%s"'%c["domain"],'mask = true','tls_emulation = true','tls_front_dir = "tlsfront"','','[access.users]']
  for x in c["users"]: t.append('%s = "%s"'%(x["name"],dec(x["secret"])))
  t+=['','[access.user_expirations]']+['%s = "%s"'%(x["name"],mtp_exp_str(x["exp"])) for x in c["users"] if x["exp"]]
  t+=['','[access.user_data_quota]']+['%s = %d'%(x["name"],int(x["q"]*1073741824)) for x in c["users"] if x["q"]>0]
  t+=['','[access.user_max_unique_ips]']+['%s = %d'%(x["name"],x["lim"]) for x in c["users"] if x["lim"]>0]
  return "\n".join(t)+"\n"

def mtp_write(c):
  ck_link(MTP_DIR_OLD,MTP_DIR); os.makedirs(MTP_DIR,exist_ok=True); os.makedirs(MTP_HOME,exist_ok=True)
  if not os.path.lexists(MTP_DIR_OLD):
    try: os.symlink(MTP_DIR,MTP_DIR_OLD)
    except OSError: pass
  old=os.umask(0o077)
  try: open(MTP_CONF,"w").write(mtp_toml(c,pub_ip()[0] or ""))
  finally: os.umask(old)
  cmd(["chown","-R","telemt:telemt",MTP_DIR,MTP_HOME])                              # the Telemt API edits this file itself, so the service user must own it

def mtp_unit_text():
  return ("[Unit]\nDescription=Telemt (Telegram MTProto proxy) for CK.VPN\nAfter=network-online.target\nWants=network-online.target\n[Service]\nType=simple\nUser=telemt\nGroup=telemt\n"
          "WorkingDirectory=%s\nExecStart=%s %s\nRestart=on-failure\nRestartSec=3\nLimitNOFILE=65536\nNice=-5\nAmbientCapabilities=CAP_NET_BIND_SERVICE\n"
          "CapabilityBoundingSet=CAP_NET_BIND_SERVICE\nNoNewPrivileges=true\n[Install]\nWantedBy=multi-user.target\n")%(MTP_HOME,MTP_BIN,MTP_CONF)

def mtp_latency_migrate():
  # an earlier version wrote use_middle_proxy = true and a unit without Nice: bring a running install to the current settings once (idempotent)
  if not mtp_cfg()["on"] or not os.path.exists(MTP_CONF): return
  try: t=open(MTP_CONF).read()
  except OSError: return
  want="use_middle_proxy = %s"%("true" if MTP_MIDDLE else "false"); cur=re.search(r"^use_middle_proxy = (true|false)$",t,re.M)
  unit=open(MTP_SVC).read() if os.path.exists(MTP_SVC) else ""
  if (cur and cur.group(0)!=want) or unit!=mtp_unit_text():
    if cur and cur.group(0)!=want: open(MTP_CONF,"w").write(t.replace(cur.group(0),want,1))
    open(MTP_SVC,"w").write(mtp_unit_text()); cmd(["systemctl","daemon-reload"]); cmd(["systemctl","restart",MTP_UNIT],60)

def mtp_api(method,path,body=None):
  # Telemt's control API (127.0.0.1 only); returns (http status, json or None)
  import urllib.request,urllib.error
  req=urllib.request.Request(MTP_API+path,method=method,data=(json.dumps(body).encode() if body is not None else None),headers={"Content-Type":"application/json"})
  try:
    with urllib.request.urlopen(req,timeout=5) as r: return r.status,json.loads(r.read().decode() or "null")
  except urllib.error.HTTPError as e:
    try: return e.code,json.loads(e.read().decode() or "null")
    except Exception: return e.code,None
  except Exception: return 0,None

def mtp_live():
  # {user: info} from Telemt (links, traffic, connected addresses); {} while the service is down
  st,j=mtp_api("GET","/v1/users")
  if st!=200 or not isinstance(j,dict): return {}
  return {u["username"]:u for u in (j.get("data") or []) if isinstance(u,dict) and u.get("username")}

def mtp_pick_port(want=0):
  used=set(listen_ports())|snell_ports_used()|tls_taken()|{22,2053}|set(sshd_ports())|{to_port(x) for k in ("db","tdb","gdb") for x in rjson(PORTS,{}).get(k,[])}
  rc=rl_cfg()
  if rc["on"] and rc["port"]: used.add(rc["port"])
  if want: return want if (want not in used or want==mtp_cfg()["port"]) else 0
  return next((p for p in MTP_PORTS if p not in used),0)

def mtp_state():
  c=mtp_cfg(); now=int(time.time()); live=mtp_live()
  with MTPL: job=json.loads(json.dumps(MTPS))
  rows=[]
  for x in c["users"]:
    u=live.get(x["name"],{}); tls=((u.get("links") or {}).get("tls") or [])
    used=int(u.get("total_octets",0) or 0)
    rows.append({"u":x["name"],"q":x["q"],"lim":x["lim"],"ugb":fmt_traffic(used),"over":bool(x["q"]>0 and used>=x["q"]*1073741824) or bool(x["exp"] and int(now//86400)>=x["exp"]),
                 "exp":(datetime(1970,1,1)+timedelta(days=x["exp"])).strftime("%Y-%m-%d") if x["exp"] else "Never","dl":max(0,x["exp"]-int(now//86400)) if x["exp"] else 0,
                 "ips":list(u.get("active_unique_ips_list") or []),"conns":int(u.get("current_connections",0) or 0),"link":tls[0] if tls else ""})
  return {"installed":os.path.exists(MTP_BIN),"ver":"","on":c["on"],"up":cmd(["systemctl","is-active",MTP_UNIT])[0]==0,"port":c["port"],"domain":c["domain"],
          "job":job,"fw":fw_kind(),"users":rows}

def mtp_install_job():
  env=dict(ENV,DEBIAN_FRONTEND="noninteractive")
  def step(label,ok,txt=""):
    with MTPL: MTPS["steps"].append({"t":label,"ok":ok,"x":txt[-300:]})
  def run(label,c,t=300):
    try: r=subprocess.run(c,capture_output=True,text=True,timeout=t,env=env); ok=r.returncode==0; out=r.stdout+r.stderr
    except Exception as e: ok=False; out=str(e)
    step(label,ok,out); return ok
  import tempfile
  try:
    arch={"x86_64":"x86_64","amd64":"x86_64","aarch64":"aarch64","arm64":"aarch64"}.get(cmd(["uname","-m"])[1].strip())
    if not arch: step("unsupported CPU: "+cmd(["uname","-m"])[1],False); return
    musl="musl" in (cmd(["ldd","--version"])[1]+cmd(["ldd","--version"])[2]).lower()
    asset="telemt-%s-linux-%s.tar.gz"%(arch,"musl" if musl else "gnu")
    tmp=tempfile.mkdtemp(prefix="telemt")
    try:
      z=tmp+"/t.tgz"
      if not run("download "+asset+" (latest Telemt release)",["curl","-fsSL","--max-time","180","-o",z,"https://github.com/telemt/telemt/releases/latest/download/"+asset],200): return
      step("checksum NOT verified: the Telemt project publishes no checksum file for this download",True)
      if not run("unpack",["tar","-xzf",z,"-C",tmp]): return
      src=next((os.path.join(r,"telemt") for r,_,fs in os.walk(tmp) if "telemt" in fs),"")
      if not src: step("telemt is not inside the archive",False); return
      os.chmod(src,0o755); shutil.copy(src,MTP_BIN+".new"); os.replace(MTP_BIN+".new",MTP_BIN)
    finally: shutil.rmtree(tmp,ignore_errors=True)
    if cmd(["id","-u","telemt"])[0]!=0: cmd(["useradd","-d",MTP_HOME,"-m","-r","-U","telemt"])
    step("Telemt installed",True)
  finally:
    with MTPL: MTPS["run"]=False; MTPS["ok"]=bool(MTPS["steps"]) and all(s["ok"] for s in MTPS["steps"])

def mtp_install():
  with MTPL:
    if MTPS["run"]: return 409,{"ok":0,"msg":"Install is already running"}
    MTPS.update(run=True,steps=[],ok=None)
  threading.Thread(target=mtp_install_job,daemon=True).start(); return 200,{"ok":1}

def mtp_toggle(d):
  with MTP_LOCK: return _mtp_toggle_impl(d)

def _mtp_toggle_impl(d):
  c=mtp_cfg()
  if not d.get("on"):
    cmd(["systemctl","disable","--now",MTP_UNIT],60)
    if c["on"] and c["port"]: rl_fw(c["port"],False)
    c["on"]=False; mtp_save(c); return 200,dict(mtp_state(),ok=1)
  if not os.path.exists(MTP_BIN): return 400,{"ok":0,"msg":"Telemt is not installed (press Install first)"}
  pt=mtp_pick_port(to_port(d.get("port"))) if to_port(d.get("port")) else (c["port"] if (c["on"] and c["port"]) else mtp_pick_port())
  if not pt: return 400,{"ok":0,"msg":"No free TCP port (443 / 8443 / ...), or the chosen port is in use"}
  dom=str(d.get("domain","")).strip().lower()
  if dom and not RL_HOST_RE.match(dom): return 400,{"ok":0,"msg":"Invalid domain name"}
  if not dom:
    if c["domain"] and not d.get("rescan"): dom=c["domain"]
    else:
      _,dom=rl_scan()
      if not dom: return 400,{"ok":0,"msg":"None of the candidate sites answered from this server; type a domain (a big site that works from here)"}
  if c["on"] and pt!=c["port"]: rl_fw(c["port"],False)
  c.update(port=pt,domain=dom,on=True); mtp_save(c); mtp_write(c); rl_fw(pt,True)
  open(MTP_SVC,"w").write(mtp_unit_text()); cmd(["systemctl","daemon-reload"])
  cmd(["systemctl","enable",MTP_UNIT]); rc,_,er=cmd(["systemctl","restart",MTP_UNIT],60)
  if rc!=0: return 500,{"ok":0,"msg":"Could not start the service: "+(er or "see journalctl -u %s"%MTP_UNIT)[-200:]}
  return 200,dict(mtp_state(),ok=1)

def mtp_user_save(d):
  with MTP_LOCK: return _mtp_user_save_impl(d)

def _mtp_user_save_impl(d):
  c=mtp_cfg(); n=str(d.get("u","")).strip(); edit=bool(d.get("edit")); x=next((y for y in c["users"] if y["name"]==n),None)
  if not c["port"] or not c["domain"]: return 400,{"ok":0,"msg":"Enable the MTProto proxy once first (MTProto tab)"}
  if edit and not x: return 404,{"ok":0,"msg":"Not found"}
  if not edit:
    if not MTP_NAME_RE.match(n): return 400,{"ok":0,"msg":"Name: letters, digits, _ and - (starts with a letter, max 24)"}
    if x: return 400,{"ok":0,"msg":"An account with this name exists"}
    x={"name":n,"secret":enc(secrets.token_hex(16)),"q":0.0,"exp":0,"lim":0}; c["users"].append(x)
  elif d.get("newsecret"): x["secret"]=enc(secrets.token_hex(16))
  try:
    if str(d.get("q","")).strip()!="": x["q"]=min(max(float(d["q"]),0.0),100000.0)
    if str(d.get("l","")).strip()!="": x["lim"]=min(max(int(float(d["l"])),0),50)
    days=int(float(d.get("d") or 0))
  except (ValueError,TypeError): return 400,{"ok":0,"msg":"Invalid number"}
  if not edit and days<=0: days=30
  if days>0: x["exp"]=int(time.time()//86400)+min(days,36500)
  if edit and d.get("never"): x["exp"]=0
  mtp_save(c); mtp_write(c)
  if cmd(["systemctl","is-active",MTP_UNIT])[0]==0:                                  # live, without dropping the other accounts
    body={"data_quota_bytes":int(x["q"]*1073741824) if x["q"]>0 else None,"expiration_rfc3339":mtp_exp_str(x["exp"]) if x["exp"] else None,
          "max_unique_ips":x["lim"] if x["lim"]>0 else None,"secret":dec(x["secret"])}
    if edit: st,_=mtp_api("PATCH","/v1/users/"+n,body)
    else: st,_=mtp_api("POST","/v1/users",dict({k:v for k,v in body.items() if v is not None},username=n))
    if st not in (200,201,202): cmd(["systemctl","restart",MTP_UNIT],60)            # fallback: the config file already holds the change
    if d.get("rst"): mtp_api("POST","/v1/users/%s/reset-quota"%n,{})
  return 200,{"ok":1,"u":n}

def mtp_user_del(d):
  with MTP_LOCK:
    c=mtp_cfg(); n=str(d.get("u","")); x=next((y for y in c["users"] if y["name"]==n),None)
    if not x: return 404,{"ok":0,"msg":"Not found"}
    c["users"].remove(x); mtp_save(c); mtp_write(c)
    if cmd(["systemctl","is-active",MTP_UNIT])[0]==0:
      st,_=mtp_api("DELETE","/v1/users/"+n)
      if st not in (200,202): cmd(["systemctl","restart",MTP_UNIT],60)
    return 200,{"ok":1}

def tun_accounts_to_direct():
  # Snell / AmneziaWG / Reality accounts that left through server 2 become direct accounts when the tunnel is removed
  n=0; k0=0
  with SNELL_LOCK:
    accts=snell_accts()
    for a in accts:
      if a.get("en")=="B": a["en"]="A"; k0+=1
      if a.get("tm")=="tunnel": a["tm"]="direct"; snell_tun_apply(a["name"],"direct"); cmd(["systemctl","try-restart","sshplus-snell@%s.service"%a["name"]]); n+=1
    if n or k0: snell_accts_save(accts)
  with AWG_LOCK:
    c=awg_cfg(); k=0
    for x in c["peers"]:
      if x.get("en")=="B": x["en"]="A"; k+=1
      if x.get("tm")=="tunnel": x["tm"]="direct"; k+=1
    if k: awg_save(c); awg_write(c); awg_tun_sync(c); n+=k
  with WGU_LOCK:
    c=wgu_cfg(); k=0
    for x in c["peers"]:
      if x.get("en")=="B": x["en"]="A"; k+=1
      if x.get("tm")=="tunnel": x["tm"]="direct"; k+=1
    if k: wgu_save(c); wgu_write(c); tun_list_sync(); n+=k
  with HY_LOCK:
    c=hy_cfg(); k=0
    for x in c["peers"]:
      if x.get("en")=="B": x["en"]="A"; k+=1
      if x.get("tm")=="tunnel": x["tm"]="direct"; k+=1
    if k: hy_save(c); hy_restart_if_changed(c); n+=k
  with RL_LOCK:
    c=rl_cfg(); k=0
    for x in c["peers"]:
      if x.get("en")=="B": x["en"]="A"; k+=1
      if x.get("tm")=="tunnel": x["tm"]="direct"; k+=1
    if k: rl_save(c); rl_write(c); n+=k
  return n

def tunnel_remove():
  if TS["run"]: return 409,{"ok":0,"msg":"Setup is running"}
  if tconf().get("TUN_HOST"):
    try: tunnel_push({})                # take the forwarded ports back on the exit server
    except Exception: pass
    if tconf().get("TUN_MODE")=="wg":
      c0=tconf(); _run(["ssh"]+_ssh_o(to_port(c0.get("TUN_PORT",22)) or 22)+[c0.get("TUN_USER","root")+"@"+c0.get("TUN_HOST",""),"systemctl disable --now sshplus-exit-wg.service >/dev/null 2>&1; ip link del tun99 2>/dev/null; rm -rf /etc/sshplus-wg /usr/local/bin/sshplus-exit-wg.sh /etc/systemd/system/sshplus-exit-wg.service; systemctl daemon-reload >/dev/null 2>&1; true"],t=40)
  _,io=on_map(True); n=0
  for u,(_,sh) in passwd_map().items():
    if is_tun(sh):                      # keep these accounts alive as direct accounts (same connection type)
      cmd(["usermod","-s",shell_for("direct",SHELL_OF[sh][1]),u]); n+=1
      for pid in io.get(u,[]): kill_pid(pid)
  n+=tun_accounts_to_direct()
  tunnel_rollback()
  if os.path.exists(TNET): cmd([TNET,"sync"])
  sshd_deny_sync()
  with TSL: TS["steps"]=[]; TS["ok"]=None
  return 200,{"ok":1,"converted":n}

# ---------- monitor ----------
def mon():
  n=0
  while True:
    try:
      if n%5==0:
        svs=["sshplus-dropbear","sshplus-dropbear-t","badvpn","badvpn-t"]+(["sshplus-dropbear-g"] if game_ports() else [])
        if tconf().get("TUN_HOST"): svs.append("sshplus-tunnel")
        if tls_cfg()["on"]: svs+=list(TLS_SVC)
        for srv in svs:
          if cmd(["systemctl","is-active",srv])[0]!=0:
            cmd(["systemctl","reset-failed",srv]); cmd(["systemctl","restart",srv])
      n+=1
      if n==4:                                                             # once per panel start / update
        threading.Thread(target=ports_sync,daemon=True).start(); sshd_deny_sync()
      if n%20==0:                                                          # every minute: history + Telegram alerts
        prune_auth(); stunnel_log_trim()
        try: alerts_tick(hist_tick())
        except Exception: pass
      cert_reload_check()                                                  # a certificate renewed by certbot's hook is loaded without restarting the panel
      if n%10==1 and os.path.exists(TNET): cmd([TNET,"sync"])     # keep uid rules in line with the accounts
      sessions,io_pids=on_map(True)
      um=user_uid_map(); sh=shadow_map(); lim=read_limits_db(); today=int(time.time()//86400)
      with ML:
        meta=rjson(META,{}); ch=False; active=set()
        for u,pids in io_pids.items():
          m=meta.setdefault(u,newm(lim.get(u,1)))
          for pid in pids:
            active.add(pid)
            try:
              io={}
              for l in open(f"/proc/{pid}/io"):
                k,_,v=l.partition(":"); io[k]=int(v)
              cur=(io.get("rchar",0)+io.get("wchar",0))//2
            except Exception: continue
            prv=PIDS.get(pid,cur if STATE["first"] else 0); PIDS[pid]=cur
            if cur>prv: m["u"]=int(m.get("u",0))+(cur-prv); DAYU[u]=DAYU.get(u,0)+(cur-prv); ch=True
        STATE["first"]=False
        for dead in [k for k in PIDS if k not in active]: PIDS.pop(dead,None)
        for u in um:
          m=meta.setdefault(u,newm(lim.get(u,1)))
          hs,ex=sh.get(u,("",""))
          q=float(m.get("q",0)); used=int(m.get("u",0))
          over=(q>0 and used>=int(q*1073741824)) or (ex.isdigit() and int(ex)<=today)
          if over:
            if not hs.startswith("!"): cmd(["usermod","-L",u])
            for pid in io_pids.get(u,[]): kill_pid(pid)
            continue
          ulim=max(1,int(m.get("lim",lim.get(u,1))))
          sp=sessions.get(u,[])
          if len(sp)>1 and len(limit_groups(sp,SIP))>ulim:
            # over the limit: the devices (client IPs) that were there first keep working, the newer ones are cut
            vic,dips=limit_victims(sp,ulim,SIP,{p:pid_start(p) for p in sp},ss_idle())
            for p in vic: kill_pid(p)
            for ip in (dips or ["?"]): DROP.setdefault(u,{})[ip]=time.time()
        if ch: wjson(META,meta)
    except Exception: pass
    time.sleep(3)

# ---------- v1.5: secrets at rest, TLS, backup, Telegram, templates/bulk, subscription links, history ----------
try:
  from cryptography.fernet import Fernet, InvalidToken
  HAVE_FERNET=True
except Exception: HAVE_FERNET=False
try:
  import qrcode, qrcode.image.svg
  HAVE_QR=True
except Exception: HAVE_QR=False

SECRETK="/etc/SSHPlus/secret.key"; CERT="/etc/SSHPlus/panel.crt"; CKEY="/etc/SSHPlus/panel.key"
TGC="/etc/SSHPlus/telegram.json"; TGS="/etc/SSHPlus/tg_state.json"; TPL="/etc/SSHPlus/templates.json"; HIST="/etc/SSHPlus/history.json"
VERSION="__VERSION__"
SRV=[None]; _FER=[None]; DAYU={}; TG={"off":0,"tun":None,"cpu":0,"mem":0,"tdown":0,"via":"direct"}
PWCH="abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789"

# ---- 3) user passwords are encrypted at rest (key in a separate root-only file)
def fer():
  if not HAVE_FERNET: return None
  if _FER[0] is None:
    try: k=open(SECRETK,"rb").read().strip()
    except Exception:
      k=Fernet.generate_key(); fd=os.open(SECRETK,os.O_WRONLY|os.O_CREAT|os.O_TRUNC,0o600); os.write(fd,k); os.close(fd)
    _FER[0]=Fernet(k)
  return _FER[0]

def enc(s):
  f=fer(); s=str(s or "")
  return ("enc:"+f.encrypt(s.encode()).decode()) if (f and s) else s

def dec(s):
  s=str(s or "")
  if not s.startswith("enc:"): return s
  f=fer()
  try: return f.decrypt(s[4:].encode()).decode() if f else ""
  except Exception: return ""

def migrate_secrets():
  if not fer(): return
  with ML:
    meta=rjson(META,{}); ch=False
    for u,m in meta.items():
      v=m.get("pw","")
      if v and not str(v).startswith("enc:"): m["pw"]=enc(v); ch=True
      if not m.get("tok"): m["tok"]=secrets.token_hex(12); ch=True
    if ch: wjson(META,meta)
  t=rjson(TGC,{}); ch=False
  for k in ("token","bpass"):
    if t.get(k) and not str(t[k]).startswith("enc:"): t[k]=enc(t[k]); ch=True
  if ch: wjson(TGC,t)

# ---- 1) HTTPS (self-signed by default, own certificate can be uploaded) + forced password change
def ensure_cert():
  if os.path.exists(CERT) and os.path.exists(CKEY): return True
  cmd(["openssl","req","-x509","-newkey","rsa:2048","-nodes","-days","3650","-subj","/CN=CK.VPN","-keyout",CKEY,"-out",CERT],90)
  try: os.chmod(CKEY,0o600)
  except Exception: pass
  return os.path.exists(CERT) and os.path.exists(CKEY)

def tls_ctx(cert=CERT,key=CKEY):
  c=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.minimum_version=ssl.TLSVersion.TLSv1_2; c.load_cert_chain(cert,key); return c

def cert_info():
  rc,o,_=cmd(["openssl","x509","-in",CERT,"-noout","-subject","-enddate","-issuer"])
  return o if rc==0 else ""

def cert_save(d):
  cp=str(d.get("cert","")).strip()+"\n"; kp=str(d.get("key","")).strip()+"\n"
  if len(cp)>40000 or len(kp)>40000 or "BEGIN" not in cp or "PRIVATE KEY" not in kp: return 400,{"ok":0,"msg":"Invalid PEM (need certificate chain + private key)"}
  t1=CERT+".new"; t2=CKEY+".new"
  try:
    for f,v in ((t1,cp),(t2,kp)):
      fd=os.open(f,os.O_WRONLY|os.O_CREAT|os.O_TRUNC,0o600); os.write(fd,v.encode()); os.close(fd)
    ctx=tls_ctx(t1,t2)                         # raises if the key does not match the certificate
  except Exception as e:
    for f in (t1,t2):
      try: os.remove(f)
      except OSError: pass
    return 400,{"ok":0,"msg":"Certificate/key rejected: "+str(e)[:100]}
  os.replace(t1,CERT); os.replace(t2,CKEY)
  if SRV[0] is not None: SRV[0].ctx=ctx
  tls_reload()                                   # the SSH-TLS front uses the same certificate
  return 200,{"ok":1}

def must_change():
  return str(rjson(CFG,{"password":"admin"}).get("password","admin")).strip()=="admin"

# ---- 8) SSH over TLS: stunnel (public) -> Dropbear on 127.0.0.1 (one instance per account type).
#         The certificate + domain are shared with the panel's own HTTPS, so there is a single place to manage them.
TLSC="/etc/SSHPlus/tls.json"; STUN_CONF="/etc/SSHPlus/stunnel.conf"; ETC_SHELLS="/etc/shells"; SHELLS_DIR="/etc/SSHPlus"; TLSFW="/usr/local/bin/sshplus-tls-fw"; STUNLOG="/var/log/sshplus/stunnel.log"
TLS_SVC=("sshplus-dropbear-s","sshplus-dropbear-ts","sshplus-stunnel")
HOOK_PATH="/etc/letsencrypt/renewal-hooks/deploy/ckvpn.sh"
TJ={"run":False,"steps":[],"ok":None,"domain":""}; TJL=threading.Lock(); TAL=threading.Lock()
DOM_RE=re.compile(r"^(?=.{4,253}$)([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}\Z")
DUCK_RE=re.compile(r"^[a-z0-9][a-z0-9-]{0,62}\Z"); DUCKTOK_RE=re.compile(r"^[0-9A-Fa-f-]{8,64}\Z")
MAIL_RE=re.compile(r"^(?!-)[^@\s\"']{1,64}@[^@\s\"']{1,200}\.[^@\s\"']{2,24}\Z")
WILD={"sslip":"sslip.io","nip":"nip.io"}          # wildcard-DNS services: <ip-with-dashes>.<suffix> resolves to that IP (no account needed)
DUCK_URL=os.environ.get("SSHPLUS_DUCK_URL","https://www.duckdns.org/update")

def tls_cfg():
  d=rjson(TLSC,{})
  def pl(k,df):
    out=[]
    for x in d.get(k,df):
      v=to_port(x)
      if v and v not in out: out.append(v)
    return out[:3]
  md=d.get("mode") if d.get("mode") in ("self","own","free") else "self"
  try: pi=max(0,min(10000,int(d.get("perip",100))))              # max concurrent connections per client IP on the TLS ports (0 = no limit)
  except Exception: pi=100
  return {"on":bool(d.get("on")),"ports":pl("ports",[443]),"tports":pl("tports",[8843]),"bd":to_port(d.get("bd")) or 40100,"bt":to_port(d.get("bt")) or 40120,
          "mode":md,"domain":str(d.get("domain","")),"prov":str(d.get("prov","")),"suffix":str(d.get("suffix","")),"duckname":str(d.get("duckname","")),
          "duck":bool(d.get("duck")),"email":str(d.get("email","")),"staging":bool(d.get("staging")),
          "lineage":str(d.get("lineage","")),"perip":pi}

def tls_lineage(c):
  # certbot lineage (cert-name) of the certificate that is installed: recorded when it was issued, otherwise derived from the flag
  rec=str(c.get("lineage","")); dom=str(c.get("domain",""))
  return rec if rec and (rec==dom or rec==dom+"-staging") else (dom+("-staging" if c.get("staging") else "") if dom else "")

def tls_back_ports(c):
  return set(range(c["bd"],c["bd"]+TLS_BACKENDS))|set(range(c["bt"],c["bt"]+TLS_BACKENDS))

def tls_taken(c=None):
  # ports this feature owns (public TLS ports + the local Dropbear back ends): other settings must not use them
  c=c or tls_cfg(); return set(c["ports"])|set(c["tports"])|tls_back_ports(c)

def tls_reserved(c=None):
  c=c or tls_cfg(); pc=rjson(PORTS,{})
  panel=to_port(rjson(CFG,{}).get("port",2053)) or 2053; bvp=to_port(read_bv().get("UDP_PORT",7300)) or 7300
  return {22,80,panel,2053,bvp,bvp+1,to_port(pc.get("ssh")),to_port(pc.get("ssh2"))}|tls_back_ports(c)|{to_port(x) for x in pc.get("db",[])}|{to_port(x) for x in pc.get("tdb",[])}|set(game_ports())|sshd_ports()|snell_ports_used()

def cert_meta():
  rc,o,_=cmd(["openssl","x509","-in",CERT,"-noout","-subject","-issuer","-enddate"])
  if rc!=0: return {}
  m={}
  for l in o.splitlines():
    k,_,v=l.partition("="); m[k.strip()]=v.strip()
  cn=re.search(r"CN\s*=\s*([^,/]+)",m.get("subject","")); left=None
  try: left=(datetime.strptime(re.sub(r"\s+"," ",m.get("notAfter","")),"%b %d %H:%M:%S %Y GMT")-datetime.utcnow()).days
  except Exception: pass
  return {"cn":cn.group(1).strip() if cn else "","issuer":m.get("issuer",""),"self":m.get("issuer","x")==m.get("subject","y"),"days":left,"end":m.get("notAfter","")}

def have(name): return shutil.which(name,path=ENV["PATH"]) is not None

def tls_brief():
  c=tls_cfg()
  return {"on":c["on"],"up":c["on"] and cmd(["systemctl","is-active","sshplus-stunnel"])[0]==0,"ports":c["ports"],"tports":c["tports"],"dom":c["domain"]}

def tj_snap():
  with TJL: return {"run":TJ["run"],"ok":TJ["ok"],"domain":TJ["domain"],"steps":[dict(x) for x in TJ["steps"]]}

def tj_begin(m):
  with TJL: TJ["steps"].append({"m":m,"s":"run","d":""})

def tj_note(d):
  with TJL:
    if TJ["steps"] and TJ["steps"][-1]["s"]=="run": TJ["steps"][-1]["d"]=str(d)[:500]

def run_live(c,t=150,env=None):
  # like _run, but shows the last output lines under the running step and, on timeout, kills the WHOLE process group
  # (subprocess.run only kills its direct child: a certbot that is stuck on the network could hold the job for ever)
  import signal
  try: pr=subprocess.Popen(c,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,env=env or ENV,start_new_session=True)
  except Exception as e: return 1,str(e),False
  lines=[]
  def rd():
    try:
      for l in pr.stdout: lines.append(l.rstrip())
    except Exception: pass
  th=threading.Thread(target=rd,daemon=True); th.start()
  t0=time.time(); to=False
  while pr.poll() is None:
    el=int(time.time()-t0)
    if el>=t:
      to=True
      try: os.killpg(pr.pid,signal.SIGKILL)
      except OSError: pass
      break
    tj_note("%ds / %ds  %s"%(el,t," | ".join(x for x in lines[-2:] if x)[-300:]))
    time.sleep(1)
  try: pr.wait(5)
  except Exception: pass
  th.join(2)
  return (pr.returncode if pr.returncode is not None else 1),"\n".join(lines),to

def acme_reach(stg=False):
  # can this server open the Let's Encrypt API at all? (blocked / filtered servers hang here and certbot then waits for minutes)
  import urllib.request
  u="https://acme-%sv02.api.letsencrypt.org/directory"%("staging-" if stg else "")
  try: urllib.request.urlopen(urllib.request.Request(u,headers={"User-Agent":"ck-vpn-panel"}),timeout=15).read(200); return True,""
  except Exception as e: return False,str(e)[:160]

def tj_end(ok,d=""):
  st={True:"ok",False:"err","warn":"warn"}[ok]
  with TJL:
    if TJ["steps"]: TJ["steps"][-1]["s"]=st; TJ["steps"][-1]["d"]=str(d)[:500]

_CIP={"t":0.0,"v":{}}
def tls_client_ips():
  # local source port stunnel used towards Dropbear -> the real client address (from stunnel's own log)
  if time.time()-_CIP["t"]<4: return _CIP["v"]
  conns={}; res={}
  try:
    with open(STUNLOG,"rb") as f:
      f.seek(0,2); n=f.tell(); f.seek(max(0,n-400000)); data=f.read().decode("utf-8","replace")
    for l in data.splitlines():
      m=re.search(r"LOG5\[(\d+)\]: Service \[[^\]]+\] accepted connection from (\S+)$",l)
      if m: conns[m.group(1)]=m.group(2).rsplit(":",1)[0]; continue
      m=re.search(r"LOG5\[(\d+)\]: Service \[[^\]]+\] connected remote server from 127\.0\.0\.1:(\d+)$",l)
      if m and m.group(1) in conns: res[int(m.group(2))]=conns[m.group(1)]
  except Exception: pass
  _CIP["t"]=time.time(); _CIP["v"]=res; return res

def stunnel_log_trim():
  try:
    if os.path.getsize(STUNLOG)>8*1048576: os.truncate(STUNLOG,0)
  except OSError: pass

def tls_manual_text(x):
  # everything an app that has no import link needs, plus an OpenSSH one-liner
  t=x.get("tls")
  if not t: return ""
  h=t["host"]; sni=t.get("sni") or ""
  return ("SSH over TLS\nHost: %s\nTLS port(s): %s\nSNI: %s\nUsername: %s\nPassword: %s\nAllow untrusted certificate: %s\n"
          "OpenSSH: ssh -o ProxyCommand=\"openssl s_client -quiet -connect %s:%d%s\" %s@%s")%(
          h,", ".join(map(str,t["ports"])),sni or "-",x["u"],x["pw"],"yes (self-signed)" if t.get("insecure") else "no",
          h,t["ports"][0]," -servername "+sni if sni else "",x["u"],h)

def tls_state():
  c=tls_cfg(); svc={s:(cmd(["systemctl","is-active",s])[0]==0) for s in TLS_SVC}; lis=listen_ports()
  return {"cfg":c,"svc":svc,"up":c["on"] and all(svc.values()),"cert":cert_meta(),"https":bool(SRV[0] and SRV[0].ctx is not None),
          "ports_up":{str(p):(p in lis) for p in sorted(c["ports"]+c["tports"])},"installed":{"stunnel":have("stunnel"),"certbot":have("certbot")},
          "job":tj_snap(),"fer":HAVE_FERNET}

def tls_shell_files():
  # per-instance /etc/shells: a Dropbear instance only accepts the account shells it is meant to serve
  try: base=[l.rstrip("\n") for l in open(ETC_SHELLS)]
  except Exception: base=["/bin/sh","/bin/bash"]
  mine=set(SHELLS.values()); clean=[l for l in base if l and l not in mine]
  for sh in SHELLS.values():                                      # panel updated without re-running the installer: make sure every login shell exists
    try:
      if not os.path.exists(sh) and os.path.exists(SHELL): shutil.copy2(SHELL,sh)
      if os.path.exists(sh) and sh not in base: open(ETC_SHELLS,"a").write(sh+"\n")
    except Exception: pass
  allow={"direct":("direct","normal"),"tunnel":("tunnel","normal"),"tlsd":("direct","tls"),"tlst":("tunnel","tls")}
  for k,(tm,cx) in allow.items():
    fp=os.path.join(SHELLS_DIR,"shells."+k)
    extra=[SHELLS[("direct","all")]] if tm=="direct" else []                  # an "all" account is served by the plain, TLS and game instances
    with open(fp,"w") as f: f.write("\n".join(clean+[SHELLS[(tm,"both")],SHELLS[(tm,cx)]]+extra)+"\n")
    os.chmod(fp,0o644)
  fp=os.path.join(SHELLS_DIR,"shells.game")                      # game instance: game accounts only
  with open(fp,"w") as f: f.write("\n".join(clean+[SHELLS[("direct","game")],SHELLS[("direct","all")]])+"\n")
  os.chmod(fp,0o644)

def stunnel_write(c):
  L=["; generated by the CK.VPN panel - changes are overwritten","foreground = yes","pid =","debug = 5","output = "+STUNLOG,"sslVersionMin = TLSv1.2",
     "socket = l:TCP_NODELAY=1","socket = r:TCP_NODELAY=1"]
  for kind,ports,bp in (("d",c["ports"],c["bd"]),("t",c["tports"],c["bt"])):
    for p in ports:
      L+=["","[tls-%s-%d]"%(kind,p),"accept = 0.0.0.0:%d"%p]+["connect = 127.0.0.1:%d"%(bp+i) for i in range(TLS_BACKENDS)]+["failover = rr","TIMEOUTbusy = 30","cert = "+CERT,"key = "+CKEY]
  t=STUN_CONF+".t"
  with open(t,"w") as f: f.write("\n".join(L)+"\n")
  os.chmod(t,0o600); os.replace(t,STUN_CONF)

def tls_backends(c):
  # first ports of the two blocks of local Dropbear back ends: keep the current ones unless something else listens there
  lis=listen_ports(); res=tls_reserved(c)-tls_back_ports(c)
  def block_free(b,avoid): return all(p not in res and p not in avoid and (p not in lis or lis[p]<={"dropbear"}) for p in range(b,b+TLS_BACKENDS))
  bd=c["bd"]
  if not block_free(bd,set()): bd=next((b for b in range(40100,40900,TLS_BACKENDS+2) if block_free(b,set())),bd)
  own=set(range(bd,bd+TLS_BACKENDS)); bt=c["bt"]
  if not block_free(bt,own): bt=next((b for b in range(bd+TLS_BACKENDS+2,40990,TLS_BACKENDS+2) if block_free(b,own)),bt)
  return bd,bt

def tls_reload():
  c=tls_cfg()
  if not c["on"] or not os.path.exists(STUN_CONF): return
  stunnel_write(c)
  if cmd(["systemctl","reload","sshplus-stunnel"])[0]!=0: cmd(["systemctl","restart","sshplus-stunnel"])

def tls_apply(d):
  with TAL: return _tls_apply(d)

def _tls_apply(d):
  c=tls_cfg(); on=bool(d["on"]) if "on" in d else c["on"]; d0=rjson(TLSC,{}); dropped=[]
  front=("ports" in d or "tports" in d or on!=c["on"])                     # does the TLS front itself change? (a limit / staging change must not drop sessions)
  if "domain" in d:
    dom=str(d.get("domain","")).strip().lower()
    if dom and not DOM_RE.match(dom): return 400,{"ok":0,"msg":"Invalid domain name"}
    d0["domain"]=dom; d0["mode"]="own" if dom and not cert_meta().get("self",True) else "self"   # "own" only once a real certificate is installed
  if "perip" in d:
    try: pi=int(str(d["perip"]).strip() or 0)
    except Exception: return 400,{"ok":0,"msg":"Invalid per-IP limit (a number, 0 = no limit)"}
    if not 0<=pi<=10000: return 400,{"ok":0,"msg":"Invalid per-IP limit (0..10000, 0 = no limit)"}
    d0["perip"]=pi
  if "staging" in d: d0["staging"]=bool(d["staging"])
  if "ports" in d or "tports" in d:
    res=tls_reserved(c); foreign={p for p,n in listen_ports().items() if not n<={"dropbear","sshd","stunnel"}}; new={}; used=set()
    for key in ("ports","tports"):
      out=[]
      for x in (d[key] if key in d else c[key]):
        if str(x).strip()=="": continue
        v=to_port(x)
        if v and v not in res and v not in foreign and v not in used and v not in out: out.append(v); used.add(v)
        else: dropped.append(str(x))
      new[key]=out[:3]
    if not new["ports"]: return 400,{"ok":0,"msg":"At least one valid TLS port for normal accounts is required (443 is the usual choice)"}
    if not new["tports"]: return 400,{"ok":0,"msg":"At least one valid TLS port for tunnel accounts is required"}
    c.update(new)
  if on:
    if not have("stunnel"):
      _run(["apt-get","install","-y","stunnel4"],env=dict(ENV,DEBIAN_FRONTEND="noninteractive"),t=240)
      cmd(["systemctl","disable","--now","stunnel4"],30)                       # the package's own generic service is not used
      if not have("stunnel"): return 500,{"ok":0,"msg":"stunnel4 could not be installed (apt-get install stunnel4)"}
    if not ensure_cert(): return 500,{"ok":0,"msg":"No certificate available (openssl missing?)"}
    c["bd"],c["bt"]=tls_backends(c)
  d0.update({"on":on,"ports":c["ports"],"tports":c["tports"],"bd":c["bd"],"bt":c["bt"]}); wjson(TLSC,d0)
  if on:
    tls_shell_files(); stunnel_write(c); ufw_open(set(c["ports"])|set(c["tports"]))
    if os.path.exists(TLSFW): cmd([TLSFW,"apply"])                      # per-IP connection limit (also applied again by the stunnel unit)
    if front or not all(cmd(["systemctl","is-active",x])[0]==0 for x in TLS_SVC):
      for s in TLS_SVC[:2]: cmd(["systemctl","enable",s]); cmd(["systemctl","restart",s],20)
      cmd(["systemctl","enable",TLS_SVC[2]]); cmd(["systemctl","restart",TLS_SVC[2]],20)
      end=time.time()+12; want=set(c["ports"])|set(c["tports"])|tls_back_ports(c)       # the public ports AND every Dropbear back end
      while time.time()<end and not want<=set(listen_ports()): time.sleep(0.5)
      miss=sorted(want-set(listen_ports()))
      if miss:
        _,j,_=cmd(["journalctl","-u","sshplus-stunnel","-n","4","--no-pager","-o","cat"],10)
        return 500,{"ok":0,"msg":"TLS front did not start on port(s) %s: %s"%(",".join(map(str,miss)),(j or "see: journalctl -u sshplus-stunnel")[-160:])}
  else:
    for s in reversed(TLS_SVC): cmd(["systemctl","stop",s],20); cmd(["systemctl","disable",s],20)
  if tconf().get("TUN_HOST"): threading.Thread(target=ports_sync,daemon=True).start()     # publish / withdraw the TLS ports on the exit server
  return 200,{"ok":1,"dropped":dropped,"on":on}

def tls_selfsign():
  # back to a self-signed certificate (no domain)
  for f in (CERT,CKEY):
    try: os.remove(f)
    except OSError: pass
  if not ensure_cert(): return 500,{"ok":0,"msg":"openssl failed"}
  if SRV[0] is not None:
    try: SRV[0].ctx=tls_ctx()
    except Exception: pass
  d0=rjson(TLSC,{}); d0.update({"mode":"self","domain":"","lineage":""}); wjson(TLSC,d0); tls_reload()
  return 200,{"ok":1}

# ---- free domain + Let's Encrypt certificate in one click
def pub_ip():
  urls=[os.environ["SSHPLUS_IPCHECK_URL"]] if os.environ.get("SSHPLUS_IPCHECK_URL") else ["https://api.ipify.org","https://ipv4.icanhazip.com"]
  for u in urls:
    rc,o,_=cmd(["curl","-4","-sfL","--max-time","6",u],10)
    if rc==0 and re.match(r"^\d{1,3}(\.\d{1,3}){3}$",o.strip()): return o.strip(),True
  rc,o,_=cmd(["ip","-4","route","get","1.1.1.1"]); m=re.search(r"src (\d+\.\d+\.\d+\.\d+)",o)
  if m:
    import ipaddress
    return m.group(1),not ipaddress.ip_address(m.group(1)).is_private
  return "",False

def dns_ips(host):
  try: return sorted({r[4][0] for r in socket.getaddrinfo(host,None,socket.AF_INET)})
  except Exception: return []

def dns_ips6(host):
  try: return sorted({r[4][0].lower() for r in socket.getaddrinfo(host,None,socket.AF_INET6)})
  except Exception: return []

def local_ips6():
  rc,o,_=cmd(["ip","-6","-o","addr","show","scope","global"])
  return {m.lower() for m in re.findall(r"inet6 ([0-9a-fA-F:]+)/",o)} if rc==0 else set()

def aaaa_mismatch(v6,local):
  # Let's Encrypt prefers IPv6: an AAAA record that is not this server makes the HTTP challenge fail
  return bool(v6) and not (set(v6)&set(local))

def wait_dns(host,ip,secs):
  end=time.time()+secs
  while True:
    got=dns_ips(host)
    if ip in got or time.time()>=end: return got
    time.sleep(3)

def duck_update(name,token,ip):
  rc,o,er=_run(["curl","-sS","--max-time","20","-K","-"],inp='url = "%s?domains=%s&token=%s&ip=%s"\n'%(DUCK_URL,name,token,ip),t=30)
  return (rc==0 and o.strip().startswith("OK")),(o or er)[:80]

def free_name(prov,ip,p):
  # the domain a free provider gives for this server
  if prov in WILD: return ip.replace(".","-")+"."+WILD[prov]
  if prov=="custom": return ip.replace(".","-")+"."+p["suffix"]
  if prov=="duckdns": return p["duckname"]+".duckdns.org"
  return ""

def le_dir(): return os.environ.get("SSHPLUS_LE_DIR","/etc/letsencrypt")

def write_hook():
  os.makedirs(os.path.dirname(HOOK_PATH),exist_ok=True)
  with open(HOOK_PATH,"w") as f: f.write('#!/bin/sh\n# CK.VPN: after a renewal copy the new certificate to the panel + the TLS front\nexec /usr/bin/python3 /opt/sshplus-panel/app.py --cert-renewed "${RENEWED_LINEAGE:-}"\n')
  os.chmod(HOOK_PATH,0o755)  # nosec B103 - root-owned hook that certbot has to execute

def tls_issue_start(d):
  mode=str(d.get("mode",""))
  if mode not in ("own","free"): return 400,{"ok":0,"msg":"Choose own domain or free domain"}
  email=str(d.get("email","")).strip()
  if email and not MAIL_RE.match(email): return 400,{"ok":0,"msg":"Invalid e-mail address"}
  p={"mode":mode,"email":email,"domain":"","prov":"","suffix":"","duckname":"","duck":""}
  if mode=="own":
    p["domain"]=str(d.get("domain","")).strip().lower()
    if not DOM_RE.match(p["domain"]): return 400,{"ok":0,"msg":"Invalid domain name"}
  else:
    p["prov"]=str(d.get("prov","")); old=rjson(TLSC,{})
    if p["prov"] not in ("sslip","nip","duckdns","custom"): return 400,{"ok":0,"msg":"Unknown free-domain provider"}
    if p["prov"]=="custom":
      p["suffix"]=str(d.get("suffix","")).strip().lower().strip(".")
      if not DOM_RE.match("x."+p["suffix"]): return 400,{"ok":0,"msg":"Invalid wildcard-DNS suffix (e.g. sslip.io)"}
    if p["prov"]=="duckdns":
      p["duckname"]=str(d.get("duckname","")).strip().lower().replace(".duckdns.org","")
      tk=str(d.get("duck","")).strip() or (dec(old.get("duck","")) if old.get("duck") else "")
      if not DUCK_RE.match(p["duckname"]): return 400,{"ok":0,"msg":"Invalid DuckDNS sub-domain (letters, digits, dashes)"}
      if not DUCKTOK_RE.match(tk): return 400,{"ok":0,"msg":"DuckDNS token is required (copy it from your duckdns.org account page)"}
      p["duck"]=tk
  with TJL:
    if TJ["run"]: return 409,{"ok":0,"msg":"A certificate request is already running"}
    TJ["run"]=True; TJ["steps"]=[]; TJ["ok"]=None; TJ["domain"]=""
  threading.Thread(target=tls_issue_run,args=(p,),daemon=True).start()
  return 200,{"ok":1}

def tls_issue_run(p):
  ok=False
  try: ok=_tls_issue(p)
  except Exception as e:
    tj_begin("Internal error"); tj_end(False,str(e)[:200])
  with TJL: TJ["ok"]=bool(ok); TJ["run"]=False

def _tls_issue(p):
  tj_begin("Detecting the public IP of this server"); ip,pub=pub_ip()
  if not ip: tj_end(False,"Could not detect the IP (no internet?)"); return False
  if not pub and p["mode"]=="free": tj_end(False,ip+": a free domain needs a public IP address (the server seems to be behind NAT)"); return False
  tj_end(True if pub else "warn",ip+("" if pub else "  (private address: the server seems to be behind NAT)"))
  if p["mode"]=="own": dom=p["domain"]
  else:
    if p["prov"]=="duckdns":
      tj_begin("Pointing %s.duckdns.org to %s (DuckDNS)"%(p["duckname"],ip)); ok,msg=duck_update(p["duckname"],p["duck"],ip)
      if not ok: tj_end(False,"DuckDNS refused the update (%s). Check the token and that the sub-domain exists in your DuckDNS account."%(msg or "no answer")); return False
      tj_end(True)
    dom=free_name(p["prov"],ip,p)
  with TJL: TJ["domain"]=dom
  tj_begin("Checking that %s points to this server"%dom); got=wait_dns(dom,ip,45 if p["mode"]=="free" else 10)
  if pub and ip not in got:
    res=", ".join(got) or "nothing"
    if p["mode"]=="free": tj_end(False,"%s resolves to %s, not to %s yet. The provider's DNS may be slow or down: try again in a minute, or choose another provider."%(dom,res,ip))
    else: tj_end(False,"%s resolves to %s but this server is %s. Add an A record pointing to %s (if you use Cloudflare, set it to \"DNS only\") and try again."%(dom,res,ip,ip))
    return False
  tj_end(True if pub else "warn",", ".join(got) or "not checked")
  v6=dns_ips6(dom)
  if v6:
    tj_begin("Checking the IPv6 (AAAA) record of %s"%dom)
    if aaaa_mismatch(v6,local_ips6()):
      tj_end(False,"%s has an AAAA (IPv6) record %s that does not belong to this server. Let's Encrypt tries IPv6 first and would fail: remove the AAAA record (or point it to this server) and try again."%(dom,", ".join(v6))); return False
    tj_end(True,", ".join(v6))
  if not have("certbot"):
    tj_begin("Installing certbot (apt)")
    env=dict(ENV,DEBIAN_FRONTEND="noninteractive")
    rc,_,er=_run(["apt-get","install","-y","certbot"],env=env,t=300)
    if rc!=0 or not have("certbot"):
      _run(["apt-get","update","-y"],env=env,t=180); rc,_,er=_run(["apt-get","install","-y","certbot"],env=env,t=300)
    if not have("certbot"): tj_end(False,"certbot could not be installed: "+er[-200:]); return False
    tj_end(True)
  tj_begin("Preparing port 80 (Let's Encrypt validates over HTTP)"); busy=listen_ports().get(80)
  if busy: tj_end(False,"Port 80 is used by %s. Stop it temporarily, or upload a certificate manually."%", ".join(sorted(busy))); return False
  ufw_open({80}); tj_end(True)
  stg=bool(rjson(TLSC,{}).get("staging")); lin=dom+("-staging" if stg else "")           # staging = Let's Encrypt test CA: for trying the flow, the certificate is NOT trusted
  tj_begin("Checking that this server can reach Let's Encrypt"); okr,er0=acme_reach(stg)
  if not okr: tj_end(False,"This server cannot open the Let's Encrypt API (%s). A firewall or the hosting provider blocks outgoing HTTPS to it, or DNS on the server is broken: fix that, or upload a certificate manually."%er0); return False
  tj_end(True)
  tj_begin("Requesting the certificate from Let's Encrypt%s (up to 2 minutes)"%(" STAGING" if stg else "")); write_hook()
  args=["certbot","certonly","--standalone","--non-interactive","--agree-tos","--preferred-challenges","http","--keep-until-expiring",
        "--cert-name",lin,"-d",dom,"--deploy-hook",HOOK_PATH]+(["--test-cert"] if stg else [])+(["--email",p["email"]] if p["email"] else ["--register-unsafely-without-email"])
  rc,out,to=run_live(args,t=120)
  if rc!=0:
    if to: tj_end(False,"Timed out after 2 minutes. Most often Let's Encrypt cannot reach TCP port 80 of this server from outside (provider/cloud firewall, or the Cloudflare proxy is on: set the record to \"DNS only\"). Check: from another network open http://%s/ - it must answer (any page or an error), not hang. Details: /var/log/letsencrypt/letsencrypt.log"%dom); return False
    hint=" Let's Encrypt is limiting this domain (shared free domains such as sslip.io / nip.io are used by many people): try another provider or your own domain." if re.search(r"rateLimited|too many certificates|rate limit",out,re.I) else ""
    tj_end(False,"certbot failed:"+hint+" "+out[-300:]); return False
  tj_end(True)
  tj_begin("Installing the certificate (panel HTTPS + SSH-TLS)")
  try:
    live=os.path.join(le_dir(),"live",lin); c1=open(os.path.join(live,"fullchain.pem")).read(); k1=open(os.path.join(live,"privkey.pem")).read()
  except Exception as e: tj_end(False,"certificate files not found: "+str(e)[:120]); return False
  code,r=cert_save({"cert":c1,"key":k1})
  if code!=200: tj_end(False,r.get("msg","rejected")); return False
  d0=rjson(TLSC,{}); d0.update({"mode":p["mode"],"domain":dom,"lineage":lin,"prov":p["prov"],"suffix":p["suffix"],"duckname":p["duckname"],"email":p["email"]})
  if p["duck"]: d0["duck"]=enc(p["duck"])
  wjson(TLSC,d0); tj_end(True,dom+" - the certificate renews automatically (certbot timer)")
  return True

def tls_renew_start():
  c=tls_cfg(); dom=c["domain"]
  lin=tls_lineage(c)
  if c["mode"] not in ("own","free") or not dom or not os.path.isdir(os.path.join(le_dir(),"live",lin)):
    return 400,{"ok":0,"msg":"There is no Let's Encrypt certificate from this panel to renew: use \"Get domain and certificate\" first"}
  with TJL:
    if TJ["run"]: return 409,{"ok":0,"msg":"A certificate request is already running"}
    TJ["run"]=True; TJ["steps"]=[]; TJ["ok"]=None; TJ["domain"]=dom
  threading.Thread(target=tls_renew_run,args=(lin,),daemon=True).start()
  return 200,{"ok":1}

def tls_renew_run(dom):
  ok=False
  try: ok=_tls_renew(dom)
  except Exception as e:
    tj_begin("Internal error"); tj_end(False,str(e)[:200])
  with TJL: TJ["ok"]=bool(ok); TJ["run"]=False

def _tls_renew(dom):
  tj_begin("Preparing port 80 (Let's Encrypt validates over HTTP)"); busy=listen_ports().get(80)
  if busy: tj_end(False,"Port 80 is used by %s. Stop it temporarily and try again."%", ".join(sorted(busy))); return False
  ufw_open({80}); tj_end(True)
  tj_begin("Renewing the certificate with Let's Encrypt (about 30 seconds)"); write_hook()
  rc,out,to=run_live(["certbot","renew","--cert-name",dom,"--force-renewal","--non-interactive","--deploy-hook",HOOK_PATH],t=120)
  if rc!=0:
    if to: tj_end(False,"Timed out after 2 minutes: Let's Encrypt cannot reach TCP port 80 of this server (provider firewall / Cloudflare proxy), or the server cannot reach Let's Encrypt. Details: /var/log/letsencrypt/letsencrypt.log"); return False
    hint=" Let's Encrypt is limiting this domain: try again later." if re.search(r"rateLimited|too many certificates|rate limit",out,re.I) else ""
    tj_end(False,"certbot failed:"+hint+" "+out[-300:]); return False
  tj_end(True)
  tj_begin("Installing the renewed certificate (panel HTTPS + SSH-TLS)")
  try:
    live=os.path.join(le_dir(),"live",dom); c1=open(os.path.join(live,"fullchain.pem")).read(); k1=open(os.path.join(live,"privkey.pem")).read()
  except Exception as e: tj_end(False,"certificate files not found: "+str(e)[:120]); return False
  code,r=cert_save({"cert":c1,"key":k1})
  if code!=200: tj_end(False,r.get("msg","rejected")); return False
  m=cert_meta(); tj_end(True,"%s - valid until %s"%(dom,m.get("end","?"))); return True

def cli_cert_renewed(lineage):
  # called by the certbot deploy hook after a renewal
  c=tls_cfg(); lineage=str(lineage).rstrip("/")
  if not c["domain"] or os.path.basename(lineage)!=tls_lineage(c): return 0           # only the lineage that is installed: a leftover staging (or old) lineage must not replace the real certificate
  try: c1=open(lineage+"/fullchain.pem").read(); k1=open(lineage+"/privkey.pem").read()
  except Exception as e: print(e); return 1
  code,r=cert_save({"cert":c1,"key":k1})
  if code!=200: print(r.get("msg","")); return 1
  try: open(CERT_RELOAD,"w").close()                                          # the running panel reloads the certificate itself: no restart (it would end a running job and sign everybody out)
  except OSError: pass
  return 0

CERT_RELOAD="/etc/SSHPlus/cert.reload"
def cert_reload_check():
  if not os.path.exists(CERT_RELOAD): return
  try: os.remove(CERT_RELOAD)
  except OSError: pass
  if SRV[0] is not None:
    try: SRV[0].ctx=tls_ctx()
    except Exception: pass

# ---- 2) encrypted backup / restore
BK_MAGIC=b"CKBK1"
BK_FILES=[CFG,PORTS,BV,META,TCONF,TKEY,TKEY+".pub",TKH,SECRETK,DB,TGC,TPL,HIST,CERT,CKEY,TLSC,WGPRIV,WGPUB,SNELLF,AWGF,WGUF,HYF,HY_CRT,HY_KEY,RLF]

def bk_key(pw,salt): return base64.urlsafe_b64encode(hashlib.pbkdf2_hmac("sha256",pw.encode(),salt,200000,32))

def make_backup(pw):
  if not HAVE_FERNET: raise Exception("python3-cryptography is not installed")
  files={}
  for f in BK_FILES:
    try: files[f]=base64.b64encode(open(f,"rb").read()).decode()
    except Exception: pass
  sh=shadow_map(); users=[]
  for u,(uid,shl) in passwd_map().items():
    h,ex=sh.get(u,("",""))
    users.append({"u":u,"sh":shl,"h":h,"ex":ex})
  raw=json.dumps({"ver":VERSION,"ts":int(time.time()),"files":files,"users":users}).encode()
  salt=os.urandom(16)
  return BK_MAGIC+salt+Fernet(bk_key(pw,salt)).encrypt(raw)

def restore_backup(raw,pw):
  if not HAVE_FERNET: return 500,{"ok":0,"msg":"python3-cryptography is not installed"}
  if not raw.startswith(BK_MAGIC) or len(raw)<40: return 400,{"ok":0,"msg":"Not a CK.VPN backup file"}
  try: d=json.loads(Fernet(bk_key(pw,raw[5:21])).decrypt(raw[21:]))
  except InvalidToken: return 400,{"ok":0,"msg":"Wrong passphrase or damaged file"}
  except Exception: return 400,{"ok":0,"msg":"Backup could not be read"}
  allowed=set(BK_FILES)
  for path,b in d.get("files",{}).items():
    if path==DB_OLD: path=DB                               # backups made before v2.0 name the old place
    if path not in allowed: continue
    t=path+".r"; fd=os.open(t,os.O_WRONLY|os.O_CREAT|os.O_TRUNC,0o600); os.write(fd,base64.b64decode(b)); os.close(fd); os.replace(t,path)
  _FER[0]=None
  n=0
  for x in d.get("users",[]):
    u=str(x.get("u","")); shl=x.get("sh") if x.get("sh") in SHELL_OF else SHELL
    if not NAME_RE.match(u) or u in ("root","admin","ubuntu","nobody"): continue
    if cmd(["id","-u",u])[0]!=0:
      ea=[]
      if str(x.get("ex","")).isdigit(): ea=["-e",(datetime(1970,1,1)+timedelta(days=int(x["ex"]))).strftime("%Y-%m-%d")]
      if cmd(["useradd","-M","-s",shl]+ea+[u])[0]!=0: continue
    else: cmd(["usermod","-s",shl,u])
    if x.get("h"): cmd(["usermod","-p",str(x["h"]),u])
    n+=1
  if os.path.exists(TNET): cmd([TNET,"sync"])
  sshd_deny_sync()
  for sv in ("sshplus-dropbear","sshplus-dropbear-t","badvpn","badvpn-t"): cmd(["systemctl","restart",sv])
  if tls_cfg()["on"]: threading.Thread(target=tls_apply,args=({"on":True},),daemon=True).start()
  if tconf().get("TUN_HOST"):
    cmd(["systemctl","restart","sshplus-tunnel"],30); threading.Thread(target=ports_sync,daemon=True).start()
  threading.Timer(3,lambda: cmd(["systemctl","--no-block","restart","sshplus-panel"])).start()      # reload settings / password / certificate
  return 200,{"ok":1,"users":n}

# ---- 4) Telegram: alerts, daily backup, small bot. Goes direct first, then through the tunnel (Telegram is often blocked)
def tg_cfg():
  c=rjson(TGC,{}); c["token"]=dec(c.get("token","")); c["bpass"]=dec(c.get("bpass","")); return c

def tg_base(): return os.environ.get("SSHPLUS_TG_BASE","https://api.telegram.org")

def tg_call(method,params,file=None,timeout=20):
  c=tg_cfg()
  if not c.get("token"): return None
  q=lambda v: str(v).replace("\\","\\\\").replace('"','\\"').replace("\n","\\n").replace("\r","")
  base=['url = "%s/bot%s/%s"'%(tg_base(),c["token"],method),"silent","show-error","connect-timeout = 6","max-time = %d"%timeout]
  for k,v in params.items(): base.append('form-string = "%s=%s"'%(k,q(v)))
  if file: base.append('form = "document=@%s"'%file)
  tries=[("direct",[])]
  if tconf().get("TUN_HOST") and cmd(["ip","link","show",TUN_DEV])[0]==0: tries.append(("tun",['interface = "%s"'%TUN_LOCAL]))
  if TG["via"]=="tun": tries.reverse()
  for name,extra in tries:
    try:
      r=subprocess.run(["curl","-K","-"],input="\n".join(base+extra)+"\n",capture_output=True,text=True,timeout=timeout+8,env=ENV)
      if r.returncode==0 and r.stdout.strip():
        j=json.loads(r.stdout)
        TG["via"]=name; return j
    except Exception: pass
  return None

def tg_send(text):
  c=tg_cfg()
  if not (c.get("token") and c.get("chat")): return False
  r=tg_call("sendMessage",{"chat_id":c["chat"],"text":str(text)[:3900]})
  return bool(r and r.get("ok"))

def tg_send_backup(tag="backup"):
  c=tg_cfg()
  if not (c.get("token") and c.get("chat") and c.get("bpass")): return False,"backup passphrase is not set"
  try: raw=make_backup(c["bpass"])
  except Exception as e: return False,str(e)
  import tempfile
  td=tempfile.mkdtemp(prefix="ckvpn-")                          # private (0700) directory: no predictable /tmp name for a local user to pre-create or symlink
  fn=os.path.join(td,"ckvpn-%s-%s.ckbk"%(tag,datetime.now().strftime("%Y%m%d-%H%M")))
  fd=os.open(fn,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600); os.write(fd,raw); os.close(fd)
  try: r=tg_call("sendDocument",{"chat_id":c["chat"],"caption":"CK.VPN backup (encrypted) v"+VERSION},file=fn,timeout=60)
  finally: shutil.rmtree(td,ignore_errors=True)
  return bool(r and r.get("ok")),("" if (r and r.get("ok")) else "Telegram unreachable")

def tg_save(d):
  c=rjson(TGC,{})
  if str(d.get("token","")).strip(): c["token"]=enc(str(d["token"]).strip())
  if str(d.get("bpass","")).strip(): c["bpass"]=enc(str(d["bpass"]).strip())
  if "chat" in d: c["chat"]=str(d.get("chat","")).strip()[:40]
  a=d.get("alerts") or {}
  c["alerts"]={k:bool(a.get(k)) for k in ("tunnel","quota","expiry","res","daily")}
  try: c["hour"]=min(23,max(0,int(d.get("hour",3))))
  except Exception: c["hour"]=3
  wjson(TGC,c); return 200,{"ok":1}

def tg_state():
  c=rjson(TGC,{}); return {"set":bool(c.get("token")),"chat":c.get("chat",""),"bpass":bool(c.get("bpass")),
    "alerts":c.get("alerts",{"tunnel":True,"quota":True,"expiry":True,"res":True,"daily":False}),"hour":c.get("hour",3)}

def tg_detect():
  r=tg_call("getUpdates",{"timeout":0},timeout=20)
  if not r: return 200,{"ok":0,"msg":"Telegram unreachable (direct and through the tunnel)"}
  seen={}
  for u in r.get("result",[]):
    m=u.get("message") or {}; ch=m.get("chat") or {}
    if ch.get("id") is not None: seen[str(ch["id"])]=ch.get("title") or ch.get("username") or ch.get("first_name") or ""
  return 200,{"ok":1,"chats":[{"id":k,"name":v} for k,v in seen.items()]}

def fmt_bytes(n):
  n=float(n)
  for u in ("B","KB","MB","GB","TB"):
    if n<1024 or u=="TB": return ("%.0f %s"%(n,u)) if u=="B" else ("%.1f %s"%(n,u))
    n/=1024

def status_text():
  st=stats(); t=tunnel_status(False); users=get_users(st["om"])
  l=["CK.VPN v%s"%VERSION,"CPU %s%% | RAM %s%%"%(st["cpu"],st["mem"]),
     "Online: %d / %d users"%(st["on_tot"],len(users)),
     "Dropbear: %s | tunnel Dropbear: %s | UDPGW: %s/%s"%("OK" if st["db"] else "DOWN","OK" if st["dbt"] else "DOWN","OK" if st["bv"] else "DOWN","OK" if st["bvt"] else "DOWN")]
  l.append("Tunnel: "+(("UP (exit %s)"%(t["exit"] or t["host"])) if t["up"] else "DOWN") if t["conf"] else "Tunnel: not set up")
  return "\n".join(l)

def users_text(limit=40):
  us=sorted(get_users({}),key=lambda x:-x["q"] if x["q"]>0 else 0)
  out=[]
  for x in us[:limit]:
    out.append("%s  %s%s  %s  %s"%(x["u"],x["ugb"],("/%gGB"%x["q"]) if x["q"]>0 else "","exp "+x["exp"],"EXPIRED" if x["expd"] else ("FULL" if x["qfull"] else "")))
  return "\n".join(out) or "no users"

def tg_cmd(t):
  w=(t.split() or [""])[0].split("@")[0].lower()
  if w in ("/start","/help"): tg_send("CK.VPN bot\n/status  status\n/users  users and usage\n/online  who is online\n/backup  encrypted backup file")
  elif w=="/status": tg_send(status_text())
  elif w=="/users": tg_send(users_text())
  elif w=="/online":
    om=stats()["om"]; tg_send("\n".join("%s: %d"%(k,v) for k,v in sorted(om.items())) or "nobody online")
  elif w=="/backup":
    ok,er=tg_send_backup("manual")
    if not ok: tg_send("backup failed: "+er)

def tg_poll():
  off=0
  while True:
    try:
      c=tg_cfg()
      if not (c.get("token") and c.get("chat")): time.sleep(10); continue
      r=tg_call("getUpdates",{"offset":off,"timeout":10},timeout=25)
      if not r or not r.get("ok"): time.sleep(20); continue
      for u in r.get("result",[]):
        off=u["update_id"]+1
        m=u.get("message") or {}
        if str((m.get("chat") or {}).get("id"))==str(c["chat"]): tg_cmd((m.get("text") or "").strip())
      time.sleep(3)
    except Exception: time.sleep(15)

def tg_once(key,text):
  s=rjson(TGS,{})
  if s.get(key): return
  if tg_send(text): s[key]=int(time.time()); wjson(TGS,s)

def tg_clear(prefix):
  s=rjson(TGS,{}); k=[x for x in s if x.startswith(prefix)]
  for x in k: s.pop(x)
  if k: wjson(TGS,s)

def alerts_tick(res):
  c=tg_cfg()
  if not (c.get("token") and c.get("chat")): return
  a=c.get("alerts",{"tunnel":True,"quota":True,"expiry":True,"res":True,"daily":False})
  if a.get("tunnel") and res["up"]>=0:
    if res["up"]==0:
      TG["tdown"]+=1
      if TG["tdown"]==2 and TG["tun"]!=0: TG["tun"]=0; tg_send("🔴 Tunnel is DOWN (tunnel accounts have no internet until it is back)")
    else:
      TG["tdown"]=0
      if TG["tun"]==0: tg_send("🟢 Tunnel is UP again")
      TG["tun"]=1
  if a.get("res"):
    hi=res["cpu"]>=90 or res["mem"]>=90
    TG["cpu"]=TG["cpu"]+1 if hi else 0
    if TG["cpu"]==3: tg_send("⚠️ High load for 3 minutes: CPU %s%% RAM %s%%"%(res["cpu"],res["mem"]))
  if a.get("quota") or a.get("expiry"):
    meta=rjson(META,{}); today=int(time.time()//86400); sh=shadow_map()
    for u in user_uid_map():
      m=meta.get(u,{}); q=float(m.get("q",0)); used=int(m.get("u",0))
      if a.get("quota") and q>0:
        pct=used/(q*1073741824.0)
        if pct>=1: tg_once("q100:"+u,"⛔ %s: quota is FULL (%s of %g GB)"%(u,fmt_bytes(used),q))
        elif pct>=0.9: tg_once("q90:"+u,"⚠️ %s: 90%% of the quota is used (%s of %g GB)"%(u,fmt_bytes(used),q))
        else: tg_clear("q100:"+u); tg_clear("q90:"+u)
      ex=sh.get(u,("",""))[1]
      if a.get("expiry") and ex.isdigit():
        dl=int(ex)-today
        if dl<=0: tg_once("e0:"+u+":"+ex,"⛔ %s: account EXPIRED"%u)
        elif dl<=3: tg_once("e3:"+u+":"+ex,"⏳ %s: %d day(s) left"%(u,dl))
  if a.get("daily") and datetime.now().hour==int(c.get("hour",3)):
    s=rjson(TGS,{}); day=datetime.now().strftime("%Y-%m-%d")
    if s.get("backup_day")!=day:
      s["backup_day"]=day; wjson(TGS,s); threading.Thread(target=tg_send_backup,args=("daily",),daemon=True).start()

# ---- 5) templates and bulk creation
def tpl_list(): return rjson(TPL,[])

def tpl_save(d):
  name=str(d.get("name","")).strip()[:40]
  if not name: return 400,{"ok":0,"msg":"Template name required"}
  t={"name":name,"d":max(1,int(float(d.get("d") or 30))),"q":max(0.0,float(d.get("q") or 0)),"l":max(1,int(float(d.get("l") or 1))),
     "en":"B" if d.get("en")=="B" else "A","tm":"tunnel" if d.get("tm")=="tunnel" else "direct","cx":d.get("cx") if d.get("cx") in ("normal","tls","game","all") else "both"}
  ls=[x for x in tpl_list() if x.get("name")!=name]+[t]; wjson(TPL,ls[:60]); return 200,{"ok":1}

def tpl_del(d):
  wjson(TPL,[x for x in tpl_list() if x.get("name")!=str(d.get("name",""))]); return 200,{"ok":1}

def rand_pw(n=8): return "".join(secrets.choice(PWCH) for _ in range(n))

def user_bulk(d):
  prefix=str(d.get("prefix","")).strip()
  try: count=int(d.get("count",0)); start=int(d.get("start",1) or 1)
  except Exception: return 400,{"ok":0,"msg":"Invalid count"}
  if not re.match(r"^[A-Za-z_][A-Za-z0-9_-]{0,20}\Z",prefix): return 400,{"ok":0,"msg":"Invalid prefix (letters/digits, max 21 chars)"}
  if not 1<=count<=200: return 400,{"ok":0,"msg":"Count must be 1..200"}
  same=str(d.get("pw","")).strip(); width=len(str(start+count-1)); made=[]; errs=[]
  for i in range(count):
    name="%s%0*d"%(prefix,width,start+i); pw=same or rand_pw(8)
    c,r=user_save({"u":name,"pw":pw,"d":d.get("d",30),"q":d.get("q",0),"l":d.get("l",1),"pt":"All","tm":d.get("tm","direct"),"cx":d.get("cx","both"),"en":d.get("en","A")})
    if c==200: made.append({"u":name,"pw":pw})
    else: errs.append({"u":name,"msg":r.get("msg","")})
  return 200,{"ok":1,"created":made,"errors":errs}

# ---------- CK Client bundle link: one subscription URL that adds the chosen SSH / Reality / Snell accounts to CK Client
BUNDLES_F="/etc/SSHPlus/bundles.json"; BUNDLE_LOCK=threading.Lock()
BUNDLE_KINDS=("ssh","rl","snell","hy2","awg","wgu")      # awg: only alone (CK Client takes an AmneziaWG .conf as one profile, never mixed with other lines)
def bundle_load(): return rjson(BUNDLES_F,{})
def bundle_find(tok):
  if not re.match(r"^[0-9a-f]{24}\Z",str(tok)): return None
  return bundle_load().get(tok)

def bundle_save(d):
  name=re.sub(r"[^\w .-]","",str(d.get("name","")).strip())[:40] or "CK"
  items=[]
  for it in d.get("items") or []:
    if isinstance(it,dict) and it.get("t") in BUNDLE_KINDS and isinstance(it.get("u"),str) and it["u"]:
      n={"t":it["t"],"u":it["u"]}
      if it["t"]=="ssh":                                                  # SSH: the ports the admin ticked go into the link (none = the first port, as before)
        pl=sorted({q for q in (to_port(v) for v in (it.get("ports") or [])[:20]) if q})
        if pl: n["ports"]=pl
      if n not in items: items.append(n)
  if not items: return 400,{"ok":0,"msg":"Pick at least one account"}
  if any(i["t"] in ("awg","wgu") for i in items) and len(items)!=1: return 400,{"ok":0,"msg":"An AmneziaWG / WireGuard link holds one account only"}
  if len(items)>200: return 400,{"ok":0,"msg":"At most 200 accounts per link"}
  with BUNDLE_LOCK:
    b=bundle_load()
    if items[0]["t"] in ("awg","wgu"):                                    # one stable link per AmneziaWG / WireGuard account
      old=next((t for t,v in b.items() if v.get("items")==items),None)
      if old: return 200,{"ok":1,"tok":old}
    tok=secrets.token_hex(12)
    b[tok]={"name":name,"items":items,"ts":int(time.time())}; wjson(BUNDLES_F,b)
  return 200,{"ok":1,"tok":tok}

def bundle_del(tok):
  with BUNDLE_LOCK:
    b=bundle_load()
    if tok not in b: return 404,{"ok":0,"msg":"Not found"}
    b.pop(tok); wjson(BUNDLES_F,b)
  return 200,{"ok":1}

def bundle_body(bd,hosthdr):
  # plain text CK Client reads: ssh:// and vless:// links and Surge-style Snell lines, one per line (AmneziaWG and MTProto cannot be part of it)
  host=re.sub(r":\d+$","",hosthdr or ""); out=[]
  if len(bd["items"])==1 and bd["items"][0]["t"] in ("awg","wgu"):       # the whole body is the .conf: CK Client then imports it as one AmneziaWG / WireGuard profile
    r=(awg_peer_file if bd["items"][0]["t"]=="awg" else wgu_peer_file)(bd["items"][0]["u"],"conf",host)
    return r[0] if r else "\n"
  for it in bd["items"]:
    try:
      if it["t"]=="ssh":
        x=sub_data(it["u"],hosthdr)
        if x: out.extend(ssh_uris(x,only=set(it["ports"])) if it.get("ports") else [ssh_uri(x)])
      elif it["t"]=="rl":
        r=rl_peer_file(it["u"],"link",host)
        if r: out.append(r[0].strip())
      elif it["t"]=="snell":
        r=snell_acct_file(it["u"],"line",host)
        if r: out.append(r[0].strip())
      elif it["t"]=="hy2":
        r=hy_peer_file(it["u"],"link",host)
        if r: out.append(r[0].strip())
    except Exception: continue
  return "\n".join(out)+"\n"

def ck_ports():
  # every SSH port an account can have in a link, with a label (an account only gets the ones that really apply to it)
  pc=rjson(PORTS,{}); tl=tls_cfg(); out={}
  def add(ps,k):
    for q in ps:
      q=to_port(q)
      if q: out.setdefault(q,[]).append(k)
  add(sorted(sshd_ports()),"OpenSSH"); add(pc.get("db",[]),"Dropbear"); add(pc.get("tdb",[]),"Dropbear-S2"); add(game_ports(),"Game")
  if tl["on"]: add(tl["ports"],"TLS"); add(tl["tports"],"TLS-S2")
  return [{"p":q,"k":" / ".join(v)} for q,v in sorted(out.items())]

def bundle_list():
  return [{"tok":t,"name":v["name"],"n":len(v["items"]),"ts":v.get("ts",0)} for t,v in sorted(bundle_load().items(),key=lambda kv:-kv[1].get("ts",0))]

# ---- 6) subscription links and QR codes
def sub_find(tok):
  if not re.match(r"^[0-9a-f]{24}\Z",str(tok)): return None
  for u,m in rjson(META,{}).items():
    if m.get("tok")==tok and u in user_uid_map(): return u
  return None

def sub_data(u,hosthdr):
  x=next((y for y in get_users({}) if y["u"]==u),None)
  if not x: return None
  tc=tunnel_status(False); pc=rjson(PORTS,{}); out=x["tm"]=="tunnel"; inB=x.get("en")=="B" and tc["conf"]
  host=tc["host"] if inB else re.sub(r":\d+$","",hosthdr or "")
  dbl=list(pc.get("tdb" if out else "db",[])) if x.get("cx")!="game" else game_ports()
  if x.get("cx")=="all": dbl=dbl+[g for g in game_ports() if g not in dbl]          # normal ports + the game port
  if inB:
    mp={r["a"]:r["b"] for r in tc["rev_map"]}; s2=pc.get("ssh2") or 0
    ssh=[mp[s2]] if s2 in mp else []; dbl=[mp[p] for p in dbl if p in mp]
  else: ssh=sorted(sshd_ports())
  if x.get("cx")=="game": ssh=[]                                     # a game account is meant for the game port only
  x.update({"host":host,"ssh":ssh,"db":dbl,"in":"B" if inB else "A","out":"B" if out else "A","exit":(tc["exit"] or tc["host"]) if out else host})
  tl=tls_cfg(); x["tls"]=None
  if tl["on"] and x.get("cx","both") not in ("normal","game"):                    # SSH over TLS: the host is the domain if there is one (the exit server's address when entering via server 2)
    tp=list(tl["tports" if out else "ports"])
    if inB: mp2={r["a"]:r["b"] for r in tc["rev_map"]}; tp=[mp2[p] for p in tp if p in mp2]
    if tp:
      x["tls"]={"host":host if inB else (tl["domain"] or host),"ports":tp,"sni":tl["domain"],"insecure":tl["mode"]=="self"}
      if x["cx"]=="tls": x["db"]=[]; x["ssh"]=[]                  # TLS-only account: do not offer the plain ports
  return x

def ssh_uri(x):
  if x.get("tls") and not (x["db"] or x["ssh"]): return ssh_uris(x)[0]
  p=(x["db"] or x["ssh"] or [22])[0]
  return "ssh://%s:%s@%s:%d#%s"%(quote(x["u"],safe=""),quote(x["pw"],safe=""),x["host"],p,quote("CK.VPN-"+x["u"],safe=""))

def ssh_uris(x,b64auth=False,only=None):
  # one ssh:// link per usable port: ssh://user:pass@host:port#remark  (b64auth: base64("user:pass") as the userinfo; only: keep just these ports)
  out=[]; seen=set()
  for p in list(x["db"])+list(x["ssh"]):
    if p in seen or (only and p not in only): continue
    seen.add(p)
    ui=quote(base64.b64encode(("%s:%s"%(x["u"],x["pw"])).encode()).decode(),safe="") if b64auth else "%s:%s"%(quote(x["u"],safe=""),quote(x["pw"],safe=""))
    out.append("ssh://%s@%s:%d#%s"%(ui,x["host"],p,quote("CK.VPN-%s-%d"%(x["u"],p),safe="")))
  t=x.get("tls")
  if t:                                            # SSH over TLS (there is no standard URI: security=tls + sni is the usual convention)
    q="?security=tls"+("&sni="+quote(t["sni"],safe="") if t.get("sni") else "")+("&allowInsecure=1" if t.get("insecure") else "")
    for p in t["ports"]:
      if only and p not in only: continue
      ui=quote(base64.b64encode(("%s:%s"%(x["u"],x["pw"])).encode()).decode(),safe="") if b64auth else "%s:%s"%(quote(x["u"],safe=""),quote(x["pw"],safe=""))
      out.append("ssh://%s@%s:%d%s#%s"%(ui,t["host"],p,q,quote("CK.VPN-%s-TLS-%d"%(x["u"],p),safe="")))
  return out or [ssh_uri(x)]

def sub_list(u,hosthdr,fmt,auth):
  x=sub_data(u,hosthdr)
  if not x: return None,None,{}
  text="\n".join(ssh_uris(x,auth=="b64"))+"\n"
  body=base64.b64encode(text.encode()).decode() if fmt!="plain" else text
  m=rjson(META,{}).get(u,{}); q=float(m.get("q",0)); ex=shadow_map().get(u,("",""))[1]
  hdr={"Cache-Control":"no-store","Content-Disposition":'inline; filename="ckvpn-%s.txt"'%u,"Profile-Title":"CK.VPN-%s"%u,"Profile-Update-Interval":"12",
       "Subscription-Userinfo":"upload=0; download=%d; total=%d; expire=%d"%(int(m.get("u",0)),int(q*1073741824),(int(ex)*86400 if ex.isdigit() else 0))}
  return x,body,hdr

def qr_svg(text):
  if not HAVE_QR: return ""
  img=qrcode.make(text,image_factory=qrcode.image.svg.SvgPathImage,box_size=10,border=2)
  b=io.BytesIO(); img.save(b); return b.getvalue().decode()

SUBT={"fa":{"dir":"rtl","title":"وضعیت اکانت","status":"وضعیت","ok":"فعال","bad":"منقضی/پر","exp":"انقضا","days":"روز","usage":"مصرف","unl":"نامحدود",
  "conc":"اتصال همزمان","info":"اطلاعات اتصال","host":"آدرس","user":"نام کاربری","pw":"رمز","ssh":"پورت‌های SSH","db":"پورت‌های Dropbear","exit":"IP خروجی",
  "qr":"لینک و QR","cpl":"کپی لینک ssh","cpa":"کپی همه‌ی اطلاعات","copied":"کپی شد","other":"English","tls":"پورت‌های TLS","insec":"گواهی self-signed است: در برنامه گزینه‌ی «اجازه به گواهی نامعتبر / Allow insecure» را روشن کنید."},
 "en":{"dir":"ltr","title":"Account status","status":"Status","ok":"Active","bad":"Expired/Full","exp":"Expires","days":"days","usage":"Usage","unl":"Unlimited",
  "conc":"Concurrent connections","info":"Connection info","host":"Host","user":"Username","pw":"Password","ssh":"SSH ports","db":"Dropbear ports","exit":"Exit IP",
  "qr":"Link & QR","cpl":"Copy ssh link","cpa":"Copy all info","copied":"Copied","other":"فارسی","tls":"TLS ports","insec":"The certificate is self-signed: turn on \"Allow insecure\" in the app."}}
SUBHTML='''<!DOCTYPE html><html lang="@@LANG@@" dir="@@DIR@@"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>CK.VPN - @@USER@@</title><meta name="robots" content="noindex">
<style>:root{--bg:#0b1120;--card:#111827;--bd:#1f2937;--tx:#f3f4f6;--mu:#9ca3af;--pr:#06b6d4;--ok:#10b981;--er:#ef4444;--wn:#f59e0b}
*{box-sizing:border-box;margin:0;padding:0;font-family:system-ui,Tahoma,sans-serif}body{background:var(--bg);color:var(--tx);padding:1rem;max-width:560px;margin:auto}
.card{background:var(--card);border:1px solid var(--bd);border-radius:14px;padding:1.1rem;margin-bottom:1rem}h1{font-size:1.3rem}h3{margin-bottom:.6rem;color:var(--pr)}
.row{display:flex;justify-content:space-between;gap:.6rem;padding:.4rem 0;border-bottom:1px solid var(--bd);font-size:.9rem}.row:last-child{border:0}.row span:first-child{color:var(--mu)}
.bar{height:10px;border-radius:99px;background:#080c17;overflow:hidden;margin:.5rem 0}.bar>i{display:block;height:100%;background:var(--pr)}
.btn{background:var(--pr);color:#031116;border:0;padding:.5rem .9rem;border-radius:8px;font-weight:700;cursor:pointer;margin:.15rem}
.bdg{padding:.15rem .6rem;border-radius:99px;font-size:.75rem;font-weight:700}.ok{background:rgba(16,185,129,.15);color:var(--ok)}.er{background:rgba(239,68,68,.15);color:var(--er)}
code{direction:ltr;display:inline-block;word-break:break-all;color:var(--pr)}.qr{background:#fff;border-radius:12px;padding:10px;max-width:240px;margin:.6rem auto}.qr svg{width:100%;height:auto;display:block}</style></head><body>
<div class="card" style="display:flex;align-items:center;gap:.8rem"><div style="font-size:2rem;font-weight:800;color:var(--pr)">CK</div><div><h1>CK.VPN</h1><div style="color:var(--mu);font-size:.8rem">@@USER@@</div></div><a href="?lang=@@OTHERLANG@@" onclick="try{localStorage.setItem('lang','@@OTHERLANG@@')}catch(e){}" style="margin-inline-start:auto;color:var(--pr);font-size:.8rem;text-decoration:none">@@T_other@@</a></div>
<div class="card"><h3>@@T_title@@</h3>
<div class="row"><span>@@T_status@@</span><span class="bdg @@STCLS@@">@@STTXT@@</span></div>
<div class="row"><span>@@T_exp@@</span><span dir="ltr">@@EXP@@ (@@DL@@ @@T_days@@)</span></div>
<div class="row"><span>@@T_usage@@</span><span dir="ltr">@@USED@@ / @@QUOTA@@</span></div><div class="bar"><i style="width:@@PCT@@%"></i></div>
<div class="row"><span>@@T_conc@@</span><span>@@LIM@@</span></div></div>
<div class="card"><h3>@@T_info@@</h3>
<div class="row"><span>@@T_host@@</span><code>@@HOST@@</code></div><div class="row"><span>@@T_user@@</span><code>@@USER@@</code></div><div class="row"><span>@@T_pw@@</span><code>@@PASS@@</code></div>
<div class="row"><span>@@T_ssh@@</span><code>@@SSH@@</code></div><div class="row"><span>@@T_db@@</span><code>@@DB@@</code></div>
<div class="row"><span>UDPGW</span><code>127.0.0.1:7300</code></div>
<div class="row"><span>@@T_exit@@</span><code>@@EXIT@@</code></div>@@TLSROWS@@</div>
<div class="card" style="text-align:center"><h3>@@T_qr@@</h3><div class="qr">@@QR@@</div><div style="margin:.5rem 0"><code>@@URI@@</code></div>
<button class="btn" onclick="cp(@@URIJS@@)">@@T_cpl@@</button><button class="btn" onclick="cp(@@ALLJS@@)">@@T_cpa@@</button></div>
<script>function cp(t){var ok=function(){alert("@@T_copied@@")},fb=function(){try{var a=document.createElement("textarea");a.value=t;a.style.cssText="position:fixed;opacity:0";document.body.appendChild(a);a.focus();a.select();a.setSelectionRange(0,t.length);var r=document.execCommand("copy");a.remove();if(r){ok();return}}catch(e){}prompt("Copy:",t)};if(window.isSecureContext&&navigator.clipboard&&navigator.clipboard.writeText)navigator.clipboard.writeText(t).then(ok,fb);else fb()}
try{if(!/[?&]lang=/.test(location.search)&&localStorage.getItem("lang")==="en")location.replace(location.pathname+"?lang=en")}catch(e){}</script></body></html>'''

def sub_page(u,hosthdr,lang="fa"):
  lang="en" if lang=="en" else "fa"; T=SUBT[lang]
  x=sub_data(u,hosthdr)
  if not x: return None
  esc_=lambda v: (str(v).replace("&","&amp;").replace("<","&lt;").replace(">","&gt;").replace('"',"&quot;"))
  uri=ssh_uri(x); q=x["q"]; used_txt=x["ugb"]
  try: pct=min(100,int(100*float(x["ugb"].split()[0])*(1024 if x["ugb"].endswith("GB") else 1)/(q*1024))) if q>0 else 0
  except Exception: pct=0
  bad=x["expd"] or x["qfull"]
  allt="Host: %s\nUser: %s\nPass: %s\nSSH ports: %s\nDropbear ports: %s\nUDPGW: 127.0.0.1:7300"%(x["host"],x["u"],x["pw"],", ".join(map(str,x["ssh"])) or "-",", ".join(map(str,x["db"])) or "-")
  tr=""; t=x.get("tls")
  if t:
    allt+="\n\n"+tls_manual_text(x)
    tr='<div class="row"><span>%s</span><code>%s</code></div>'%(T["tls"],esc_(", ".join(map(str,t["ports"]))))
    if t.get("sni"): tr+='<div class="row"><span>SNI</span><code>%s</code></div>'%esc_(t["sni"])
    if t.get("insecure"): tr+='<div class="row" style="color:var(--wn);font-size:.8rem">%s</div>'%esc_(T["insec"])
  rep={"TLSROWS":tr,"USER":esc_(x["u"]),"STCLS":"er" if bad else "ok","STTXT":T["bad"] if bad else T["ok"],"EXP":esc_(x["exp"]),"DL":x["dl"],"USED":esc_(used_txt),
       "QUOTA":("%g GB"%q) if q>0 else T["unl"],"PCT":pct,"LIM":x["lim"],"HOST":esc_(x["host"]),"PASS":esc_(x["pw"]),
       "SSH":esc_(", ".join(map(str,x["ssh"])) or "-"),"DB":esc_(", ".join(map(str,x["db"])) or "-"),"EXIT":esc_(x["exit"]),
       "QR":qr_svg(uri) or "<div style='color:#555;font-size:.8rem'>QR unavailable (python3-qrcode)</div>","URI":esc_(uri),
       "URIJS":json.dumps(uri).replace("<","\\u003c").replace("\"","&quot;"),"ALLJS":json.dumps(allt).replace("<","\\u003c").replace("\"","&quot;")}
  h=SUBHTML.replace("@@LANG@@",lang).replace("@@DIR@@",T["dir"]).replace("@@OTHERLANG@@","fa" if lang=="en" else "en")
  for k,v in T.items(): h=h.replace("@@T_%s@@"%k,v)
  for k,v in rep.items(): h=h.replace("@@%s@@"%k,str(v))
  return h

# ---- 7) history: tunnel health, load, daily traffic per user
def res_now():
  try:
    l1=float(open("/proc/loadavg").read().split()[0]); cpu=min(100.0,round((l1/(os.cpu_count() or 1))*100,1))
  except Exception: cpu=0.0
  try:
    mi={l.split()[0].rstrip(":"):int(l.split()[1]) for l in open("/proc/meminfo") if len(l.split())>=2}
    mem=round(((mi.get("MemTotal",1)-mi.get("MemAvailable",0))/mi.get("MemTotal",1))*100,1)
  except Exception: mem=0.0
  up=-1; rtt=0
  if tconf().get("TUN_HOST"):
    ok,ms=tun_probe(); up=1 if ok else 0; rtt=ms
  return {"t":int(time.time()),"up":up,"rtt":rtt,"cpu":cpu,"mem":mem}

def hist_tick():
  r=res_now(); h=rjson(HIST,{"s":[],"d":{}})
  h["s"]=(h.get("s",[])+[[r["t"],r["up"],r["rtt"],r["cpu"],r["mem"]]])[-1440:]
  day=datetime.now().strftime("%Y-%m-%d"); dd=h.setdefault("d",{}); cur=dd.setdefault(day,{})
  with ML:
    snap=dict(DAYU); DAYU.clear()
  for u,b in snap.items(): cur[u]=int(cur.get(u,0))+int(b)
  for k in sorted(dd)[:-35]: dd.pop(k,None)
  wjson(HIST,h)
  return r

def hist_get():
  h=rjson(HIST,{"s":[],"d":{}}); days=sorted(h.get("d",{}))[-14:]
  return {"s":h.get("s",[]),"d":{k:h["d"][k] for k in days}}

# ---------- HTTP ----------
import ipaddress, gzip
def req_len(raw,path):
  # Content-Length of a request body: (bytes, 0) or (0, http status). Negative / non-numeric / oversize bodies are refused before reading
  try: n=int(str(raw if raw is not None else "0").strip())
  except ValueError: return 0,400
  if n<0: return 0,400
  if n>(32<<20 if path=="/api/restore" else 1<<20): return 0,413
  return n,0

def ip_allowed(ip,allow):
  # panel IP allowlist: empty list = everybody
  if not allow: return True
  try:
    a=ipaddress.ip_address(str(ip).split("%")[0])
    if a.version==6 and a.ipv4_mapped: a=a.ipv4_mapped
  except ValueError: return False
  for n in allow:
    try:
      if a in ipaddress.ip_network(str(n),strict=False): return True
    except ValueError: continue
  return False

def allow_parse(items):
  out=[]
  for x in items[:200]:
    x=str(x).strip()
    if not x: continue
    try: n=str(ipaddress.ip_network(x,strict=False))
    except ValueError: raise ValueError(x[:60])
    if n not in out: out.append(n)
  if len(out)>50: raise ValueError("max 50 entries")
  return out

def allow_save(d,me):
  raw=d.get("list",[])
  if isinstance(raw,str): raw=re.split(r"[\s,;]+",raw)
  if not isinstance(raw,list): return 400,{"ok":0,"msg":"Invalid list"}
  try: lst=allow_parse(raw)
  except ValueError as e: return 400,{"ok":0,"msg":"Invalid address: "+str(e)}
  if lst and not ip_allowed(me,lst): return 400,{"ok":0,"msg":"Your own address ("+me+") must be in the list, otherwise you would lock yourself out"}
  c=rjson(CFG,{"port":2053,"username":"admin","password":"admin"}); c["allow"]=lst; wjson(CFG,c)
  return 200,{"ok":1,"list":lst}

def prune_auth():
  now=time.time()
  for k in [k for k,v in list(NETRL.items()) if not v or now-v[-1]>60]: NETRL.pop(k,None)
  for u in list(DROP):
    DROP[u]={ip:t for ip,t in DROP[u].items() if now-t<600}
    if not DROP[u]: DROP.pop(u,None)
  for t in [k for k,v in list(TOK.items()) if v<=now]: TOK.pop(t,None)
  for k in list(FAIL):
    FAIL[k]=[t for t in FAIL.get(k,[]) if now-t<300]
    if not FAIL[k]: FAIL.pop(k,None)

def cli_allow_off():
  c=rjson(CFG,{}); c["allow"]=[]; wjson(CFG,c); print("IP allowlist cleared: the panel accepts every address again."); return 0


NET_PAGE="""<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Network test</title>
<style>body{font-family:sans-serif;background:#0b1120;color:#f3f4f6;margin:0;padding:1rem}table{border-collapse:collapse;width:100%;max-width:520px}td,th{padding:.35rem .6rem;border-bottom:1px solid #1f2937;text-align:left}.ok{color:#10b981}.er{color:#ef4444}.wn{color:#f59e0b}button{padding:.5rem 1rem;background:#06b6d4;border:0;border-radius:8px;color:#00131a;font-weight:700;cursor:pointer}</style></head><body>
<h3>Transfer test / تست انتقال</h3>
<p style="font-size:.85rem;color:#9ca3af;max-width:520px;line-height:1.7">Downloads random data of growing size from this address, each on a new connection, and shows where a transfer is cut. Run it on the address that fails (the domain) and on the one that works (the IP). / داده‌ی تصادفی با اندازه‌ی افزایشی از همین آدرس می‌گیرد و نشان می‌دهد انتقال از کجا قطع می‌شود. هم روی آدرسی که مشکل دارد (دامنه) اجرا کن و هم روی آدرسی که کار می‌کند (IP).</p>
<button id="b" onclick="run()">Start / شروع</button><table id="t" style="margin-top:1rem"></table><p id="v" style="font-weight:700"></p>
<script>
var SZ=[2,4,8,12,16,24,32,48,64,96,128,192,256];
async function one(kb){var ac=new AbortController(),to=setTimeout(function(){ac.abort()},10000),got=0,t0=Date.now();
 try{var r=await fetch("/net/blob?n="+kb*1024+"&r="+Math.random(),{cache:"no-store",signal:ac.signal});if(!r.ok){clearTimeout(to);return{s:"er",m:"HTTP "+r.status,got:0}}
  var rd=r.body.getReader();for(;;){var x=await rd.read();if(x.done)break;got+=x.value.length}clearTimeout(to);
  return got>=kb*1024?{s:"ok",m:"complete",got:got,ms:Date.now()-t0}:{s:"er",m:"CUT after "+got+" bytes",got:got}}
 catch(e){clearTimeout(to);return{s:"er",m:(e&&e.name==="AbortError"?"no data for 10 s (after "+got+" bytes)":"connection error after "+got+" bytes"),got:got}}}
async function run(){var t=document.getElementById("t"),v=document.getElementById("v"),b=document.getElementById("b");b.disabled=true;t.innerHTML="<tr><th>Size</th><th>Result</th></tr>";v.innerText="";var last=0,first=0;
 for(var i=0;i<SZ.length;i++){var r=await one(SZ[i]);t.innerHTML+='<tr><td>'+SZ[i]+' KB</td><td class="'+r.s+'">'+r.m+(r.ms?" ("+r.ms+" ms)":"")+"</td></tr>";if(r.s==="ok")last=SZ[i];else if(!first)first=SZ[i]}
 v.innerHTML=!first?'<span class="ok">Everything arrived (up to '+last+' KB). / همه‌چیز کامل رسید.</span>':'<span class="er">Largest complete transfer: '+(last||"none")+' KB; first failure at '+first+' KB. / بزرگ‌ترین انتقال کامل: '+(last||"هیچ")+' کیلوبایت؛ اولین شکست در '+first+' کیلوبایت.</span>';b.disabled=false}
</script></body></html>"""
NETRL={}
def net_blob(ip,q):
  # random bytes of the asked size (1 B .. 256 KB) for the transfer test; rate limited per address
  now=time.time(); h=[t for t in NETRL.get(ip,[]) if now-t<60]
  if len(h)>=120: return None
  h.append(now); NETRL[ip]=h
  try: n=min(max(int(q.get("n",["1024"])[0]),1),262144)
  except ValueError: n=1024
  return os.urandom(n)

class Srv(ThreadingHTTPServer):
  allow_reuse_address=True; daemon_threads=True; request_queue_size=64; ctx=None
  def finish_request(s,request,client_address):
    try:
      if s.ctx is not None:
        request.settimeout(10)
        if request.recv(1,socket.MSG_PEEK)==b"\x16": request=s.ctx.wrap_socket(request,server_side=True)
        elif rjson(CFG,{}).get("plain_sub") and re.match(rb"GET /s/[0-9a-f]{24}[ ?]",request.recv(2048,socket.MSG_PEEK)): pass     # opt-in: subscription URL over plain HTTP
        else:                                   # plain HTTP on the TLS port: answer with a redirect to https
          buf=request.recv(4096); host=""
          for l in buf.split(b"\r\n"):
            if l.lower().startswith(b"host:"): host=l[5:].strip().decode("latin1")[:100]
          host=re.sub(r"[^A-Za-z0-9.:\[\]-]","",host) or "localhost"
          request.sendall(("HTTP/1.1 301 Moved Permanently\r\nLocation: https://%s/\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"%host).encode())
          return
        request.settimeout(30)                   # idle timeout per read: a stalled client can no longer hold a thread forever
      s.RequestHandlerClass(request,client_address,s)
    except Exception: pass
    finally:
      try: request.close()
      except Exception: pass

class H(BaseHTTPRequestHandler):
  timeout=30
  def log_message(s,*a): pass
  def blocked(s,p):
    if p.startswith("/s/"): return False                      # public subscription links stay reachable for users' apps
    return not ip_allowed(s.client_address[0],rjson(CFG,{}).get("allow") or [])
  def js(s,d,c=200):
    b=json.dumps(d).encode("utf-8")
    s.send_response(c); s.send_header("Content-Type","application/json; charset=utf-8")
    s.send_header("Content-Length",str(len(b))); s.end_headers(); s.wfile.write(b)
  def raw(s,b,ctype,c=200,extra=None):
    s.send_response(c); s.send_header("Content-Type",ctype); s.send_header("Content-Length",str(len(b)))
    for k,v in (extra or {}).items(): s.send_header(k,v)
    s.end_headers(); s.wfile.write(b)
  def auth(s):
    a=s.headers.get("Authorization","")
    return a.startswith("Bearer ") and TOK.get(a[7:].strip(),0)>time.time()
  def do_GET(s):
    try:
      p=urlparse(s.path).path
      if s.blocked(p): s.js({"err":3},403); return
      if p in ("/","/index.html"):
        b=open(HTML,"rb").read(); gz="gzip" in s.headers.get("Accept-Encoding","").lower()
        if gz: b=gzip.compress(b,6)                       # 134 KB -> ~40 KB: far less to get through a network that cuts long transfers
        s.send_response(200); s.send_header("Content-Type","text/html;charset=utf-8"); s.send_header("Cache-Control","no-cache"); s.send_header("Vary","Accept-Encoding")   # no-cache: revalidate, a panel update shows up without a hard refresh
        if gz: s.send_header("Content-Encoding","gzip")
        s.send_header("Content-Length",str(len(b))); s.end_headers(); s.wfile.write(b); return
      if p=="/net": s.raw(NET_PAGE.encode(),"text/html;charset=utf-8",200,{"Cache-Control":"no-store"}); return
      if p=="/net/blob":
        b=net_blob(s.client_address[0],parse_qs(urlparse(s.path).query))
        if b is None: s.js({"err":2},429); return
        s.raw(b,"application/octet-stream",200,{"Cache-Control":"no-store"}); return
      if p.startswith("/s/"):                                   # public subscription page (secret token in the URL)
        k="s:"+s.client_address[0]; now=time.time(); FAIL[k]=[t for t in FAIL.get(k,[]) if now-t<300]
        if len(FAIL[k])>=20: s.js({"err":2},429); return
        qs=parse_qs(urlparse(s.path).query); host=s.headers.get("Host","")
        bd=bundle_find(p[3:])
        if bd:                                                  # CK Client bundle: always plain text (a Snell-only body must not be base64)
          s.raw(bundle_body(bd,host).encode(),"text/plain; charset=utf-8",200,{"Cache-Control":"no-store","Profile-Title":"CK.VPN-"+bd["name"],"Profile-Update-Interval":"12"}); return
        u=sub_find(p[3:])
        fmt=qs.get("fmt",[""])[0] or ("html" if "text/html" in s.headers.get("Accept","") else "b64")     # apps do not ask for text/html
        if not u: FAIL[k].append(now); s.raw(b"not found","text/plain",404); return
        if fmt=="html":
          s.raw(sub_page(u,host,qs.get("lang",["fa"])[0]).encode(),"text/html; charset=utf-8",200,{"Cache-Control":"no-store","Referrer-Policy":"no-referrer","X-Robots-Tag":"noindex"}); return
        x,body,hdr=sub_list(u,host,fmt,qs.get("auth",["plain"])[0])
        if body is None: s.raw(b"not found","text/plain",404); return
        s.raw(body.encode(),"text/plain; charset=utf-8",200,hdr); return
      if not s.auth(): s.js({"err":1},401); return
      if must_change(): s.js({"err":"must_change"},403); return
      if p=="/api/qr":
        u=parse_qs(urlparse(s.path).query).get("u",[""])[0]; x=sub_data(u,s.headers.get("Host",""))
        if not x: s.js({"err":404},404); return
        s.raw(qr_svg(ssh_uri(x)).encode(),"image/svg+xml"); return
      if p=="/api/sublinks":
        u=parse_qs(urlparse(s.path).query).get("u",[""])[0]; x=sub_data(u,s.headers.get("Host",""))
        if not x: s.js({"err":404},404); return
        s.js({"ssh":ssh_uris(x),"sshb":ssh_uris(x,True),"plain_sub":bool(rjson(CFG,{}).get("plain_sub")),"tlsinfo":tls_manual_text(x)}); return
      if p=="/api/bundles": s.js({"list":bundle_list()}); return
      if p=="/api/ckports": s.js({"ports":ck_ports()}); return
      if p=="/api/allow": s.js({"list":rjson(CFG,{}).get("allow") or [],"me":s.client_address[0]}); return
      if p=="/api/game": s.js(game_state()); return
      if p=="/api/awg": s.js(awg_state()); return
      if p=="/api/awg/file":
        q=parse_qs(urlparse(s.path).query); r=awg_peer_file(q.get("u",[""])[0],q.get("fmt",["conf"])[0],s.headers.get("Host","").split(":")[0])
        if r is None: s.js({"err":404},404)
        else: s.raw(r[0].encode(),"text/plain; charset=utf-8",200,{"Content-Disposition":'attachment; filename="%s"'%r[1],"Cache-Control":"no-store"})
        return
      if p=="/api/wgu": s.js(wgu_state()); return
      if p=="/api/wgu/file":
        q=parse_qs(urlparse(s.path).query); r=wgu_peer_file(q.get("u",[""])[0],q.get("fmt",["conf"])[0],s.headers.get("Host","").split(":")[0])
        if r is None: s.js({"err":404},404)
        else: s.raw(r[0].encode(),"text/plain; charset=utf-8",200,{"Content-Disposition":'attachment; filename="%s"'%r[1],"Cache-Control":"no-store"})
        return
      if p=="/api/wgu/qr":
        r=wgu_peer_file(parse_qs(urlparse(s.path).query).get("u",[""])[0],"conf",s.headers.get("Host","").split(":")[0])
        if r is None or not HAVE_QR: s.js({"err":404},404)
        else: s.raw(qr_svg(r[0]).encode(),"image/svg+xml",200,{"Cache-Control":"no-store"})
        return
      if p=="/api/hy2": s.js(hy_state()); return
      if p in ("/api/hy2/file","/api/hy2/qr"):
        q=parse_qs(urlparse(s.path).query); r=hy_peer_file(q.get("u",[""])[0],"link" if p.endswith("qr") else q.get("fmt",["link"])[0],s.headers.get("Host","").split(":")[0])
        if r is None or (p.endswith("qr") and not HAVE_QR): s.js({"err":404},404)
        elif p.endswith("qr"): s.raw(qr_svg(r[0].strip()).encode(),"image/svg+xml",200,{"Cache-Control":"no-store"})
        else: s.raw(r[0].encode(),"text/plain; charset=utf-8",200,{"Content-Disposition":'attachment; filename="%s"'%r[1],"Cache-Control":"no-store"})
        return
      if p=="/api/mtp": s.js(mtp_state()); return
      if p=="/api/reality": s.js(rl_state()); return
      if p=="/api/reality/file":
        q=parse_qs(urlparse(s.path).query); r=rl_peer_file(q.get("u",[""])[0],q.get("fmt",["link"])[0],s.headers.get("Host","").split(":")[0])
        if r is None: s.js({"err":404},404)
        else: s.raw(r[0].encode(),"text/plain; charset=utf-8",200,{"Content-Disposition":'attachment; filename="%s"'%r[1],"Cache-Control":"no-store"})
        return
      if p=="/api/reality/qr":
        r=rl_peer_file(parse_qs(urlparse(s.path).query).get("u",[""])[0],"link",s.headers.get("Host","").split(":")[0])
        if r is None or not HAVE_QR: s.js({"err":404},404)
        else: s.raw(qr_svg(r[0].strip()).encode(),"image/svg+xml")
        return
      if p=="/api/snell": s.js(snell_state(s.headers.get("Host","").split(":")[0])); return
      if p=="/api/snell/acct/file":
        q=parse_qs(urlparse(s.path).query); r=snell_acct_file(q.get("u",[""])[0],q.get("fmt",["clash"])[0],s.headers.get("Host","").split(":")[0],q.get("ver",[""])[0])
        if r is None: s.js({"err":404},404)
        else: s.raw(r[0].encode(),"text/plain; charset=utf-8",200,{"Content-Disposition":'attachment; filename="%s"'%r[1],"Cache-Control":"no-store"})
        return
      if p=="/api/netmon": s.js(netmon_state()); return
      if p=="/api/netmon/sessions": s.js(net_sessions()); return
      if p=="/api/netmon/udp": s.js(udp_flows()); return
      if p=="/api/history": s.js(hist_get()); return
      if p=="/api/telegram": s.js(tg_state()); return
      if p=="/api/templates": s.js(tpl_list()); return
      if p=="/api/cert": s.js({"info":cert_info(),"https":bool(SRV[0] and SRV[0].ctx is not None),"plain_sub":bool(rjson(CFG,{}).get("plain_sub"))}); return
      if p=="/api/tls": s.js(tls_state()); return
      if p=="/api/overview":
        st=stats(); bv=read_bv()
        pc=rjson(PORTS,{"ssh":22,"ssh2":2222,"db":[]}); pc["ssh_all"]=sorted(sshd_ports()); pc.setdefault("tdb",[])
        adm=str(rjson(CFG,{"username":"admin"}).get("username","admin")).strip()
        s.js({"st":st,"ports":pc,"bv":bv,"bbr":bbr_state(),"adm":adm,"tun":tunnel_status(False),"ver":VERSION,"fer":HAVE_FERNET,"qr":HAVE_QR,"tls":tls_brief(),"users":get_users(st["om"])}); return
      if p=="/api/tunnel": s.js(tunnel_status(True)); return
      s.js({"err":404},404)
    except Exception as e:
      try: s.js({"err":str(e)[:100]},500)
      except Exception: pass
  def do_POST(s):
    try:
      p=urlparse(s.path).path
      if s.blocked(p): s.js({"err":3},403); return
      ln,le=req_len(s.headers.get("Content-Length"),p)
      if le: s.js({"err":le},le); return
      try: d=json.loads(s.rfile.read(ln).decode("utf-8")) if ln>0 else {}
      except Exception: d={}
      if p=="/api/login":
        c=rjson(CFG,{"username":"admin","password":"admin"})
        ip=s.client_address[0]; now=time.time()
        FAIL[ip]=[t for t in FAIL.get(ip,[]) if now-t<300]
        if len(FAIL[ip])>=5: s.js({"err":2},429); return
        in_u=str(d.get("u","")).strip(); in_p=str(d.get("p","")).strip()
        cu=str(c.get("username","admin")).strip(); cp=str(c.get("password","admin")).strip()
        if in_u.lower()==cu.lower() and secrets.compare_digest(in_p.encode(),cp.encode()):
          t=secrets.token_hex(16); TOK[t]=time.time()+86400; s.js({"tok":t,"chg":1 if must_change() else 0})
        else:
          FAIL[ip].append(time.time()); s.js({"err":1},401)
        return
      if not s.auth(): s.js({"err":1},401); return
      if must_change() and p!="/api/admin": s.js({"err":"must_change"},403); return
      if p=="/api/user/save": c,r=user_save(d); s.js(r,c)
      elif p=="/api/user/bulk": c,r=user_bulk(d); s.js(r,c)
      elif p=="/api/template/save": c,r=tpl_save(d); s.js(r,c)
      elif p=="/api/template/del": c,r=tpl_del(d); s.js(r,c)
      elif p=="/api/cert": c,r=cert_save(d); s.js(r,c)
      elif p=="/api/tls/save": c,r=tls_apply(d); s.js(r,c)
      elif p=="/api/tls/issue": c,r=tls_issue_start(d); s.js(r,c)
      elif p=="/api/tls/self": c,r=tls_selfsign(); s.js(r,c)
      elif p=="/api/tls/renew": c,r=tls_renew_start(); s.js(r,c)
      elif p=="/api/plainsub":
        c2=rjson(CFG,{"port":2053,"username":"admin","password":"admin"}); c2["plain_sub"]=bool(d.get("on")); wjson(CFG,c2); s.js({"ok":1,"plain_sub":c2["plain_sub"]})
      elif p=="/api/telegram": c,r=tg_save(d); s.js(r,c)
      elif p=="/api/telegram/test": s.js({"ok":1 if tg_send("✅ CK.VPN v%s: Telegram connection works"%VERSION) else 0})
      elif p=="/api/telegram/detect": c,r=tg_detect(); s.js(r,c)
      elif p=="/api/telegram/backup": ok,er=tg_send_backup("manual"); s.js({"ok":1 if ok else 0,"msg":er})
      elif p=="/api/backup":
        pw=str(d.get("pass",""));
        if len(pw)<6: s.js({"ok":0,"msg":"Passphrase must be at least 6 characters"},400); return
        try: b=make_backup(pw)
        except Exception as e: s.js({"ok":0,"msg":str(e)[:100]},500); return
        s.raw(b,"application/octet-stream",200,{"Content-Disposition":'attachment; filename="ckvpn-%s.ckbk"'%datetime.now().strftime("%Y%m%d-%H%M")})
      elif p=="/api/restore":
        try: raw=base64.b64decode(str(d.get("data","")))
        except Exception: s.js({"ok":0,"msg":"Invalid file"},400); return
        c,r=restore_backup(raw,str(d.get("pass",""))); s.js(r,c)
      elif p=="/api/user/del": c,r=user_del(d); s.js(r,c)
      elif p=="/api/ports": c,r=apply_ports(d); s.js(r,c)
      elif p=="/api/badvpn": c,r=save_bv(d); s.js(r,c)
      elif p=="/api/netmon/save": c,r=netmon_save(d); s.js(r,c)
      elif p=="/api/netmon/capture": c,r=udp_capture(d.get("secs",8)); s.js(r,c)
      elif p=="/api/game": c,r=game_apply(bool(d.get("on"))); s.js(r,c)
      elif p=="/api/awg/install": c,r=awg_install(); s.js(r,c)
      elif p=="/api/awg/kernel": c,r=awg_kernel_install(); s.js(r,c)
      elif p=="/api/awg": c,r=awg_toggle(d); s.js(r,c)
      elif p=="/api/awg/peer": c,r=awg_peer_save(d); s.js(r,c)
      elif p=="/api/awg/peer/del": c,r=awg_peer_del(d); s.js(r,c)
      elif p=="/api/qrtext":
        t=str(d.get("text",""))
        if not HAVE_QR or not t or len(t)>3000: s.js({"err":404},404)
        else: s.raw(qr_svg(t).encode(),"image/svg+xml",200,{"Cache-Control":"no-store"})
      elif p=="/api/hy2/capture": c,r=hy_capture(d.get("secs",10)); s.js(r,c)
      elif p=="/api/wgu/capture": c,r=wgu_capture(str(d.get("u","")),d.get("secs",10)); s.js(r,c)
      elif p=="/api/hy2/install": c,r=hy_install(); s.js(r,c)
      elif p=="/api/hy2": c,r=hy_toggle(d); s.js(r,c)
      elif p=="/api/hy2/peer": c,r=hy_peer_save(d); s.js(r,c)
      elif p=="/api/hy2/peer/del": c,r=hy_peer_del(d); s.js(r,c)
      elif p=="/api/wgu/install": c,r=wgu_install(); s.js(r,c)
      elif p=="/api/wgu": c,r=wgu_toggle(d); s.js(r,c)
      elif p=="/api/wgu/peer": c,r=wgu_peer_save(d); s.js(r,c)
      elif p=="/api/wgu/peer/del": c,r=wgu_peer_del(d); s.js(r,c)
      elif p=="/api/awg/regen": c,r=awg_params_regen(); s.js(r,c)
      elif p=="/api/awg/capture": c,r=awg_capture(str(d.get("u","")),d.get("secs",10)); s.js(r,c)
      elif p=="/api/bundle": c,r=bundle_save(d); s.js(r,c)
      elif p=="/api/bundle/del": c,r=bundle_del(str(d.get("tok",""))); s.js(r,c)
      elif p=="/api/mtp/install": c,r=mtp_install(); s.js(r,c)
      elif p=="/api/mtp": c,r=mtp_toggle(d); s.js(r,c)
      elif p=="/api/mtp/user": c,r=mtp_user_save(d); s.js(r,c)
      elif p=="/api/mtp/user/del": c,r=mtp_user_del(d); s.js(r,c)
      elif p=="/api/reality/install": c,r=rl_install(); s.js(r,c)
      elif p=="/api/reality": c,r=rl_toggle(d); s.js(r,c)
      elif p=="/api/reality/scan": c,r=rl_rescan(); s.js(r,c)
      elif p=="/api/reality/regen": c,r=rl_regen(); s.js(r,c)
      elif p=="/api/reality/peer": c,r=rl_peer_save(d); s.js(r,c)
      elif p=="/api/reality/peer/del": c,r=rl_peer_del(d); s.js(r,c)
      elif p=="/api/reality/capture": c,r=rl_capture(str(d.get("u","")),d.get("secs",10)); s.js(r,c)
      elif p=="/api/snell/install": c,r=snell_install(d); s.js(r,c)
      elif p=="/api/snell": c,r=snell_toggle(d); s.js(r,c)
      elif p=="/api/snell/regen": c,r=snell_regen(); s.js(r,c)
      elif p=="/api/snell/capture": c,r=snell_capture_api(d); s.js(r,c)
      elif p=="/api/snell/key": c,r=snell_key_add(d); s.js(r,c)
      elif p=="/api/snell/key/del": c,r=snell_key_del(d); s.js(r,c)
      elif p=="/api/snell/acct": c,r=snell_acct_save(d); s.js(r,c)
      elif p=="/api/snell/acct/del": c,r=snell_acct_del(d); s.js(r,c)
      elif p=="/api/game/sshd": c,r=game_sshd_apply(d); s.js(r,c)
      elif p=="/api/bbr" and rjson(GAMEF,{}).get("on"): s.js({"ok":0,"msg":"Game Profile controls BBR and the queue discipline; turn it off first"},400)
      elif p=="/api/bbr":
        ok,msg=bbr_set(bool(d.get("on")))
        s.js({"ok":1 if ok else 0,"msg":msg,"bbr":bbr_state()},200 if ok else 400)
      elif p=="/api/tunnel/setup": c,r=tunnel_setup_start(d); s.js(r,c)
      elif p=="/api/tunnel/route": c,r=tunnel_route_apply(str(d.get("mode",""))); s.js(r,c)
      elif p=="/api/tunnel/ports": c,r=ports_sync(); s.js(r,c)
      elif p=="/api/tunnel/exit-update": c,r=tunnel_exit_update(); s.js(r,c)
      elif p=="/api/tunnel/restart": c,r=tunnel_restart(); s.js(r,c)
      elif p=="/api/tunnel/test": c,r=tunnel_test(); s.js(r,c)
      elif p=="/api/tunnel/remove": c,r=tunnel_remove(); s.js(r,c)
      elif p=="/api/allow": c,r=allow_save(d,s.client_address[0]); s.js(r,c)
      elif p=="/api/admin":
        c=rjson(CFG,{"port":2053,"username":"admin","password":"admin"})
        au=str(d.get("u","")).strip() or str(c.get("username","admin")).strip()
        ap=str(d.get("p","")).strip() or str(c.get("password","admin")).strip()
        if must_change() and (len(ap)<8 or ap=="admin"): s.js({"ok":0,"msg":"New password must be at least 8 characters and not 'admin'"},400); return
        if len(au)>=2 and len(ap)>=2:
          c["username"]=au; c["password"]=ap; wjson(CFG,c)
          TOK.clear()                                                     # a changed password signs out every other session
          t=secrets.token_hex(16); TOK[t]=time.time()+86400
          s.js({"ok":1,"u":au,"p":ap,"tok":t})
        else: s.js({"ok":0,"msg":"Min 2 chars"},400)
      else: s.js({"err":404},404)
    except Exception as e:
      try: s.js({"ok":0,"msg":str(e)[:100]},400)
      except Exception: pass

def cli_tunnel_setup(host,port,user,mode="ssh"):
  p,err=tunnel_params({"host":host,"port":port,"user":user,"pw":"x"})
  if err: print(err[1]["msg"]); return 1
  pw=getpass.getpass(f"Password of {user}@{host}: ")
  if not pw: print("Password required"); return 1
  CLI[0]=True; print(f"Setting up the tunnel to {host}:{p[1]} ...")
  ok=tunnel_setup_run(host,p[1],user,pw,"wg" if mode=="wg" else "ssh")
  print("Tunnel is UP" if ok else "FAILED (nothing was changed for your users)")
  return 0 if ok else 1

if __name__=="__main__":
  if len(sys.argv)>=5 and sys.argv[1]=="--tunnel-setup": sys.exit(cli_tunnel_setup(sys.argv[2],sys.argv[3],sys.argv[4],sys.argv[5] if len(sys.argv)>5 else "ssh"))
  if len(sys.argv)>=3 and sys.argv[1]=="--cert-renewed": sys.exit(cli_cert_renewed(sys.argv[2]))
  if len(sys.argv)>=2 and sys.argv[1]=="--allow-off": sys.exit(cli_allow_off())
  open(DB,"a").close()
  try: migrate_secrets()
  except Exception: pass
  threading.Thread(target=mon,daemon=True).start()
  threading.Thread(target=netmon_loop,daemon=True).start()
  threading.Thread(target=snell_loop,daemon=True).start()
  threading.Thread(target=awg_loop,daemon=True).start()
  threading.Thread(target=wgu_loop,daemon=True).start()
  threading.Thread(target=hy_loop,daemon=True).start()
  threading.Thread(target=lambda: mtp_latency_migrate(),daemon=True).start()
  threading.Thread(target=rl_loop,daemon=True).start()
  threading.Thread(target=tg_poll,daemon=True).start()
  c=rjson(CFG,{})
  srv=Srv((str(c.get("bind","0.0.0.0")),int(c.get("port",2053))),H); SRV[0]=srv  # nosec B104 - the panel is meant to be reachable
  try:
    if ensure_cert(): srv.ctx=tls_ctx()
  except Exception: srv.ctx=None                 # no openssl / bad certificate: fall back to plain HTTP
  srv.serve_forever()
PYEOF
sed -i "s/__VERSION__/$VERSION/g" /opt/sshplus-panel/app.py
chmod 755 /opt/sshplus-panel/app.py
python3 -m py_compile /opt/sshplus-panel/app.py || { echo "FAILED: app.py syntax error"; exit 1; }
echo "=== STEP 3 OK ==="
}

# ------------------------------------------------------------------------------
step4() {
echo ">>> [4/4] Panel UI + start services"
cat > /opt/sshplus-panel/index.html <<'HTMLEOF'
<!DOCTYPE html>
<html lang="fa" dir="rtl">
<head>
<meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>CK.VPN</title>
<link rel="icon" href="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 48 48'%3E%3Crect width='48' height='48' rx='12' fill='%2306b6d4'/%3E%3Ctext x='24' y='31' text-anchor='middle' font-family='Arial' font-weight='800' font-size='19' fill='white'%3ECK%3C/text%3E%3C/svg%3E">
<style>
:root{--bg:#0b1120;--card:#111827;--bd:#1f2937;--tx:#f3f4f6;--mu:#9ca3af;--pr:#06b6d4;--ok:#10b981;--er:#ef4444;--wn:#f59e0b}
@font-face{font-family:"Vazirmatn";font-weight:100 900;font-display:swap;src:url(data:font/woff2;base64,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) format("woff2")}
*{box-sizing:border-box;margin:0;padding:0;font-family:Vazirmatn,system-ui,Tahoma,sans-serif}
body{background:var(--bg);color:var(--tx);padding:1rem;max-width:1280px;margin:auto}
.card{background:var(--card);border:1px solid var(--bd);border-radius:12px;padding:1.1rem;margin-bottom:1rem}
.g4{display:grid;grid-template-columns:repeat(auto-fit,minmax(195px,1fr));gap:.75rem;margin-bottom:1rem}
.g2{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(310px,100%),1fr));gap:1rem;margin-bottom:1rem}
textarea{width:100%;background:#080c17;border:1px solid var(--bd);color:var(--tx);padding:.55rem;border-radius:8px;margin:.25rem 0 .7rem;font-family:monospace;font-size:.75rem}
input,select{width:100%;background:#080c17;border:1px solid var(--bd);color:var(--tx);padding:.55rem;border-radius:8px;margin:.25rem 0 .7rem}
label{font-size:.8rem;color:var(--mu)}
.btn{background:var(--pr);color:#031116;border:none;padding:.55rem 1rem;border-radius:8px;font-weight:700;cursor:pointer}
.btn-s{padding:.35rem .65rem;font-size:.8rem}.btn-e{background:var(--er);color:#fff}.btn-w{background:var(--wn);color:#000}.btn-o{background:var(--ok);color:#03130c}
.tab-bar{display:flex;flex-wrap:wrap;gap:.5rem;margin-bottom:1rem;border-bottom:1px solid var(--bd);padding-bottom:.75rem}
.tab-btn{background:var(--card);color:var(--mu);border:1px solid var(--bd);padding:.6rem 1rem;border-radius:10px;font-weight:700;cursor:pointer;flex:1 1 auto;text-align:center}
@media(max-width:640px){.tab-btn{padding:.5rem .6rem;font-size:.85rem}}
.tab-btn.act{background:rgba(6,182,212,.15);color:var(--pr);border-color:var(--pr)}
.bdg{padding:.2rem .6rem;border-radius:99px;font-size:.75rem;font-weight:700;display:inline-block;max-width:100%;overflow-wrap:anywhere}
.ok{background:rgba(16,185,129,.15);color:var(--ok)}.er{background:rgba(239,68,68,.15);color:var(--er)}.wn{background:rgba(245,158,11,.15);color:var(--wn)}
table{width:100%;border-collapse:collapse;font-size:.86rem}th,td{padding:.6rem;text-align:start;border-bottom:1px solid var(--bd)}
.hid{display:none!important}.modal{position:fixed;inset:0;background:rgba(0,0,0,.82);display:flex;align-items:center;justify-content:center;padding:1rem;z-index:99}
.fsec{border:1px solid var(--bd);border-radius:10px;padding:.7rem .8rem;margin-bottom:.7rem}
.fsec-t{font-size:.84rem;font-weight:700;color:var(--tx);margin-bottom:.5rem}
.fsec-s{font-weight:400;font-size:.74rem;color:var(--mu);margin-inline-start:.4rem}
.pchips{display:flex;flex-wrap:wrap;gap:.4rem}
.pchip{margin:0;cursor:pointer}
.pchip input{position:absolute;opacity:0;pointer-events:none}
.pchip span{display:inline-block;padding:.35rem .8rem;border:1px solid var(--bd);border-radius:999px;font-size:.82rem;color:var(--tx);background:transparent}
.pchip input:checked+span{background:var(--pr);border-color:var(--pr);color:#fff}
.pchip input:focus-visible+span{outline:2px solid var(--pr);outline-offset:2px}
.row{display:grid;grid-template-columns:repeat(auto-fit,minmax(130px,1fr));gap:.5rem}
</style>
</head>
<body>
<script>
/* first bytes of the page: if the rest (the main script) never arrives - a network path that cuts the connection after a few KB - "Login" explains it instead of failing with "login is not defined".
   The real login() in the main script replaces this stub. */
function login(){var e=document.getElementById("lErr"),m="The page was only partly loaded (the connection to this address was cut). Try the IP address instead of the domain name, or another network. / صفحه ناقص بارگذاری شد (اتصال به این آدرس قطع شده). با آدرس IP به‌جای دامنه یا با شبکه‌ی دیگری امتحان کن.";if(e)e.innerText=m;else alert(m)}
</script>
<div id="lBox" class="modal"><div class="card" style="width:100%;max-width:350px">
  <div style="text-align:end;margin:-.2rem 0 .2rem"><button class="btn btn-s langBtn" onclick="toggleLang()" title="Language / زبان">EN</button></div>
  <div style="display:flex;flex-direction:column;align-items:center;gap:.4rem;margin-bottom:.9rem"><svg width="56" height="56" viewBox="0 0 48 48" role="img" aria-label="CK.VPN"><defs><linearGradient id="lg2" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#06b6d4"/><stop offset="1" stop-color="#6366f1"/></linearGradient></defs><rect width="48" height="48" rx="12" fill="url(#lg2)"/><path d="M11 31a13 13 0 0 1 26 0" fill="none" stroke="#fff" stroke-opacity=".4" stroke-width="3" stroke-linecap="round"/><circle cx="11" cy="31" r="2.6" fill="#fff"/><circle cx="37" cy="31" r="2.6" fill="#fff"/><text x="24" y="30" text-anchor="middle" font-family="system-ui,Arial,sans-serif" font-weight="800" font-size="18" fill="#fff">CK</text></svg><h3 style="color:var(--pr)">CK.VPN</h3><div style="font-size:.72rem;color:var(--mu)" dir="ltr">Panel Login · v__VERSION__</div></div>
  <label>Username</label><input id="lu" value="admin" autocapitalize="none" autocorrect="off">
  <label>Password</label><input id="lp" type="password" value="admin" autocapitalize="none" onkeydown="if(event.key==='Enter')login()">
  <button id="lBtn" class="btn" style="width:100%" onclick="login()">ورود / Login</button>
  <div id="lErr" role="alert" style="color:var(--er);font-size:.8rem;line-height:1.8;margin-top:.6rem;text-align:center;white-space:pre-line"></div>
</div></div>

<div id="fpBox" class="modal hid" style="z-index:120"><div class="card" style="width:100%;max-width:380px">
  <h3 style="color:var(--wn);margin-bottom:.6rem">🔐 تغییر رمز پیش‌فرض</h3>
  <div style="font-size:.82rem;color:var(--mu);margin-bottom:.7rem;line-height:1.8">رمز پیش‌فرض (admin) امن نیست. برای ادامه یک رمز جدید انتخاب کن (حداقل ۸ کاراکتر).</div>
  <label>رمز جدید</label><input id="fp1" type="password" autocomplete="new-password" autocapitalize="none">
  <label>تکرار رمز</label><input id="fp2" type="password" autocomplete="new-password" autocapitalize="none" onkeydown="if(event.key==='Enter')saveFp()">
  <button class="btn" style="width:100%" onclick="saveFp()">ذخیره و ادامه</button>
</div></div>

<div id="lkBox" class="modal hid"><div class="card" style="width:100%;max-width:360px;text-align:center">
  <h3 id="lkTit" style="margin-bottom:.4rem"></h3>
  <div id="lkQr" style="background:#fff;border-radius:12px;padding:10px;max-width:240px;margin:.5rem auto"></div>
  <textarea id="lkLink" rows="3" dir="ltr" readonly style="font-size:.7rem;margin:.3rem 0" onclick="this.select()"></textarea>
  <div style="display:flex;gap:.35rem;justify-content:center;flex-wrap:wrap">
    <button class="btn btn-s" onclick="copyText($('lkLink').value)">📋 کپی</button>
    <button class="btn btn-s btn-e" onclick="$('lkBox').classList.add('hid')">بستن</button>
  </div>
</div></div>

<div id="subBox" class="modal hid"><div class="card" style="width:100%;max-width:360px;text-align:center">
  <h3 id="subTit" style="margin-bottom:.4rem"></h3>
  <div id="subQr" style="background:#fff;border-radius:12px;padding:10px;max-width:240px;margin:.5rem auto"></div>
  <textarea id="subLink" rows="2" dir="ltr" readonly style="font-size:.7rem;margin:.3rem 0" onclick="this.select()"></textarea>
  <div style="display:flex;gap:.35rem;justify-content:center;flex-wrap:wrap">
    <button class="btn btn-s" onclick="copyText(subUrl)">📋 لینک اشتراک (برای برنامه‌ها)</button>
    <button class="btn btn-s" onclick="copyText(subUrl+'?fmt=plain')">📋 متن ساده</button>
    <button class="btn btn-s btn-o" onclick="copyU($('subTit').innerText)">📋 مشخصات اکانت</button>
    <button class="btn btn-s btn-o" onclick="copyText(subSsh[0]||'')">📋 لینک SSH</button>
    <button class="btn btn-s btn-o" onclick="copyText(subSshB[0]||'')">📋 لینک SSH (base64)</button>
    <button class="btn btn-s btn-o hid" id="subTlsBtn" onclick="copyText(subTls)">📋 مشخصات TLS (ورود دستی)</button>
    <button class="btn btn-s btn-w" onclick="window.open(subUrl+'?fmt=html')">🔗 باز کردن صفحه</button>
    <button class="btn btn-s btn-e" onclick="$('subBox').classList.add('hid')">بستن</button>
  </div>
  <div style="font-size:.7rem;color:var(--mu);margin-top:.5rem;line-height:1.7">اگر برنامه‌ی تانل لینک را نپذیرفت، یکی از حالت‌های دیگر را امتحان کن. برنامه‌هایی که گواهی self-signed را رد می‌کنند به گواهی معتبر نیاز دارند، یا لینک اشتراک را روی HTTP ساده فعال کن (تنظیمات ← HTTPS).</div>
</div></div>

<div id="awEdit" class="modal hid"><div class="card" style="width:100%;max-width:420px">
  <h3 id="awETit" style="color:var(--pr);margin-bottom:.8rem">ویرایش اکانت AmneziaWG</h3>
  <input type="hidden" id="awEu">
  <label><bdi dir="ltr">In</bdi> — به کدام سرور وصل شود</label><select id="awEen"><option value="A">سرور ۱</option><option value="B">سرور ۲</option></select>
  <label><bdi dir="ltr">Out</bdi> — با IP کدام سرور خارج شود</label><select id="awEex"><option value="A">سرور ۱</option><option value="B">سرور ۲</option></select>
  <label>حجم (GB | 0=نامحدود)</label><input id="awEq" type="number" step="0.5" min="0">
  <label>تمدید: اعتبار از امروز (روز) — خالی/۰ = بدون تغییر</label><input id="awEd" type="number" min="0" placeholder="0">
  <div id="awEexp" style="font-size:.76rem;color:var(--mu);margin:-.2rem 0 .5rem"></div>
  <label style="display:flex;align-items:center;gap:.4rem;margin-bottom:.4rem"><input type="checkbox" id="awEnever" style="width:auto;margin:0"> بدون انقضا</label>
  <label style="display:flex;align-items:center;gap:.4rem;margin-bottom:.4rem;color:var(--wn)"><input type="checkbox" id="awErst" style="width:auto;margin:0"> صفر کردن ترافیک مصرفی</label>
  <label style="display:flex;align-items:center;gap:.4rem;margin-bottom:.8rem;color:var(--wn)"><input type="checkbox" id="awEkey" style="width:auto;margin:0"> کلید جدید برای دستگاه (کانفیگ باید دوباره وارد شود)</label>
  <div style="display:flex;gap:.5rem"><button class="btn" style="flex:1" onclick="awgSave()">ذخیره</button><button class="btn btn-e" onclick="$('awEdit').classList.add('hid')">بستن</button></div>
</div></div>

<div id="wgEdit" class="modal hid"><div class="card" style="width:100%;max-width:420px">
  <h3 id="wgETit" style="color:var(--pr);margin-bottom:.8rem">ویرایش اکانت WireGuard</h3>
  <input type="hidden" id="wgEu">
  <label><bdi dir="ltr">In</bdi> — به کدام سرور وصل شود</label><select id="wgEen"><option value="A">سرور ۱</option><option value="B">سرور ۲</option></select>
  <label><bdi dir="ltr">Out</bdi> — با IP کدام سرور خارج شود</label><select id="wgEex"><option value="A">سرور ۱</option><option value="B">سرور ۲</option></select>
  <label>حجم (GB | 0=نامحدود)</label><input id="wgEq" type="number" step="0.5" min="0">
  <label>تمدید: اعتبار از امروز (روز) — خالی/۰ = بدون تغییر</label><input id="wgEd" type="number" min="0" placeholder="0">
  <div id="wgEexp" style="font-size:.76rem;color:var(--mu);margin:-.2rem 0 .5rem"></div>
  <label style="display:flex;align-items:center;gap:.4rem;margin-bottom:.4rem"><input type="checkbox" id="wgEnever" style="width:auto;margin:0"> بدون انقضا</label>
  <label style="display:flex;align-items:center;gap:.4rem;margin-bottom:.4rem;color:var(--wn)"><input type="checkbox" id="wgErst" style="width:auto;margin:0"> صفر کردن ترافیک مصرفی</label>
  <label style="display:flex;align-items:center;gap:.4rem;margin-bottom:.8rem;color:var(--wn)"><input type="checkbox" id="wgEkey" style="width:auto;margin:0"> کلید جدید برای دستگاه (کانفیگ باید دوباره وارد شود)</label>
  <div style="display:flex;gap:.5rem"><button class="btn" style="flex:1" onclick="wguSave()">ذخیره</button><button class="btn btn-e" onclick="$('wgEdit').classList.add('hid')">بستن</button></div>
</div></div>

<div id="hyEdit" class="modal hid"><div class="card" style="width:100%;max-width:420px">
  <h3 id="hyETit" style="color:var(--pr);margin-bottom:.8rem">ویرایش اکانت Hysteria 2</h3>
  <input type="hidden" id="hyEu">
  <label><bdi dir="ltr">In</bdi> — به کدام سرور وصل شود</label><select id="hyEen"><option value="A">سرور ۱</option><option value="B">سرور ۲</option></select>
  <label><bdi dir="ltr">Out</bdi> — با IP کدام سرور خارج شود</label><select id="hyEex"><option value="A">سرور ۱</option><option value="B">سرور ۲</option></select>
  <label>حجم (GB | 0=نامحدود)</label><input id="hyEq" type="number" step="0.5" min="0">
  <label>تمدید: اعتبار از امروز (روز) — خالی/۰ = بدون تغییر</label><input id="hyEd" type="number" min="0" placeholder="0">
  <div id="hyEexp" style="font-size:.76rem;color:var(--mu);margin:-.2rem 0 .5rem"></div>
  <label style="display:flex;align-items:center;gap:.4rem;margin-bottom:.4rem"><input type="checkbox" id="hyEnever" style="width:auto;margin:0"> بدون انقضا</label>
  <label style="display:flex;align-items:center;gap:.4rem;margin-bottom:.4rem;color:var(--wn)"><input type="checkbox" id="hyErst" style="width:auto;margin:0"> صفر کردن ترافیک مصرفی</label>
  <label style="display:flex;align-items:center;gap:.4rem;margin-bottom:.8rem;color:var(--wn)"><input type="checkbox" id="hyEkey" style="width:auto;margin:0"> رمز جدید (لینک باید دوباره وارد شود)</label>
  <div style="display:flex;gap:.5rem"><button class="btn" style="flex:1" onclick="hySave()">ذخیره</button><button class="btn btn-e" onclick="$('hyEdit').classList.add('hid')">بستن</button></div>
</div></div>

<div id="mtEdit" class="modal hid"><div class="card" style="width:100%;max-width:420px">
  <h3 id="mtETit" style="color:var(--pr);margin-bottom:.8rem">ویرایش اکانت MTProto</h3>
  <input type="hidden" id="mtEu">
  <label>حجم (GB | 0=نامحدود)</label><input id="mtEq" type="number" step="0.5" min="0">
  <label>تعداد IP همزمان (۰ = نامحدود)</label><input id="mtEl" type="number" min="0" max="50">
  <label>تمدید: اعتبار از امروز (روز) — خالی/۰ = بدون تغییر</label><input id="mtEd" type="number" min="0" placeholder="0">
  <div id="mtEexp" style="font-size:.76rem;color:var(--mu);margin:-.2rem 0 .5rem"></div>
  <label style="display:flex;align-items:center;gap:.4rem;margin-bottom:.4rem"><input type="checkbox" id="mtEnever" style="width:auto;margin:0"> بدون انقضا</label>
  <label style="display:flex;align-items:center;gap:.4rem;margin-bottom:.4rem;color:var(--wn)"><input type="checkbox" id="mtErst" style="width:auto;margin:0"> صفر کردن ترافیک مصرفی</label>
  <label style="display:flex;align-items:center;gap:.4rem;margin-bottom:.8rem;color:var(--wn)"><input type="checkbox" id="mtEsec" style="width:auto;margin:0"> رمز (secret) جدید؛ لینک باید دوباره وارد شود</label>
  <div style="display:flex;gap:.5rem"><button class="btn" style="flex:1" onclick="mtpSave()">ذخیره</button><button class="btn btn-e" onclick="$('mtEdit').classList.add('hid')">بستن</button></div>
</div></div>

<div id="rlEdit" class="modal hid"><div class="card" style="width:100%;max-width:420px">
  <h3 id="rlETit" style="color:var(--pr);margin-bottom:.8rem">ویرایش اکانت Reality</h3>
  <input type="hidden" id="rlEu">
  <label><bdi dir="ltr">In</bdi> — به کدام سرور وصل شود</label><select id="rlEen"><option value="A">سرور ۱</option><option value="B">سرور ۲</option></select>
  <label><bdi dir="ltr">Out</bdi> — با IP کدام سرور خارج شود</label><select id="rlEex"><option value="A">سرور ۱</option><option value="B">سرور ۲</option></select>
  <label>حجم (GB | 0=نامحدود)</label><input id="rlEq" type="number" step="0.5" min="0">
  <label>تعداد IP همزمان (۰ = نامحدود)</label><input id="rlEl" type="number" min="0" max="50">
  <label>تمدید: اعتبار از امروز (روز) — خالی/۰ = بدون تغییر</label><input id="rlEd" type="number" min="0" placeholder="0">
  <div id="rlEexp" style="font-size:.76rem;color:var(--mu);margin:-.2rem 0 .5rem"></div>
  <label style="display:flex;align-items:center;gap:.4rem;margin-bottom:.4rem"><input type="checkbox" id="rlEnever" style="width:auto;margin:0"> بدون انقضا</label>
  <label style="display:flex;align-items:center;gap:.4rem;margin-bottom:.4rem;color:var(--wn)"><input type="checkbox" id="rlErst" style="width:auto;margin:0"> صفر کردن ترافیک مصرفی</label>
  <label style="display:flex;align-items:center;gap:.4rem;margin-bottom:.8rem;color:var(--wn)"><input type="checkbox" id="rlEid" style="width:auto;margin:0"> UUID جدید (لینک و کانفیگ باید دوباره وارد شود)</label>
  <div style="display:flex;gap:.5rem"><button class="btn" style="flex:1" onclick="rlSave()">ذخیره</button><button class="btn btn-e" onclick="$('rlEdit').classList.add('hid')">بستن</button></div>
</div></div>

<div id="snEdit" class="modal hid"><div class="card" style="width:100%;max-width:420px">
  <h3 id="snETit" style="color:var(--pr);margin-bottom:.8rem">ویرایش اکانت Snell</h3>
  <input type="hidden" id="snEu">
  <label>کلید (پورت + PSK)</label><select id="snEkey"></select>
  <label><bdi dir="ltr">In</bdi> — به کدام سرور وصل شود</label><select id="snEen"><option value="A">سرور ۱</option><option value="B">سرور ۲</option></select>
  <label><bdi dir="ltr">Out</bdi> — با IP کدام سرور خارج شود</label><select id="snEex"><option value="A">سرور ۱</option><option value="B">سرور ۲</option></select>
  <div style="display:flex;gap:.5rem">
    <div style="flex:1"><label>حجم (GB | 0=نامحدود)</label><input id="snEq" type="number" step="0.5" min="0"></div>
    <div style="flex:1"><label>تعداد IP همزمان</label><input id="snEl" type="number" min="1"></div>
  </div>
  <label>تمدید: اعتبار از امروز (روز) — خالی/۰ = بدون تغییر</label><input id="snEd" type="number" min="0" placeholder="0">
  <div id="snEexp" style="font-size:.76rem;color:var(--mu);margin:-.2rem 0 .5rem"></div>
  <label style="display:flex;align-items:center;gap:.4rem;margin-bottom:.4rem"><input type="checkbox" id="snEnever" style="width:auto;margin:0"> بدون انقضا</label>
  <label style="display:flex;align-items:center;gap:.4rem;margin-bottom:.8rem;color:var(--wn)"><input type="checkbox" id="snErst" style="width:auto;margin:0"> صفر کردن ترافیک مصرفی</label>
  <div style="display:flex;gap:.5rem"><button class="btn" style="flex:1" onclick="snellSave()">ذخیره</button><button class="btn btn-e" onclick="$('snEdit').classList.add('hid')">بستن</button></div>
</div></div>

<div id="eBox" class="modal hid"><div class="card" style="width:100%;max-width:420px">
  <h3 id="eTit" style="color:var(--pr);margin-bottom:.8rem">ویرایش کاربر</h3>
  <input type="hidden" id="eu">
  <label>رمز جدید (خالی = بدون تغییر)</label><input id="epw" autocapitalize="none">
  <div style="display:flex;gap:.5rem">
    <div style="flex:1"><label><bdi dir="ltr">In</bdi> — به کدام سرور وصل شود</label><select id="een" onchange="fillPorts()"><option value="A">سرور ۱ (این سرور)</option><option value="B">سرور ۲ (سرور تانل)</option></select></div>
    <div style="flex:1"><label><bdi dir="ltr">Out</bdi> — با IP کدام سرور خارج شود</label><select id="eex" onchange="fillPorts()"><option value="A">سرور ۱ (این سرور)</option><option value="B">سرور ۲ (سرور تانل)</option></select></div>
  </div>
  <div id="eHint" style="font-size:.78rem;color:var(--mu);margin:-.2rem 0 .3rem;line-height:1.8"></div>
  <label>نوع اتصال</label><select id="ecx" onchange="fillPorts()"><option value="both">معمولی + TLS</option><option value="normal">فقط معمولی</option><option value="tls">فقط TLS</option><option value="game">🎮 Game (پورت جدا)</option><option value="all">🎮 معمولی + TLS + Game</option></select>
  <div id="eCx" style="font-size:.76rem;color:var(--wn);margin:-.4rem 0 .5rem;line-height:1.8"></div>
  <div style="font-size:.72rem;color:var(--wn);margin:0 0 .6rem">با تغییر In/Out اتصال‌های فعال این کاربر قطع می‌شوند.</div>
  <label>پورت پیشنهادی (فقط برای نمایش/کپی)</label><select id="ept"></select>
  <div style="display:flex;gap:.5rem">
    <div style="flex:1"><label>حجم (GB | 0=نامحدود)</label><input id="eq" type="number" step="0.5" min="0"></div>
    <div style="flex:1"><label>تعداد IP همزمان</label><input id="el" type="number" min="1"></div>
  </div>
  <label>تمدید: اعتبار از امروز (روز) — خالی/۰ = بدون تغییر</label><input id="ed" type="number" min="0" placeholder="0">
  <label style="display:flex;align-items:center;gap:.4rem;margin-bottom:.8rem;color:var(--wn)"><input type="checkbox" id="erst" style="width:auto;margin:0"> صفر کردن ترافیک مصرفی</label>
  <div style="display:flex;gap:.5rem"><button class="btn" style="flex:1" onclick="saveUser(1)">ذخیره</button><button class="btn btn-e" onclick="$('eBox').classList.add('hid')">بستن</button></div>
</div></div>

<div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:.8rem;flex-wrap:wrap;gap:.5rem">
  <div style="display:flex;align-items:center;gap:.7rem"><svg width="42" height="42" viewBox="0 0 48 48" role="img" aria-label="CK.VPN"><defs><linearGradient id="lg1" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#06b6d4"/><stop offset="1" stop-color="#6366f1"/></linearGradient></defs><rect width="48" height="48" rx="12" fill="url(#lg1)"/><path d="M11 31a13 13 0 0 1 26 0" fill="none" stroke="#fff" stroke-opacity=".4" stroke-width="3" stroke-linecap="round"/><circle cx="11" cy="31" r="2.6" fill="#fff"/><circle cx="37" cy="31" r="2.6" fill="#fff"/><text x="24" y="30" text-anchor="middle" font-family="system-ui,Arial,sans-serif" font-weight="800" font-size="18" fill="#fff">CK</text></svg><div><h2 style="line-height:1.1;letter-spacing:.5px">CK.VPN <span id="ver" class="bdg ok" style="font-size:.62rem;vertical-align:middle;letter-spacing:0" dir="ltr" title="Panel version">v__VERSION__</span></h2><div style="font-size:.72rem;color:var(--mu)">SSH · Dropbear · BadVPN · Tunnel</div></div></div>
  <div>
    <button class="btn btn-s langBtn" onclick="toggleLang()" title="Language / زبان">EN</button>
    <button class="btn btn-s" onclick="load(1)">🔄</button>
    <button class="btn btn-s btn-e" onclick="localStorage.removeItem('tok');location.reload()">Logout</button>
  </div>
</div>

<div class="tab-bar">
  <button id="bTabC" class="tab-btn act" onclick="swTab('c')">➕ ساخت اکانت</button>
  <button id="bTabU" class="tab-btn" onclick="swTab('u')">👥 SSH</button>
  <button id="bTabR" class="tab-btn" onclick="swTab('r')">🔮 Reality</button>
  <button id="bTabW" class="tab-btn" onclick="swTab('w')">🛡️ AmneziaWG</button>
  <button id="bTabG" class="tab-btn" onclick="swTab('g')">🔑 WireGuard</button>
  <button id="bTabY" class="tab-btn" onclick="swTab('y')">🚀 Hysteria 2</button>
  <button id="bTabN" class="tab-btn" onclick="swTab('n')">🐚 Snell</button>
  <button id="bTabM" class="tab-btn" onclick="swTab('m')">✈️ MTProto</button>
  <button id="bTabL" class="tab-btn" onclick="swTab('l')">🔒 TLS و دامنه</button>
  <button id="bTabT" class="tab-btn" onclick="swTab('t')">🌐 تانل</button>
  <button id="bTabH" class="tab-btn" onclick="swTab('h')">📈 آمار</button>
  <button id="bTabS" class="tab-btn" onclick="swTab('s')">⚙️ تنظیمات سرور</button>
  <button id="bTabK" class="tab-btn" onclick="swTab('k')">🔗 لینک CK Client</button>
</div>

<div id="secC">
  <div class="card">
    <h3 style="margin-bottom:.7rem">➕ ساخت کاربر جدید</h3>
    <div style="display:flex;gap:.4rem;flex-wrap:wrap;align-items:center;margin-bottom:.6rem">
      <label style="margin:0">قالب:</label>
      <select id="tplSel" style="width:auto;margin:0;min-width:150px" onchange="applyTpl()"><option value="">— بدون قالب —</option></select>
      <button class="btn btn-s btn-o" onclick="saveTpl()">💾 ذخیره فرم به‌عنوان قالب</button>
      <button class="btn btn-s btn-e" onclick="delTpl()">🗑️</button>
    </div>
    <div class="fsec">
      <div class="fsec-t">۱ · پروتکل‌ها <span class="fsec-s">هر چندتا که می‌خواهی تیک بزن؛ با یک بار ساخت، همه با همین نام ساخته می‌شوند</span></div>
      <div id="ntp" class="pchips"><label class="pchip"><input type="checkbox" data-p="ssh" checked onchange="ntypeSw()"><span>SSH</span></label><label class="pchip"><input type="checkbox" data-p="rl"  onchange="ntypeSw()"><span>🔮 VLESS Reality</span></label><label class="pchip"><input type="checkbox" data-p="awg"  onchange="ntypeSw()"><span>🛡️ AmneziaWG</span></label><label class="pchip"><input type="checkbox" data-p="wgu"  onchange="ntypeSw()"><span>🔑 WireGuard</span></label><label class="pchip"><input type="checkbox" data-p="hy2"  onchange="ntypeSw()"><span>🚀 Hysteria 2</span></label><label class="pchip"><input type="checkbox" data-p="snell"  onchange="ntypeSw()"><span>🐚 Snell</span></label><label class="pchip"><input type="checkbox" data-p="mtp"  onchange="ntypeSw()"><span>✈️ MTProto تلگرام</span></label></div>
    </div>
    <div class="fsec">
      <div class="fsec-t">۲ · مشخصات اکانت</div>
      <div class="row">
        <div><label>نام کاربری (انگلیسی)</label><input id="nu" placeholder="user1" autocapitalize="none"></div>
        <div><label>رمز عبور</label><input id="npw" placeholder="123456" autocapitalize="none"></div>
        <div id="nkeyBox" class="hid"><label>کلید Snell</label><select id="nkey"></select></div>
      </div>
    </div>
    <div class="fsec">
      <div class="fsec-t">۳ · مسیر و اتصال</div>
      <div class="row">
        <div><label><bdi dir="ltr">In</bdi> — به کدام سرور وصل شود</label><select id="nen" onchange="fillPorts()"><option value="A">سرور ۱ (این سرور)</option><option value="B">سرور ۲ (سرور تانل)</option></select></div>
        <div><label><bdi dir="ltr">Out</bdi> — با IP کدام سرور خارج شود</label><select id="nex" onchange="fillPorts()"><option value="A">سرور ۱ (این سرور)</option><option value="B">سرور ۲ (سرور تانل)</option></select></div>
        <div><label>نوع اتصال</label><select id="ncx" onchange="fillPorts()"><option value="both">معمولی + TLS</option><option value="normal">فقط معمولی</option><option value="tls">فقط TLS</option><option value="game">🎮 Game (پورت جدا)</option><option value="all">🎮 معمولی + TLS + Game</option></select></div>
        <div><label>پورت پیشنهادی</label><select id="npt"></select></div>
      </div>
    </div>
    <div class="fsec">
      <div class="fsec-t">۴ · حجم و اعتبار</div>
      <div class="row">
        <div><label>حجم (GB | ۰ = نامحدود)</label><input id="nq" type="number" step="0.5" value="0" min="0"></div>
        <div><label>روز اعتبار</label><input id="nd" type="number" value="30" min="1"></div>
        <div><label>تعداد IP همزمان</label><input id="nl" type="number" value="1" min="1"></div>
      </div>
    </div>
    <div id="nHint" style="font-size:.8rem;color:var(--mu);margin:.2rem 0 .3rem;line-height:1.8"></div>
    <div id="nCx" style="font-size:.78rem;color:var(--wn);margin:0 0 .7rem;line-height:1.8"></div>
    <button class="btn" onclick="saveUser(0)">ایجاد اکانت</button>
  </div>

  <div class="card">
    <h3 style="margin-bottom:.7rem">📦 ساخت دسته‌ای اکانت</h3>
    <div class="fsec">
      <div class="fsec-t">۱ · نام‌گذاری <span class="fsec-s">اکانت‌ها به شکل «پیشوند + شماره» ساخته می‌شوند، مثلاً cust1، cust2، …</span></div>
      <div class="row">
        <div><label>پیشوند نام</label><input id="bu_pf" placeholder="cust" autocapitalize="none"></div>
        <div><label>تعداد (۱ تا ۲۰۰)</label><input id="bu_n" type="number" value="10" min="1" max="200"></div>
        <div><label>شروع شماره</label><input id="bu_s" type="number" value="1" min="0"></div>
        <div><label>رمز (خالی = تصادفی برای هر اکانت)</label><input id="bu_pw" autocapitalize="none"></div>
      </div>
    </div>
    <div class="fsec">
      <div class="fsec-t">۲ · مسیر و اتصال</div>
      <div class="row">
        <div><label><bdi dir="ltr">In</bdi> — به کدام سرور وصل شود</label><select id="bu_en"><option value="A">سرور ۱</option><option value="B">سرور ۲</option></select></div>
        <div><label><bdi dir="ltr">Out</bdi> — با IP کدام سرور خارج شود</label><select id="bu_ex"><option value="A">سرور ۱</option><option value="B">سرور ۲</option></select></div>
        <div><label>نوع اتصال</label><select id="bu_cx"><option value="both">معمولی + TLS</option><option value="normal">فقط معمولی</option><option value="tls">فقط TLS</option><option value="game">🎮 Game (پورت جدا)</option><option value="all">🎮 معمولی + TLS + Game</option></select></div>
      </div>
    </div>
    <div class="fsec">
      <div class="fsec-t">۳ · حجم و اعتبار</div>
      <div class="row">
        <div><label>حجم (GB | ۰ = نامحدود)</label><input id="bu_q" type="number" value="0" min="0" step="0.5"></div>
        <div><label>روز اعتبار</label><input id="bu_d" type="number" value="30" min="1"></div>
        <div><label>تعداد IP همزمان</label><input id="bu_l" type="number" value="1" min="1"></div>
      </div>
    </div>
    <button class="btn" onclick="doBulk()">ایجاد اکانت‌ها</button>
    <div id="bkRes" style="margin-top:.7rem"></div>
  </div>

</div>

<div id="secU" class="hid">
  <div class="card" style="border-color:var(--pr);font-size:.88rem"><strong>🔌 پورت‌های فعال: </strong><span id="pBan">--</span></div>
  <div class="g4">
    <div class="card"><label>آنلاین / کل کاربران</label><h2 id="stU">0 / 0</h2></div>
    <div class="card"><label>Dropbear</label><div id="stDb" style="margin-top:.3rem">--</div></div>
    <div class="card"><label>BadVPN</label><div id="stBv" style="margin-top:.3rem">--</div></div>
    <div class="card"><label>تانل / Dropbear تانل</label><div id="stTn" style="margin-top:.3rem">--</div></div>
    <div class="card"><label>BBR / منابع</label><div id="stBbr" style="margin-top:.2rem">--</div><div id="stRes" style="font-size:.78rem;color:var(--mu);margin-top:.2rem">--</div></div>
  </div>

  <div class="card" style="overflow-x:auto">
    <h3>📋 لیست کاربران</h3>
    <table>
      <thead><tr><th>User / Pass</th><th dir="ltr">In → Out</th><th>Port</th><th>Online / Limit</th><th>Traffic</th><th>Expires</th><th>Status</th><th>Actions</th></tr></thead>
      <tbody id="tb"></tbody>
    </table>
  </div>
</div>

<div id="secT" class="hid">
  <div class="g2">
    <div class="card">
      <h3 style="margin-bottom:.7rem;color:var(--pr)">🌐 وضعیت تانل</h3>
      <div id="tnStat" style="margin-bottom:.7rem">--</div>
      <div id="tnInfo" style="font-size:.85rem;line-height:1.9"></div>
      <div id="tnBtns" class="hid" style="display:flex;gap:.4rem;flex-wrap:wrap;margin-top:.8rem">
        <button class="btn btn-s btn-o" onclick="tunTest()">🔍 تست خروجی</button>
        <button class="btn btn-s btn-w" onclick="tunRestart()">🔄 ری‌استارت تانل</button>
        <button class="btn btn-s btn-o" onclick="tunExitUpdate()">⬆️ به‌روزرسانی سرور مقصد</button>
        <button class="btn btn-s btn-e" onclick="tunRemove()">🗑️ حذف تانل</button>
      </div>
    </div>
    <div class="card">
      <h3 style="margin-bottom:.7rem;color:var(--pr)">🚀 نصب و اتصال تانل (یک کلیک)</h3>
      <label>IP یا دامنه‌ی سرور جدید (خروجی)</label><input id="tnH" placeholder="1.2.3.4" autocapitalize="none" autocorrect="off">
      <div style="display:flex;gap:.5rem">
        <div style="flex:1"><label>پورت SSH</label><input id="tnP" type="number" value="22"></div>
        <div style="flex:1"><label>کاربر (باید root باشد)</label><input id="tnU" value="root" autocapitalize="none"></div>
      </div>
      <label>رمز SSH سرور جدید</label><input id="tnW" type="password" autocomplete="off" autocapitalize="none">
      <label>نوع تانل</label><select id="tnMode" onchange="tnModeUi()"><option value="wg">WireGuard — سریع (UDP، پیشنهادی)</option><option value="ssh">SSH — سازگار (TCP، کندتر)</option></select>
      <div id="tnModeNote" style="font-size:.76rem;color:var(--mu);line-height:1.8;margin:-.3rem 0 .7rem"></div>
      <button id="tnGo" class="btn" style="width:100%" onclick="tunSetup()">⚡ نصب و برقراری تانل</button>
      <div data-th="tnNote" style="font-size:.75rem;color:var(--mu);margin-top:.6rem;line-height:1.7">رمز فقط برای نصب کلید SSH استفاده می‌شود و ذخیره نمی‌شود؛ بعد از آن ارتباط با کلید است.<br>
      ⚠️ اگر نمی‌خواهی رمز سرور را در صفحه‌ی وب تایپ کنی، در ترمینال همین سرور بزن:<br><code dir="ltr">sshplus-tunnel-setup IP_SERVER [PORT] [USER]</code></div>
    </div>
  </div>
  <div class="card hid" id="tnBiBox">
    <h3 style="margin-bottom:.6rem;color:var(--pr)">↔️ مسیر دوطرفه (همیشه فعال)</h3>
    <div id="tnBi" style="font-size:.85rem;line-height:1.9"></div>
    <div style="font-size:.78rem;color:var(--mu);margin-top:.5rem;line-height:1.8" data-th="biNote">موقع ساخت اکانت، ادمین دو انتخاب <bdi dir="ltr"><b>In</b></bdi> و <bdi dir="ltr"><b>Out</b></bdi> دارد: <bdi dir="ltr"><b>In</b></bdi> یعنی کاربر به IP کدام سرور وصل شود و <bdi dir="ltr"><b>Out</b></bdi> یعنی با IP کدام سرور به اینترنت برسد. هر چهار ترکیب (<span dir="ltr">1→1</span>، <span dir="ltr">1→2</span>، <span dir="ltr">2→1</span>، <span dir="ltr">2→2</span>) فعال است و UDPGW (بازی/تماس) روی همه‌ی آن‌ها کار می‌کند. نیازی به تنظیم مود جداگانه نیست.</div>
  </div>
  <div class="card hid" id="tnPortBox">
    <h3 style="margin-bottom:.6rem;color:var(--pr)">🔌 هماهنگی پورت‌ها و فایروال دو سرور</h3>
    <div id="tnPorts" style="overflow-x:auto"></div>
    <button class="btn btn-s" style="margin-top:.7rem" onclick="tunPorts()">🔍 بررسی و رفع تداخل + به‌روزرسانی فایروال هر دو سرور</button>
    <div style="font-size:.75rem;color:var(--mu);margin-top:.5rem;line-height:1.8">اگر پورت Dropbear این سرور را برنامه‌ی دیگری گرفته باشد، خودکار با پورت آزاد عوض می‌شود. اگر پورتی روی سرور ۲ مشغول باشد، با شماره‌ی دیگری روی سرور ۲ منتشر می‌شود (پورت‌های این سرور و کانفیگ کلاینت‌های فعلی تغییر نمی‌کنند). فایروال (ufw یا firewalld) هر دو سرور برای پورت‌ها باز می‌شود. همین بررسی خودکار هم با هر راه‌اندازی پنل، نصب تانل و تغییر پورت انجام می‌شود.</div>
  </div>
  <div class="card" id="tnLogBox">
    <h3 style="margin-bottom:.6rem">📜 مراحل نصب</h3>
    <div id="tnLog" style="font-size:.85rem;line-height:1.9;color:var(--mu)">هنوز نصبی انجام نشده.</div>
  </div>
  <div class="card" style="font-size:.82rem;line-height:1.9;color:var(--mu)">
    <h3 style="margin-bottom:.5rem;color:var(--tx)">ℹ️ نحوه‌ی کار</h3>
    <div data-th="how">    <bdi dir="ltr"><b>In</b></bdi> یعنی سروری که کاربر به IP آن وصل می‌شود و <bdi dir="ltr"><b>Out</b></bdi> یعنی سروری که IP آن در اینترنت دیده می‌شود. «سرور ۱» همین سرور است و «سرور ۲» سرور تانل.<br>
    ۱) وقتی <bdi dir="ltr"><b>Out</b></bdi> روی «سرور ۲» باشد، ترافیک از داخل تانل می‌گذرد. این اکانت روی پورت‌های <b>SSH (OpenSSH)</b> و <b>Dropbear تانل</b> کار می‌کند؛ پورت‌های Dropbear معمولی فقط برای اکانت‌هایی‌اند که <bdi dir="ltr"><b>Out</b></bdi> آن‌ها «سرور ۱» است. پورت‌ها در تب تنظیمات قابل تغییرند.<br>
    ۲) وقتی <bdi dir="ltr"><b>In</b></bdi> روی «سرور ۲» باشد، پورت‌های این سرور روی سرور ۲ باز می‌شوند و از داخل تانل به این سرور فوروارد می‌شوند. پورت ۲۲ و هر پورتی که سرور ۲ خودش رویش گوش می‌دهد هرگز دست نمی‌خورد؛ پس دسترسی ادمین به هر دو سرور و به پنل همیشه باز می‌ماند. فایروال سرور ۲ باید این پورت‌ها را باز کند و IP واقعی کاربر روی این سرور دیده نمی‌شود.<br>
    ۳) اگر تانل قطع شود، هر مسیری که از تانل می‌گذرد <b>بسته</b> می‌شود (به‌جای نشت از IP مستقیم). برقراری مجدد خودکار است.<br>
    ۴) UDPGW (بازی/تماس) روی هر چهار ترکیب کار می‌کند. وقتی <bdi dir="ltr"><b>Out</b></bdi> روی «سرور ۲» باشد از تانل می‌گذرد. کلاینت همان <span dir="ltr">127.0.0.1:7300</span> را استفاده می‌کند.<br>
    ۵) تانل روی SSH (TCP) است؛ برای سرعت بهتر BBR را روی هر دو سرور روشن نگه دار.</div>
  </div>
</div>

<div id="secL" class="hid">
  <div class="g2">
    <div class="card">
      <h3 style="margin-bottom:.7rem;color:var(--pr)">🔒 SSH روی TLS</h3>
      <div id="tlsStat" style="margin-bottom:.6rem">--</div>
      <label style="display:flex;gap:.5rem;align-items:center;color:var(--tx);margin-bottom:.7rem"><input type="checkbox" id="tlsOn" style="width:auto;margin:0" onchange="tlsToggle()"><b>فعال‌سازی SSH روی TLS</b></label>
      <div class="row">
        <div><label>پورت(های) TLS اکانت‌های معمولی (با کاما جدا کن)</label><input id="tlsP1" dir="ltr" placeholder="443"></div>
        <div><label>پورت(های) TLS اکانت‌های تانل</label><input id="tlsP2" dir="ltr" placeholder="8843"></div>
      </div>
      <div class="row"><div><label>حداکثر اتصال هم‌زمان از هر IP روی پورت‌های TLS (۰ = بدون محدودیت)</label><input id="tlsPerIp" type="number" min="0" max="10000" dir="ltr" placeholder="100"></div></div>
      <button class="btn btn-s" onclick="tlsPorts()">💾 ذخیره‌ی پورت‌ها</button>
      <div style="font-size:.76rem;color:var(--mu);line-height:1.9;margin-top:.8rem" data-th="tlsNote">SSH داخل یک اتصال TLS قرار می‌گیرد؛ برای برنامه‌ها یا شبکه‌هایی که اتصال TLS/SNI می‌خواهند.<br>• اکانت «فقط معمولی» روی پورت TLS وارد نمی‌شود و اکانت «فقط TLS» روی پورت‌های Dropbear معمولی وارد نمی‌شود.<br>• روی پورت‌های OpenSSH (مثل 22) هم اکانت «فقط TLS» وارد نمی‌شود؛ اکانت‌های «معمولی» و «هر دو» وارد می‌شوند.<br>• اکانت‌های تانل پورت TLS جداگانه دارند (از مسیر تانل خارج می‌شوند).<br>• فرمت لینک <span dir="ltr">ssh://</span> برای TLS استاندارد نیست؛ اگر برنامه‌ات نپذیرفت آدرس، پورت و SNI را دستی وارد کن.</div>
    </div>
    <div class="card">
      <h3 style="margin-bottom:.7rem;color:var(--pr)">📜 گواهی فعلی</h3>
      <div id="tlsCert" style="font-size:.85rem;line-height:1.9;margin-bottom:.6rem"></div>
      <div style="display:flex;gap:.4rem;flex-wrap:wrap">
        <button class="btn btn-s btn-o" id="tlsRenewBtn" onclick="tlsRenew()">🔄 تمدید گواهی</button>
        <button class="btn btn-s btn-w" onclick="tlsSelf()">↩️ بازگشت به گواهی self-signed</button>
      </div>
      <div style="font-size:.76rem;color:var(--mu);line-height:1.9;margin-top:.8rem" data-th="tlsShared">همین گواهی و دامنه برای HTTPS خودِ پنل هم استفاده می‌شود؛ جای دیگری چیزی لازم نیست تنظیم شود.</div>
    </div>
  </div>

  <div class="card">
    <h3 style="margin-bottom:.7rem;color:var(--pr)">🌍 دامنه و گواهی (یک‌کلیک)</h3>
    <div class="row">
      <div><label>منبع دامنه</label><select id="tlsSrc" onchange="tlsSrcUi()"><option value="free">دامنه‌ی رایگان (خودکار)</option><option value="own">دامنه‌ی خودم را دارم</option></select></div>
      <div><label>ایمیل (اختیاری؛ برای هشدار انقضا از Let's Encrypt)</label><input id="tlsMail" dir="ltr" autocapitalize="none" placeholder="you@example.com"></div>
    </div>
    <div id="tlsFree">
      <div class="row">
        <div><label>سرویس دامنه‌ی رایگان</label><select id="tlsProv" onchange="tlsSrcUi()"><option value="sslip">sslip.io — بدون ثبت‌نام</option><option value="nip">nip.io — بدون ثبت‌نام</option><option value="duckdns">DuckDNS — زیردامنه‌ی ثابت (حساب رایگان لازم است)</option><option value="custom">سرویس wildcard-DNS دیگر (خودت وارد کن)</option></select></div>
        <div id="tlsDuckN"><label>نام زیردامنه در DuckDNS</label><input id="tlsDuckName" dir="ltr" autocapitalize="none" placeholder="myvpn"></div>
        <div id="tlsDuckT"><label>توکن DuckDNS <span id="tlsDuckSet" style="color:var(--ok)"></span></label><input id="tlsDuckTok" type="password" dir="ltr" autocomplete="off" autocapitalize="none"></div>
        <div id="tlsSufB"><label>پسوند سرویس (مثلاً sslip.io)</label><input id="tlsSuf" dir="ltr" autocapitalize="none" placeholder="sslip.io"></div>
      </div>
    </div>
    <div id="tlsOwnB" class="hid"><label>دامنه‌ی شما</label><input id="tlsDom" dir="ltr" autocapitalize="none" placeholder="vpn.example.com"></div>
    <div id="tlsProvNote" style="font-size:.78rem;color:var(--mu);line-height:1.9;margin:.1rem 0 .8rem"></div>
    <label style="display:flex;gap:.4rem;align-items:flex-start;color:var(--tx);margin:.2rem 0 .7rem"><input type="checkbox" id="tlsStaging" style="width:auto;margin:.2rem 0 0" onchange="tlsStagingSave()"><span>حالت آزمایشی Let's Encrypt (staging): برای امتحان کردن مراحل بدون مصرف سقف؛ گواهی آن معتبر نیست</span></label>
    <button class="btn" id="tlsGo" onclick="tlsGo()">⚡ دریافت دامنه و گواهی</button>
    <div id="tlsLog" style="margin-top:.8rem;font-size:.85rem;line-height:1.9"></div>
  </div>

  <details class="card">
    <summary style="cursor:pointer;color:var(--pr);font-weight:700">⬆️ آپلود گواهی دلخواه (PEM)</summary>
    <label style="display:block;margin-top:.7rem">دامنه‌ی این گواهی (برای لینک‌ها و SNI)</label><input id="tlsUpDom" dir="ltr" autocapitalize="none" placeholder="vpn.example.com">
    <label>گواهی (fullchain، فرمت PEM)</label><textarea id="certPem" rows="3" dir="ltr" placeholder="-----BEGIN CERTIFICATE-----"></textarea>
    <label>کلید خصوصی (PEM)</label><textarea id="certKey" rows="3" dir="ltr" placeholder="-----BEGIN PRIVATE KEY-----"></textarea>
    <button class="btn btn-s" onclick="saveCert()">آپلود گواهی</button>
  </details>
</div>

<div id="secH" class="hid">
  <div class="card"><h3 style="margin-bottom:.5rem;color:var(--pr)">🛰️ مانیتور شبکه</h3>
    <div id="nmSvc" style="margin-bottom:.6rem"></div>
    <div style="font-size:.76rem;color:var(--mu);line-height:1.9;margin-bottom:.6rem">پینگ از همین سرور به هدف‌ها (هر دقیقه ۱۰ بسته). این مسیر «سرور تا هدف» را می‌سنجد و مسیر گوشی تا سرور را نشان نمی‌دهد؛ برای آن جدول نشست‌ها در پایین (RTT از TCP همین سرور) را ببین. جیتر = میانگین اختلاف پاسخ‌های پشت‌سرهم.</div>
    <label style="display:flex;gap:.4rem;align-items:flex-start;color:var(--tx);margin-bottom:.4rem"><input type="checkbox" id="nmOn" style="width:auto;margin:.2rem 0 0" onchange="saveNet()"><span>فعال‌سازی پایش پینگ</span></label>
    <div style="display:flex;gap:.4rem;flex-wrap:wrap;align-items:flex-end;margin-bottom:.6rem"><div style="flex:1;min-width:200px"><label>هدف‌ها (حداکثر ۳، با ویرگول)</label><input id="nmTg" dir="ltr" autocapitalize="none" placeholder="1.1.1.1, 8.8.8.8"></div><button class="btn btn-s" onclick="saveNet()">ذخیره</button></div>
    <div id="nmSum" style="font-size:.8rem;line-height:1.9;margin-bottom:.4rem"></div>
    <canvas id="cNm" style="width:100%;display:block"></canvas>
    <div style="font-size:.72rem;color:var(--mu);margin:.2rem 0 .6rem">میانگین RTT به میلی‌ثانیه (۱۲ ساعت گذشته)؛ هر خط یک هدف</div>
    <canvas id="cNmL" style="width:100%;display:block"></canvas>
    <div style="font-size:.72rem;color:var(--mu);margin:.2rem 0 .8rem">پکت‌لاس به درصد</div>
    <b style="font-size:.85rem">نشست‌های متصل (RTT از TCP همین سرور)</b>
    <div id="nmSessSum" style="font-size:.76rem;color:var(--mu);margin:.3rem 0"></div>
    <div style="overflow-x:auto"><table class="t" id="nmSess" style="font-size:.76rem"></table></div>
    <b style="font-size:.85rem;display:block;margin-top:1rem">جریان‌های UDP خروجی (UDPGW، زنده)</b>
    <div style="font-size:.76rem;color:var(--mu);line-height:1.8;margin:.3rem 0">وقتی بازی را باز می‌کنی اینجا می‌بینی بازی UDP می‌فرستد یا نه و سرور بازی جواب می‌دهد یا نه. اگر بازی پینگ نشان نمی‌دهد: «بدون جواب» یعنی بسته رفته ولی جوابی برنگشته؛ نبودن جریان یعنی بازی اصلاً UDP از UDPGW نمی‌فرستد (مثلاً UDPGW در کلاینت خاموش است یا بازی پینگ را با ICMP می‌سنجد که از SSH عبور نمی‌کند).</div>
    <div id="udpSum" style="font-size:.8rem;margin-bottom:.3rem"></div>
    <div style="overflow-x:auto"><table class="t" id="udpTbl" style="font-size:.76rem"></table></div>
    <div style="border-top:1px solid var(--bd);margin-top:.9rem;padding-top:.8rem">
      <b style="font-size:.85rem;display:block;margin-bottom:.3rem">ثبت ترافیک UDP (برای وقتی جدول بالا کار نمی‌کند)</b>
      <div style="font-size:.76rem;color:var(--mu);line-height:1.8;margin-bottom:.5rem">دکمه را بزن و در همین ۸ ثانیه در بازی وارد لابی یا مچ شو. برای هر مقصد می‌شمارد چند بسته رفت و چند بسته برگشت؛ فقط سرآیند بسته‌ها خوانده می‌شود، نه محتوا. DNS جدا شمرده می‌شود.</div>
      <button id="capBtn" class="btn btn-s" onclick="captureUdp()">ثبت ۸ ثانیه ترافیک UDP</button>
      <div id="capSum" style="font-size:.8rem;line-height:1.9;margin:.5rem 0 .3rem"></div>
      <div style="overflow-x:auto"><table class="t" id="capTbl" style="font-size:.76rem"></table></div>
    </div>
  </div>
  <div class="card"><h3 style="margin-bottom:.4rem;color:var(--pr)">🌐 وضعیت تانل (۲۴ ساعت گذشته)</h3>
    <div id="hTunSum" style="font-size:.82rem;color:var(--mu);margin-bottom:.4rem"></div><canvas id="cTun" style="width:100%;display:block"></canvas>
    <div style="font-size:.72rem;color:var(--mu);margin-top:.3rem">خط آبی: تأخیر (ms) · نوار قرمز: تانل قطع بوده</div></div>
  <div class="card"><h3 style="margin-bottom:.4rem;color:var(--pr)">🖥️ بار سرور (۲۴ ساعت)</h3><canvas id="cLoad" style="width:100%;display:block"></canvas>
    <div style="font-size:.72rem;color:var(--mu);margin-top:.3rem">آبی: CPU · نارنجی: RAM</div></div>
  <div class="card"><h3 style="margin-bottom:.4rem;color:var(--pr)">📊 مصرف روزانه‌ی کل (۱۴ روز)</h3><canvas id="cDay" style="width:100%;display:block"></canvas></div>
  <div class="card" style="overflow-x:auto"><h3 style="margin-bottom:.4rem;color:var(--pr)">🏆 پرمصرف‌ترین کاربران (۷ روز)</h3><div id="hTop"></div></div>
</div>

<div id="secN" class="hid">
  <div class="card" id="snellCard">
    <h3 style="margin-bottom:.6rem;color:var(--pr)">🐚 Snell (پروتکل Surge)</h3>
    <div style="font-size:.78rem;color:var(--mu);line-height:1.9;margin-bottom:.6rem">یک پراکسی جدا از SSH با یک کلید مشترک (PSK) برای همه. حساب جدا، حجم و تاریخ انقضا برای هر کاربر ندارد. کلاینت لازم دارد: Surge، Shadowrocket، Stash یا Loon (Amnezia/HTTP Injector با آن کار نمی‌کنند). فایل snell-server بسته‌متن است و موقع نصب از سرور خود Surge دانلود می‌شود. به SSH و Dropbear دست نمی‌زند.</div>
    <div id="snellStatus" style="font-size:.8rem;line-height:1.9;margin-bottom:.5rem"></div>
    <div id="snellBins" style="font-size:.78rem;line-height:1.9;direction:ltr;text-align:left;margin-bottom:.4rem"></div>
    <div id="snellJob" style="font-size:.74rem;line-height:1.8;direction:ltr;text-align:left;margin-bottom:.5rem"></div>
    <div style="display:flex;gap:.4rem;flex-wrap:wrap;margin-bottom:.6rem">
      <select id="snellVer" style="width:6.5rem" onchange="snellRelSw()"><option value="all">همه (v1–v5 کنار هم)</option><option value="1">v1 (open-snell)</option><option value="2">v2 (open-snell)</option><option value="3">v3 (open-snell)</option><option value="4">v4</option><option value="5" selected>v5</option><option value="6">v6 (official 6.0.0)</option></select>
      <input id="snellRel" class="hid" style="width:7rem" placeholder="v3.0.1">
      <button class="btn btn-s" id="snellInst" onclick="snellInstall()">نصب Snell</button>
      <input id="snellPort" type="number" min="1024" max="65535" style="width:6rem" placeholder="TCP port">
      <select id="snellObfs" style="width:5.5rem"><option value="off">obfs off</option><option value="http">http</option><option value="tls">tls</option></select>
      <button class="btn btn-s" id="snellTog" onclick="snellToggle()">فعال‌سازی</button>
    </div>
    <pre id="snellLine" style="display:none;direction:ltr;text-align:left;font-size:.72rem;white-space:pre-wrap;word-break:break-all;user-select:all"></pre>
    <div style="border-top:1px solid var(--bd);padding-top:.6rem;margin-top:.4rem">
      <b style="font-size:.85rem">کلیدها (پورت + PSK)</b>
      <div style="font-size:.74rem;color:var(--mu);line-height:1.8;margin:.3rem 0">هر کلید یک پورت و یک PSK جدا دارد و فقط به یک اکانت داده می‌شود (Snell کاربر ندارد؛ حجم و زمان هر اکانت از همین کلید شمرده می‌شود). اول کلید بساز، بعد هنگام ساخت کاربر یکی از کلیدهای آزاد را انتخاب کن.</div>
      <div style="display:flex;gap:.4rem;flex-wrap:wrap;margin-bottom:.4rem">
        <input id="skPort" type="number" min="1024" max="65535" style="width:6.5rem" placeholder="Port (auto)">
        <select id="skObfs" style="width:5.5rem" onchange="skVerSw()"><option value="off">obfs off</option><option value="http">http</option><option value="tls">tls</option></select>
        <select id="skMode" style="width:6.5rem" class="hid" title="v6 mode"><option value="default">mode default</option><option value="unshaped">mode unshaped</option></select>
        <select id="skVer" style="width:6.5rem" onchange="skVerSw()"><option value="1">v1 (open-snell)</option><option value="2">v2 (open-snell)</option><option value="3">v3 (open-snell)</option><option value="4">v4</option><option value="5" selected>v5</option><option value="6">v6 (official 6.0.0)</option></select>
        <input id="skCount" type="number" min="1" max="20" value="1" style="width:4rem" title="count">
        <button class="btn btn-s" onclick="snellKeyAdd()">ساخت کلید</button>
      </div>
      <div id="skWarn" style="font-size:.74rem;color:var(--wn);line-height:1.8;margin-bottom:.4rem"></div>
      <div id="snellKeys" style="font-size:.78rem"></div>
    </div>
    <div style="display:flex;gap:.4rem;flex-wrap:wrap;align-items:center;font-size:.76rem;margin-top:.4rem"><span>دانلود فایل:</span>
      <select id="snFmt" style="width:auto"><option value="clash">Clash / Mihomo (.yaml)</option><option value="stash">Stash (.yaml)</option><option value="surge">Surge / Shadowrocket (.conf)</option><option value="loon">Loon</option><option value="line">Surge line (.txt)</option><option value="text">Plain details (.txt)</option><option value="json">JSON</option></select>
      <select id="snFver" style="width:auto"><option value="">version = key</option><option value="1">version 1</option><option value="2">version 2</option><option value="3">version 3</option><option value="4">version 4</option><option value="5">version 5</option><option value="6">version 6</option></select></div>
    <pre id="snellCapOut" style="display:none;direction:ltr;text-align:left;font-size:.72rem;white-space:pre-wrap;word-break:break-all;margin:.4rem 0"></pre>
    <div id="snellAccts" style="margin:.6rem 0;overflow-x:auto"></div>
    <a href="#" id="snellRegen" style="display:none;font-size:.74rem" onclick="snellRegen();return false">کلید جدید (PSK)</a>
  </div>
</div>

<div id="secW" class="hid">
  <div class="card" id="awgCard">
    <h3 style="margin-bottom:.6rem;color:var(--pr)">🛡️ AmneziaWG 3.1 (VPN کامل روی UDP)</h3>
    <div style="font-size:.78rem;color:var(--mu);line-height:1.9;margin-bottom:.6rem">WireGuard با ترافیک مبهم‌شده. همهٔ ترافیک گوشی (UDP، پینگ بازی و ICMP) را می‌برد. هر اکانت یک کلید و یک آدرس خودش را دارد و حجم و تاریخ انقضایش شمرده می‌شود؛ هر کلید فقط برای یک دستگاه است (برای دستگاه دوم یک اکانت دیگر بساز). کلاینت باید AmneziaWG با پشتیبانی همین نسخه باشد (۳.۱ یا ۲.۰). نصب فقط با فشردن دکمه انجام می‌شود و به SSH، Dropbear و Snell دست نمی‌زند.</div>
    <div id="awgPre" style="border:1px solid var(--wn);border-radius:10px;padding:.7rem;margin-bottom:.7rem;font-size:.78rem;line-height:1.9">
      <b style="color:var(--wn);display:block">⚠️ پیش‌نیاز مهم: کرنل ۶.۷ یا بالاتر (برای پروفایل ۳.۱)</b>
      <div>نسخهٔ کرنل لازم: ۶.۷ یا بالاتر. با دستور uname -r نسخهٔ فعلی کرنل سرور را ببین (مثلاً 5.15.0-204-generic یعنی کرنل ۵.۱۵ و کافی نیست).</div>
      <div>نسخه‌هایی که از اوبونتو می‌گیری (از حافظه؛ قبل از نصب با apt-cache policy ببین): اوبونتو ۲۲.۰۴ با بستهٔ HWE معمولاً کرنل ۶.۸؛ اوبونتو ۲۴.۰۴ کرنل پیش‌فرضش ۶.۸ است و نیازی به ارتقا ندارد؛ اوبونتو ۲۰.۰۴ بالاتر از ۵.۱۵ ندارد (پروفایل ۲.۰ را بگیر).</div>
      <div>اگر کرنل کمتر است، یا کرنل را دستی ارتقا بده و سرور را خودت و آگاهانه ری‌استارت کن (پنل هرگز ری‌استارت نمی‌کند)، یا پروفایل ۲.۰ را انتخاب کن. ری‌استارت، SSH و Dropbear و Snell و پنل را ۱ تا ۳ دقیقه قطع می‌کند؛ قبلش به کنسول پنل هاست دسترسی داشته باش (کرنل قبلی در GRUB می‌ماند و راه برگشت است).</div>
      <div>دستورهای نصب کرنل برای اوبونتو ۲۲.۰۴ (به ترتیب):</div>
      <pre style="direction:ltr;text-align:left;user-select:all;white-space:pre-wrap;margin:.4rem 0;font-size:.72rem">uname -r; lsb_release -rs; apt-cache policy linux-generic-hwe-22.04 | head -3
apt-get update &amp;&amp; apt-get install -y linux-generic-hwe-22.04 linux-headers-generic-hwe-22.04
NEW=$(ls /boot/vmlinuz-* | sed 's#/boot/vmlinuz-##' | sort -V | tail -1); echo "newest kernel: $NEW"; dkms autoinstall -k "$NEW"; dkms status | grep -i amnezia
reboot
uname -r; modinfo amneziawg | head -3</pre>
      <div>بعد از ری‌استارت: uname -r باید ۶.۷ یا بالاتر باشد؛ سپس همین تب، پروفایل ۳.۱، «فعال‌سازی». دستور dkms status قبل از ری‌استارت باید ماژول amneziawg را برای کرنل جدید نشان بدهد؛ اگر نشان نداد ری‌استارت نکن.</div>
    </div>
    <div id="awgStatus" style="font-size:.8rem;line-height:1.9;margin-bottom:.5rem"></div>
    <div id="awgJob" style="font-size:.74rem;line-height:1.8;direction:ltr;text-align:left;margin-bottom:.5rem"></div>
    <div style="display:flex;gap:.4rem;flex-wrap:wrap;margin-bottom:.5rem">
      <button class="btn btn-s" id="awgInst" onclick="awgInstall()">نصب AmneziaWG</button>
      <button class="btn btn-s btn-o" id="awgKern" onclick="awgKernel()" title="فقط اوبونتو؛ سرور را ری‌استارت نمی‌کند">نصب کرنل ۶.۷+</button>
      <select id="awgProf" style="width:6rem"><option value="3.1">3.1</option><option value="2.0">2.0</option></select>
      <input id="awgPort" type="number" min="1024" max="65535" style="width:6.5rem" placeholder="UDP (auto)">
      <button class="btn btn-s" id="awgTog" onclick="awgToggle()">فعال‌سازی</button>
    </div>
    <div id="awgParams" style="font-size:.74rem;direction:ltr;text-align:left;color:var(--mu);margin-bottom:.5rem;word-break:break-all"></div>
    <div style="display:flex;gap:.4rem;flex-wrap:wrap;align-items:center;font-size:.76rem;margin-top:.4rem"><span>دانلود فایل:</span>
      <select id="awgFmt" style="width:auto"><option value="conf">AmneziaWG / WireGuard (.conf)</option><option value="text">Plain details (.txt)</option><option value="json">JSON</option></select></div>
    <pre id="awgCapOut" style="display:none;direction:ltr;text-align:left;font-size:.72rem;white-space:pre-wrap;word-break:break-all;margin:.4rem 0"></pre>
    <div id="awgPeers" style="margin:.6rem 0;overflow-x:auto"></div>
  </div>
</div>

<div id="secG" class="hid">
  <div class="card" id="wguCard">
    <h3 style="margin-bottom:.6rem;color:var(--pr)">🔑 WireGuard (VPN کامل روی UDP)</h3>
    <div style="font-size:.78rem;color:var(--mu);line-height:1.9;margin-bottom:.6rem">WireGuard استاندارد، با هر برنامهٔ WireGuard کار می‌کند. هر اکانت یک کلید و یک آدرس خودش را دارد و حجم و تاریخ انقضایش شمرده می‌شود؛ هر کلید فقط برای یک دستگاه است. توجه: WireGuard ساده مبهم‌سازی ندارد و فیلترینگ آن را راحت تشخیص می‌دهد؛ برای کاربران داخل ایران AmneziaWG مناسب‌تر است. نصب فقط با فشردن دکمه انجام می‌شود و به SSH، Dropbear و Snell دست نمی‌زند.</div>
    <div id="wguStatus" style="font-size:.8rem;line-height:1.9;margin-bottom:.5rem"></div>
    <div id="wguJob" style="font-size:.74rem;line-height:1.8;direction:ltr;text-align:left;margin-bottom:.5rem"></div>
    <div style="display:flex;gap:.4rem;flex-wrap:wrap;margin-bottom:.5rem">
      <button class="btn btn-s" id="wguInst" onclick="wguInstall()">نصب WireGuard</button>
      <input id="wguPort" type="number" min="1024" max="65535" style="width:6.5rem" placeholder="UDP (auto)">
      <button class="btn btn-s" id="wguTog" onclick="wguToggle()">فعال‌سازی</button>
    </div>
    <div style="display:flex;gap:.4rem;flex-wrap:wrap;align-items:center;font-size:.76rem;margin-top:.4rem"><span>دانلود فایل:</span>
      <select id="wguFmt" style="width:auto"><option value="conf">WireGuard (.conf)</option><option value="text">Plain details (.txt)</option><option value="json">JSON</option></select></div>
    <pre id="wguCapOut" style="display:none;direction:ltr;text-align:left;font-size:.72rem;white-space:pre-wrap;word-break:break-all;margin:.4rem 0"></pre>
    <div id="wguPeers" style="margin:.6rem 0;overflow-x:auto"></div>
  </div>
</div>

<div id="secY" class="hid">
  <div class="card" id="hyCard">
    <h3 style="margin-bottom:.6rem;color:var(--pr)">🚀 Hysteria 2 (پروکسی سریع روی UDP / QUIC)</h3>
    <div style="font-size:.78rem;color:var(--mu);line-height:1.9;margin-bottom:.6rem">پروتکل QUIC با کنترل ازدحام سریع، مناسب خطوط پرتلفات؛ ترافیک شبیه HTTP/3 است و برای هر اکانت یک نام کاربری و رمز جدا دارد. حجم و تاریخ انقضا شمرده می‌شود. گواهی خودامضا ساخته می‌شود و لینک اکانت اثرانگشت آن را دارد (بدون ایمن‌نبودن اتصال). محدودیت: خروج از سرور ۲ (Out) برای این پروتکل پشتیبانی نمی‌شود، چون یک پروسه است و مسیر هر کاربر را جدا نمی‌کند؛ ورود از سرور ۲ (In) هست. ترافیک با Salamander مبهم‌سازی می‌شود (QUIC ساده را بسیاری از ISPها می‌بندند). کلاینت باید Hysteria 2 باشد (CK Client، v2rayN، NekoBox، Hiddify، Clash Meta). نصب فقط با فشردن دکمه انجام می‌شود (فایل از GitHub دانلود و با SHA-256 چک می‌شود).</div>
    <div id="hyStatus" style="font-size:.8rem;line-height:1.9;margin-bottom:.5rem"></div>
    <div id="hyJob" style="font-size:.74rem;line-height:1.8;direction:ltr;text-align:left;margin-bottom:.5rem"></div>
    <div style="display:flex;gap:.4rem;flex-wrap:wrap;margin-bottom:.5rem">
      <button class="btn btn-s" id="hyInst" onclick="hyInstall()">نصب Hysteria 2</button>
      <input id="hyPort" type="number" min="1" max="65535" style="width:6.5rem" placeholder="UDP (auto)">
      <button class="btn btn-s" id="hyTog" onclick="hyToggle()">فعال‌سازی</button>
    </div>
    <div style="display:flex;gap:.4rem;flex-wrap:wrap;align-items:center;font-size:.76rem;margin-top:.4rem"><span>دانلود فایل:</span>
      <select id="hyFmt" style="width:auto"><option value="link">hy2:// link</option><option value="clash">Clash / Mihomo</option><option value="text">Plain details (.txt)</option></select></div>
    <pre id="hyCapOut" style="display:none;direction:ltr;text-align:left;font-size:.72rem;white-space:pre-wrap;word-break:break-all;margin:.4rem 0"></pre>
    <div id="hyPeers" style="margin:.6rem 0;overflow-x:auto"></div>
  </div>
</div>

<div id="secR" class="hid">
  <div class="card" id="rlCard">
    <h3 style="margin-bottom:.6rem;color:var(--pr)">🔮 VLESS Reality (Xray)</h3>
    <div style="font-size:.78rem;color:var(--mu);line-height:1.9;margin-bottom:.6rem">VLESS با Reality و XTLS-Vision: ترافیک شبیه اتصال TLS واقعی به یک سایت معروف است و روی TCP کار می‌کند. «فعال‌سازی» خودکار بهترین تنظیم را می‌سازد: پورت آزاد (اول ۴۴۳)، سریع‌ترین سایت پوششی که از خود سرور با TLS 1.3 و HTTP/2 جواب می‌دهد، و کلیدهای تازه. هر اکانت یک UUID دارد و حجم و تاریخ انقضایش شمرده می‌شود. تعداد IP همزمان هر اکانت قابل تنظیم است (۰ = نامحدود): IPهای اضافهٔ جدیدتر ۵ دقیقه بلاک می‌شوند؛ این از لاگ دسترسی Xray و جدول اتصال سرور خوانده می‌شود. نصب فقط با فشردن دکمه انجام می‌شود و به SSH، Dropbear، Snell و AmneziaWG دست نمی‌زند.</div>
    <div id="rlStatus" style="font-size:.8rem;line-height:1.9;margin-bottom:.5rem"></div>
    <div id="rlJob" style="font-size:.74rem;line-height:1.8;direction:ltr;text-align:left;margin-bottom:.5rem"></div>
    <div style="display:flex;gap:.4rem;flex-wrap:wrap;margin-bottom:.5rem">
      <button class="btn btn-s" id="rlInst" onclick="rlInstall()">نصب Xray</button>
      <input id="rlPort" type="number" min="1" max="65535" style="width:6.5rem" placeholder="TCP (auto)">
      <input id="rlSni" style="width:11rem" placeholder="SNI (auto)" autocapitalize="none">
      <select id="rlFp" style="width:6rem"><option>chrome</option><option>firefox</option><option>safari</option><option>ios</option><option>android</option><option>edge</option><option>random</option></select>
      <button class="btn btn-s" id="rlTog" onclick="rlToggle()">فعال‌سازی خودکار</button>
    </div>
    <div id="rlParams" style="font-size:.74rem;direction:ltr;text-align:left;color:var(--mu);margin-bottom:.5rem;word-break:break-all"></div>
    <div id="rlTests" style="font-size:.74rem;direction:ltr;text-align:left;color:var(--mu);margin-bottom:.5rem"></div>
    <div style="display:flex;gap:.4rem;flex-wrap:wrap;align-items:center;font-size:.76rem;margin-top:.4rem"><span>دانلود فایل:</span>
      <select id="rlFmt" style="width:auto"><option value="link">vless:// link (.txt)</option><option value="clash">Clash / Mihomo (.yaml)</option><option value="xray">Xray client config (.json)</option><option value="text">Plain details (.txt)</option></select></div>
    <pre id="rlCapOut" style="display:none;direction:ltr;text-align:left;font-size:.72rem;white-space:pre-wrap;word-break:break-all;margin:.4rem 0"></pre>
    <div id="rlPeers" style="margin:.6rem 0;overflow-x:auto"></div>
  </div>
</div>

<div id="secM" class="hid">
  <div class="card" id="mtCard">
    <h3 style="margin-bottom:.6rem;color:var(--pr)">✈️ پروکسی MTProto تلگرام (Telemt)</h3>
    <div style="font-size:.78rem;color:var(--mu);line-height:1.9;margin-bottom:.6rem">فقط MTProto با Fake-TLS (بدون SOCKS5 و بدون وب). هر اکانت یک secret جدا دارد و حجم، تاریخ انقضا و تعداد IP همزمان را خود Telemt اعمال می‌کند. «فعال‌سازی» پورت آزاد و دامنهٔ پوششی را خودکار انتخاب می‌کند. لینک اکانت را در تلگرام باز کن.</div>
    <div id="mtStatus" style="font-size:.8rem;line-height:1.9;margin-bottom:.5rem"></div>
    <div id="mtJob" style="font-size:.74rem;line-height:1.8;direction:ltr;text-align:left;margin-bottom:.5rem"></div>
    <div style="display:flex;gap:.4rem;flex-wrap:wrap;margin-bottom:.5rem">
      <button class="btn btn-s" id="mtInst" onclick="mtpInstall()">نصب Telemt</button>
      <input id="mtPort" type="number" min="1" max="65535" style="width:6.5rem" placeholder="TCP (auto)">
      <input id="mtDom" style="width:11rem" placeholder="Domain (auto)" autocapitalize="none">
      <button class="btn btn-s" id="mtTog" onclick="mtpToggle()">فعال‌سازی خودکار</button>
    </div>
    <div id="mtUsers" style="margin:.6rem 0;overflow-x:auto"></div>
  </div>
</div>

<div id="secK" class="hid">
  <div class="card">
    <h3 style="margin-bottom:.6rem;color:var(--pr)">🔗 لینک یکجا برای CK Client</h3>
    <div style="font-size:.78rem;color:var(--mu);line-height:1.9;margin-bottom:.6rem">اکانت‌هایی را که می‌خواهی انتخاب کن و یک لینک بساز؛ آن را در CK Client وارد کن تا همهٔ آن اکانت‌ها یکجا اضافه شوند. SSH، Reality و Snell در یک لینک مشترک می‌آیند. CK Client کانفیگ AmneziaWG را فقط تک‌اکانتی می‌پذیرد، پس برای هر اکانت AmneziaWG که تیک بزنی یک لینک جدا هم ساخته می‌شود. MTProto در CK Client پشتیبانی نمی‌شود.</div>
    <div id="ckPick" style="margin:.5rem 0"></div>
    <div id="ckPortsBox" class="hid" style="margin:.5rem 0;border-top:1px solid var(--bd);padding-top:.5rem">
      <b style="font-size:.82rem">پورت‌های SSH داخل لینک</b>
      <div style="font-size:.74rem;color:var(--mu);line-height:1.8;margin:.2rem 0">پورت‌هایی را که می‌خواهی در لینک باشند تیک بزن (برای هر اکانت فقط پورت‌هایی که به آن اکانت می‌خورند می‌آید). اگر هیچ‌کدام تیک نخورد، فقط اولین پورت هر اکانت در لینک می‌آید.</div>
      <div id="ckPorts" style="display:flex;flex-wrap:wrap;gap:.2rem .9rem"></div>
    </div>
    <div style="display:flex;gap:.4rem;flex-wrap:wrap;align-items:center;margin:.5rem 0">
      <input id="ckName" style="width:12rem" placeholder="نام لینک (اختیاری)">
      <button class="btn btn-s" onclick="ckAll(true)">انتخاب همه</button>
      <button class="btn btn-s btn-o" onclick="ckAll(false)">هیچ‌کدام</button>
      <button class="btn" onclick="ckMake()">ساخت لینک</button>
    </div>
    <div id="ckLinkBox" style="display:none;margin:.5rem 0"><div id="ckOut"></div><div id="ckCopied" style="font-size:.74rem;color:var(--ok);margin-top:.2rem"></div></div>
    <h3 style="margin:.8rem 0 .4rem;font-size:.9rem">لینک‌های ساخته‌شده</h3>
    <div id="ckList" style="font-size:.78rem"></div>
  </div>
</div>

<div id="secS" class="hid">
  <div class="card" id="gameCard">
    <h3 style="margin-bottom:.6rem;color:var(--pr)">🎮 Game Profile (پینگ پایدار)</h3>
    <div style="font-size:.78rem;color:var(--mu);line-height:1.9;margin-bottom:.6rem">فقط تنظیمات صف و ارسال همین سرور را برای تأخیر کمتر عوض می‌کند: fq به‌جای صف پیش‌فرض، BBR، tcp_notsent_lowat=16384 و tcp_slow_start_after_idle=0. مقدارهای قبلی ذخیره می‌شوند و با خاموش کردن دقیقاً برمی‌گردند. این تنظیمات جیتر مسیر اپراتور گوشی تا سرور را درست نمی‌کنند؛ برای تشخیص آن از «مانیتور شبکه» استفاده کن.</div>
    <label style="display:flex;gap:.4rem;align-items:flex-start;color:var(--tx);margin-bottom:.6rem"><input type="checkbox" id="gameOn" style="width:auto;margin:.2rem 0 0" onchange="gameToggle()"><span>فعال‌سازی Game Profile</span></label>
    <div id="gameKeys" style="font-size:.76rem;line-height:1.9;direction:ltr;text-align:left;margin-bottom:.4rem"></div>
    <div id="gameNotes" style="font-size:.76rem;color:var(--wn);line-height:1.8;margin-bottom:.6rem"></div>
    <div style="border-top:1px solid var(--bd);padding-top:.7rem;margin-top:.4rem">
      <b style="font-size:.85rem">تنظیمات OpenSSH (اختیاری)</b>
      <div style="font-size:.76rem;color:var(--mu);line-height:1.9;margin:.4rem 0">Compression no و UseDNS no در sshd فقط به‌صورت سراسری ممکن‌اند و روی همه‌ی پورت‌های SSH (پورت اصلی شما هم) اثر می‌گذارند. IPQoS lowdelay فقط روی پورت‌های SSH همین پنل اعمال می‌شود. اعمال، sshd را reload می‌کند (نشست‌های باز قطع نمی‌شوند). Dropbear به این تنظیمات ربطی ندارد.</div>
      <label style="display:flex;gap:.4rem;align-items:flex-start;color:var(--tx);margin-bottom:.3rem"><input type="checkbox" id="gameSshd" style="width:auto;margin:.2rem 0 0"><span>اعمال Compression no، UseDNS no و IPQoS lowdelay روی OpenSSH</span></label>
      <label style="display:flex;gap:.4rem;align-items:flex-start;color:var(--tx);margin-bottom:.3rem"><input type="checkbox" id="gameCip" style="width:auto;margin:.2rem 0 0"><span>فقط رمزهای سبک chacha20-poly1305 و aes128-gcm (روی همه‌ی پورت‌های OpenSSH؛ کلاینت‌های قدیمی ممکن است وصل نشوند)</span></label>
      <button class="btn btn-s btn-w" onclick="gameSshdApply()">اعمال روی OpenSSH (sshd را reload می‌کند)</button>
    </div>
  </div>

  <div class="g2">
    <div class="card">
      <h3 style="margin-bottom:.7rem;color:var(--pr)">🚀 BBR (کنترل ازدحام TCP)</h3>
      <div style="display:flex;gap:.5rem">
        <div style="flex:1"><label>الگوریتم فعلی</label><input id="bbrCc" readonly></div>
        <div style="flex:1"><label>Queue Discipline</label><input id="bbrQd" readonly></div>
      </div>
      <div id="bbrSt" style="margin-bottom:.7rem"></div>
      <button id="bbrBtn" class="btn" onclick="toggleBbr()">--</button>
      <div style="font-size:.75rem;color:var(--mu);margin-top:.6rem">روی اتصال‌های جدید اثر می‌گذارد؛ اتصال‌های فعلی تا اتصال مجدد با الگوریتم قبلی می‌مانند.</div>
    </div>
    <div class="card">
      <h3 style="margin-bottom:.7rem;color:var(--pr)">👤 نام کاربری و رمز ادمین پنل</h3>
      <label>نام کاربری ادمین</label><input id="au" autocapitalize="none" autocorrect="off">
      <label>رمز جدید ادمین</label><input id="ap" type="text" placeholder="New Password" autocapitalize="none" autocorrect="off">
      <button class="btn" onclick="saveAdm()">💾 ذخیره</button>
    </div>
  </div>

  <div class="card">
    <h3 style="margin-bottom:.7rem">🔌 پورت‌های OpenSSH و Dropbear (حداکثر ۶ پورت)</h3>
    <div id="sshAll" style="font-size:.8rem;color:var(--mu);margin-bottom:.6rem"></div>
    <div class="row">
      <div><label>پورت SSH دوم</label><input id="s2" type="number"></div>
      <div><label>پورت SSH اصلی (پنل)</label><input id="s1" type="number"></div>
    </div>
    <div class="row">
      <div><label>Dropbear 1</label><input id="d1" type="number"></div>
      <div><label>Dropbear 2</label><input id="d2" type="number"></div>
      <div><label>Dropbear 3</label><input id="d3" type="number"></div>
      <div><label>Dropbear 4</label><input id="d4" type="number"></div>
      <div><label>Dropbear 5</label><input id="d5" type="number"></div>
      <div><label>Dropbear 6</label><input id="d6" type="number"></div>
    </div>
    <label style="display:block;margin:.4rem 0 .2rem">🌐 پورت‌های Dropbear مخصوص اکانت تانل (حداکثر ۴)</label>
    <div class="row">
      <div><label>Tunnel DB 1</label><input id="td1" type="number"></div>
      <div><label>Tunnel DB 2</label><input id="td2" type="number"></div>
      <div><label>Tunnel DB 3</label><input id="td3" type="number"></div>
      <div><label>Tunnel DB 4</label><input id="td4" type="number"></div>
      <div><label>Game DB 1 (اکانت‌های Game)</label><input id="gd1" type="number"></div>
      <div><label>Game DB 2</label><input id="gd2" type="number"></div>
    </div>
    <button class="btn btn-s" onclick="savePorts()">ذخیره پورت‌ها (اتصال‌های Dropbear لحظه‌ای قطع می‌شوند)</button>
    <h3 style="margin:1.2rem 0 .6rem">🎮 BadVPN UDPGW</h3>
    <div class="row">
      <div><label>پورت (TCP داخل تونل)</label><input id="bp" type="number"></div>
      <div><label>UDP MTU</label><input id="bm" type="number"></div>
      <div><label>Max Clients</label><input id="bc" type="number"></div>
      <div><label>Max Conn / Client</label><input id="bn" type="number"></div>
      <div><label>Send buffer (بایت، ۰ = پیش‌فرض)</label><input id="bs" type="number" min="0" max="16777216"></div>
      <div><label>Bind</label><select id="bb"><option value="127.0.0.1">127.0.0.1 (امن)</option><option value="0.0.0.0">0.0.0.0 (عمومی)</option></select></div>
    </div>
    <div style="font-size:.76rem;color:var(--mu);line-height:1.8;margin:.5rem 0">UDP MTU: دیتاگرامی بزرگ‌تر از این مقدار، کل نشست UDPGW (همه‌ی جریان‌های UDP آن کلاینت) را قطع می‌کند و بازی وارد لابی نمی‌شود؛ ۱۵۰۰ پیشنهاد می‌شود چون بازی‌ها تا حدود ۱۴۷۲ بایت می‌فرستند.</div>
    <button class="btn btn-s btn-w" onclick="saveBv()">ذخیره و ری‌استارت BadVPN</button>
  </div>

  <div class="g2">
  <div class="card">
    <h3 style="margin-bottom:.6rem;color:var(--pr)">🔒 HTTPS و گواهی</h3>
    <div id="certInfo" style="font-size:.78rem;color:var(--mu);white-space:pre-wrap;direction:ltr;text-align:left;margin-bottom:.6rem"></div>
    <div style="font-size:.78rem;color:var(--mu);line-height:1.8;margin-bottom:.6rem">پنل روی همین پورت HTTPS است (آدرس http قدیمی خودکار به https می‌رود). گواهی و دامنه در تب «TLS و دامنه» مدیریت می‌شود (یک گواهی برای HTTPS پنل و SSH روی TLS)؛ گواهی پیش‌فرض self-signed است و مرورگر هشدار می‌دهد.</div>
    <label style="display:flex;gap:.4rem;align-items:flex-start;color:var(--tx);margin-bottom:.2rem"><input type="checkbox" id="plainSub" style="width:auto;margin:.2rem 0 0" onchange="savePlainSub()"><span>اجازه‌ی لینک اشتراک روی HTTP ساده (برای برنامه‌هایی که گواهی self-signed را نمی‌پذیرند)</span></label>
    <div style="font-size:.74rem;color:var(--wn);line-height:1.7;margin:0 0 .8rem">⚠️ رمز اکانت داخل لینک است و روی HTTP ساده در مسیر قابل شنود است. فقط در صورت نیاز روشن کن؛ بقیه‌ی پنل همیشه HTTPS می‌ماند.</div>
    <button class="btn btn-s" onclick="swTab('l')">🔒 رفتن به تب TLS و دامنه</button>
  </div>

  <div class="card">
    <h3 style="margin-bottom:.6rem;color:var(--pr)">🛡️ آدرس‌های مجاز برای ورود به پنل</h3>
    <div style="font-size:.78rem;color:var(--mu);line-height:1.8;margin-bottom:.6rem">فقط این آدرس‌ها (یا محدوده‌ها مثل 203.0.113.0/24) به پنل می‌رسند؛ خالی یعنی همه. هر آدرس در یک خط یا جدا با ویرگول. آدرس فعلی خودت باید در لیست باشد. لینک‌های اشتراک کاربران همیشه باز می‌مانند.</div>
    <textarea id="alwList" rows="3" dir="ltr" autocapitalize="none" placeholder="203.0.113.7"></textarea>
    <div id="alwMe" style="font-size:.76rem;color:var(--mu);margin:.3rem 0 .6rem;direction:ltr;text-align:left"></div>
    <button class="btn btn-s" onclick="saveAllow()">ذخیره‌ی آدرس‌های مجاز</button>
    <div style="font-size:.74rem;color:var(--wn);line-height:1.7;margin-top:.6rem">اگر قفل شدی، روی سرور بزن: <code>python3 /opt/sshplus-panel/app.py --allow-off</code></div>
  </div>

  <div class="card">
    <h3 style="margin-bottom:.6rem;color:var(--pr)">💾 بکاپ و بازیابی</h3>
    <div id="bkWarn" style="font-size:.8rem;color:var(--wn);margin-bottom:.4rem"></div>
    <div style="font-size:.78rem;color:var(--mu);line-height:1.8;margin-bottom:.6rem">کاربران، حجم‌ها، تنظیمات، پورت‌ها، کلید تانل و تلگرام در یک فایل رمزنگاری‌شده. پسفریز را گم نکن؛ بدون آن فایل قابل بازیابی نیست.</div>
    <label>پسفریز (حداقل ۶ کاراکتر)</label><input id="bkPass" type="password" autocomplete="off" autocapitalize="none">
    <button class="btn btn-s btn-o" onclick="doBackup()">⬇️ دانلود بکاپ</button>
    <label style="display:block;margin-top:.9rem">بازیابی از فایل بکاپ (.ckbk)</label><input id="bkFile" type="file" accept=".ckbk">
    <button class="btn btn-s btn-w" onclick="doRestore()">⬆️ بازیابی (پنل ری‌استارت می‌شود)</button>
  </div>
  </div>

  <div class="card">
    <h3 style="margin-bottom:.6rem;color:var(--pr)">🤖 ربات و هشدار تلگرام</h3>
    <div style="font-size:.78rem;color:var(--mu);line-height:1.8;margin-bottom:.6rem" data-th="tgNote">ابتدا در تلگرام با @BotFather یک ربات بساز و توکن را اینجا بگذار؛ بعد به ربات پیام <span dir="ltr">/start</span> بده و «پیدا کردن Chat ID» را بزن. اگر تلگرام از روی این سرور باز نمی‌شود، پنل خودکار از مسیر تانل می‌فرستد.</div>
    <div class="row">
      <div><label>توکن ربات <span id="tgSet" style="color:var(--ok)"></span></label><input id="tgToken" type="password" placeholder="123456:ABC..." autocomplete="off" autocapitalize="none"></div>
      <div><label>Chat ID</label><input id="tgChat" autocapitalize="none" placeholder="123456789"></div>
      <div><label>پسفریز بکاپ خودکار <span id="tgBp" style="color:var(--ok)"></span></label><input id="tgBpass" type="password" autocomplete="off" autocapitalize="none"></div>
      <div><label>ساعت بکاپ روزانه (۰ تا ۲۳)</label><input id="tgHour" type="number" min="0" max="23" value="3"></div>
    </div>
    <div style="display:flex;gap:1rem;flex-wrap:wrap;font-size:.85rem;margin-bottom:.8rem">
      <label style="display:flex;gap:.3rem;align-items:center;color:var(--tx)"><input type="checkbox" id="tgA_tunnel" style="width:auto;margin:0"> قطع/وصل تانل</label>
      <label style="display:flex;gap:.3rem;align-items:center;color:var(--tx)"><input type="checkbox" id="tgA_quota" style="width:auto;margin:0"> ۹۰٪ و پر شدن حجم</label>
      <label style="display:flex;gap:.3rem;align-items:center;color:var(--tx)"><input type="checkbox" id="tgA_expiry" style="width:auto;margin:0"> نزدیک/پایان انقضا</label>
      <label style="display:flex;gap:.3rem;align-items:center;color:var(--tx)"><input type="checkbox" id="tgA_res" style="width:auto;margin:0"> فشار CPU/RAM</label>
      <label style="display:flex;gap:.3rem;align-items:center;color:var(--tx)"><input type="checkbox" id="tgA_daily" style="width:auto;margin:0"> بکاپ روزانه به تلگرام</label>
    </div>
    <div style="display:flex;gap:.4rem;flex-wrap:wrap">
      <button class="btn btn-s" onclick="saveTg()">💾 ذخیره</button>
      <button class="btn btn-s btn-o" onclick="tgTest()">📨 پیام آزمایشی</button>
      <button class="btn btn-s btn-w" onclick="tgDetect()">🔎 پیدا کردن Chat ID</button>
      <button class="btn btn-s btn-w" onclick="tgBackup()">💾 ارسال بکاپ همین حالا</button>
    </div>
    <div style="font-size:.75rem;color:var(--mu);margin-top:.6rem;line-height:1.8" data-th="tgCmd">دستورهای ربات (فقط از Chat ID تنظیم‌شده): <span dir="ltr">/status /users /online /backup</span></div>
  </div>
</div>

<script>
const $=id=>document.getElementById(id);
// ---- language: fa (default) / en. Static labels: EN dictionary; paragraphs: data-th blocks; JS sentences: L(fa,en)
let LANG="fa"; try{LANG=localStorage.getItem("lang")==="en"?"en":"fa"}catch(e){}
const L=(fa,en)=>LANG==="en"?en:fa;
const EN={"پورت‌های SSH داخل لینک": "SSH ports in the link", "پورت‌هایی را که می‌خواهی در لینک باشند تیک بزن (برای هر اکانت فقط پورت‌هایی که به آن اکانت می‌خورند می‌آید). اگر هیچ‌کدام تیک نخورد، فقط اولین پورت هر اکانت در لینک می‌آید.": "Tick the ports you want in the link (each account only gets the ports that apply to it). If none is ticked, only the first port of each account goes in the link.", "📋 مشخصات اکانت": "📋 Account details", "ویرایش اکانت Hysteria 2": "Edit Hysteria 2 account", "🚀 Hysteria 2 (پروکسی سریع روی UDP / QUIC)": "🚀 Hysteria 2 (fast proxy over UDP / QUIC)", "نصب Hysteria 2": "Install Hysteria 2", "رمز جدید (لینک باید دوباره وارد شود)": "New password (the link must be imported again)", "پروتکل QUIC با کنترل ازدحام سریع، مناسب خطوط پرتلفات؛ ترافیک شبیه HTTP/3 است و برای هر اکانت یک نام کاربری و رمز جدا دارد. حجم و تاریخ انقضا شمرده می‌شود. گواهی خودامضا ساخته می‌شود و لینک اکانت اثرانگشت آن را دارد (بدون ایمن‌نبودن اتصال). محدودیت: خروج از سرور ۲ (Out) برای این پروتکل پشتیبانی نمی‌شود، چون یک پروسه است و مسیر هر کاربر را جدا نمی‌کند؛ ورود از سرور ۲ (In) هست. ترافیک با Salamander مبهم‌سازی می‌شود (QUIC ساده را بسیاری از ISPها می‌بندند). کلاینت باید Hysteria 2 باشد (CK Client، v2rayN، NekoBox، Hiddify، Clash Meta). نصب فقط با فشردن دکمه انجام می‌شود (فایل از GitHub دانلود و با SHA-256 چک می‌شود).": "A QUIC protocol with fast congestion control, good on lossy lines; its traffic looks like HTTP/3 and every account has its own user name and password. Volume and expiry are counted. A self-signed certificate is made and the account link carries its fingerprint (the connection is not left insecure). Limit: leaving through server 2 (Out) is not supported for this protocol, because it is one process and cannot route each user separately; entering through server 2 (In) works. Traffic is obfuscated with Salamander (many ISPs drop plain QUIC). The client must support Hysteria 2 (CK Client, v2rayN, NekoBox, Hiddify, Clash Meta). The install only happens when you press the button (the file is downloaded from GitHub and checked with SHA-256).", "ویرایش اکانت WireGuard": "Edit WireGuard account", "🔑 WireGuard (VPN کامل روی UDP)": "🔑 WireGuard (full VPN over UDP)", "نصب WireGuard": "Install WireGuard", "WireGuard استاندارد، با هر برنامهٔ WireGuard کار می‌کند. هر اکانت یک کلید و یک آدرس خودش را دارد و حجم و تاریخ انقضایش شمرده می‌شود؛ هر کلید فقط برای یک دستگاه است. توجه: WireGuard ساده مبهم‌سازی ندارد و فیلترینگ آن را راحت تشخیص می‌دهد؛ برای کاربران داخل ایران AmneziaWG مناسب‌تر است. نصب فقط با فشردن دکمه انجام می‌شود و به SSH، Dropbear و Snell دست نمی‌زند.": "Standard WireGuard: works with any WireGuard app. Every account has its own key and address, and its volume and expiry are counted; one key is for one device only. Note: plain WireGuard has no obfuscation and censorship systems detect it easily; AmneziaWG suits users inside Iran better. The install only happens when you press the button and does not touch SSH, Dropbear or Snell.", "نصب کرنل ۶.۷+": "Install kernel 6.7+", "فقط اوبونتو؛ سرور را ری‌استارت نمی‌کند": "Ubuntu only; does not restart the server", "۱ · نام‌گذاری": "1 · Naming", "اکانت‌ها به شکل «پیشوند + شماره» ساخته می‌شوند، مثلاً cust1، cust2، …": "Accounts are named prefix + number, e.g. cust1, cust2, …", "۲ · مسیر و اتصال": "2 · Route and connection", "۳ · حجم و اعتبار": "3 · Quota and validity", "۱ · پروتکل‌ها": "1 · Protocols", "هر چندتا که می‌خواهی تیک بزن؛ با یک بار ساخت، همه با همین نام ساخته می‌شوند": "tick as many as you want; one click creates all of them under the same name", "۲ · مشخصات اکانت": "2 · Account details", "۳ · مسیر و اتصال": "3 · Route and connection", "۴ · حجم و اعتبار": "4 · Quota and validity", "حجم (GB | ۰ = نامحدود)": "Quota (GB | 0 = unlimited)", "🎮 معمولی + TLS + Game": "🎮 Normal + TLS + Game", "معمولی + TLS + Game": "Normal + TLS + Game", "⚠️ پورت Game Dropbear تنظیم نشده (تنظیمات سرور > پورت‌ها).": "⚠️ No game Dropbear port is set (Server settings > ports).", "هر اکانت لینک جدا": "one link per account", "همهٔ اکانت‌ها": "All accounts", "حداقل یک اکانت را تیک بزن.": "Tick at least one account.", "لینک CK Client برای این اکانت AmneziaWG (کپی شد). در CK Client وارد کن:": "CK Client link for this AmneziaWG account (copied). Import it in CK Client:", "لینک برای CK Client": "Link for CK Client", "کلید Snell": "Snell key", "➕ ساخت اکانت": "➕ Create account", "🔗 لینک CK Client": "🔗 CK Client link", "🔗 لینک یکجا برای CK Client": "🔗 One link for CK Client", "اکانت‌هایی را که می‌خواهی انتخاب کن و یک لینک بساز؛ آن را در CK Client وارد کن تا همهٔ آن اکانت‌ها یکجا اضافه شوند. SSH، Reality و Snell در یک لینک مشترک می‌آیند. CK Client کانفیگ AmneziaWG را فقط تک‌اکانتی می‌پذیرد، پس برای هر اکانت AmneziaWG که تیک بزنی یک لینک جدا هم ساخته می‌شود. MTProto در CK Client پشتیبانی نمی‌شود.": "Pick the accounts you want and create one link; import it in CK Client to add them all at once. SSH, Reality and Snell share one link. CK Client takes an AmneziaWG config only as a single account, so each AmneziaWG account you tick gets its own link. MTProto is not supported by CK Client.", "نام لینک (اختیاری)": "Link name (optional)", "انتخاب همه": "Select all", "هیچ‌کدام": "None", "ساخت لینک": "Create link", "لینک‌های ساخته‌شده": "Created links", "🌐 تانل": "🌐 Tunnel", "📈 آمار": "📈 Statistics", "⚙️ تنظیمات سرور": "⚙️ Server settings", "ورود / Login": "Login", "بستن": "Close", "ذخیره": "Save", "💾 ذخیره": "💾 Save", "ذخیره و ادامه": "Save and continue", "(ذخیره شده)": "(saved)", "وضعیت": "Status", "نوع": "Type", "فعال": "Active", "غیرفعال": "Disabled", "آنلاین / کل کاربران": "Online / Total users", "تانل / Dropbear تانل": "Tunnel / Tunnel Dropbear", "BBR / منابع": "BBR / Resources", "🔌 پورت‌های فعال:": "🔌 Active ports:", "رمز عبور": "Password", "🔐 تغییر رمز پیش‌فرض": "🔐 Change the default password", "رمز پیش‌فرض (admin) امن نیست. برای ادامه یک رمز جدید انتخاب کن (حداقل ۸ کاراکتر).": "The default password (admin) is not secure. Choose a new one to continue (at least 8 characters).", "رمز جدید": "New password", "تکرار رمز": "Repeat password", "➕ ساخت کاربر جدید": "➕ Create new user", "قالب:": "Template:", "— بدون قالب —": "— No template —", "💾 ذخیره فرم به‌عنوان قالب": "💾 Save form as template", "نام کاربری (انگلیسی)": "Username (English letters)", "پورت پیشنهادی": "Suggested port", "پورت پیشنهادی (فقط برای نمایش/کپی)": "Suggested port (display/copy only)", "حجم (GB | 0=نامحدود)": "Quota (GB | 0 = unlimited)", "روز اعتبار": "Validity (days)", "کاربر همزمان": "Concurrent users", "— به کدام سرور وصل شود": "— which server the user connects to", "— با IP کدام سرور خارج شود": "— whose IP the user leaves with", "سرور ۱": "Server 1", "سرور ۲": "Server 2", "سرور ۱ (این سرور)": "Server 1 (this server)", "سرور ۲ (سرور تانل)": "Server 2 (tunnel server)", "سرور ۲ (تانل نصب نیست)": "Server 2 (tunnel not installed)", "ایجاد اکانت": "Create account", "همه پورت‌ها": "All ports", "📦 ساخت دسته‌ای اکانت": "📦 Bulk account creation", "پیشوند نام": "Name prefix", "تعداد (۱ تا ۲۰۰)": "Count (1 to 200)", "شروع شماره": "Start number", "رمز (خالی = تصادفی برای هر اکانت)": "Password (empty = random per account)", "ایجاد اکانت‌ها": "Create accounts", "📋 لیست کاربران": "📋 Users", "📋 کپی": "📋 Copy", "⬇️ دانلود CSV": "⬇️ Download CSV", "ویرایش کاربر": "Edit user", "رمز جدید (خالی = بدون تغییر)": "New password (empty = unchanged)", "تمدید: اعتبار از امروز (روز) — خالی/۰ = بدون تغییر": "Renew: validity from today (days) — empty/0 = unchanged", "صفر کردن ترافیک مصرفی": "Reset used traffic", "با تغییر In/Out اتصال‌های فعال این کاربر قطع می‌شوند.": "Changing In/Out cuts this user's active connections.", "لینک اشتراک و QR": "Subscription link & QR", "🔗 باز کردن": "🔗 Open", "🌐 وضعیت تانل": "🌐 Tunnel status", "🚀 نصب و اتصال تانل (یک کلیک)": "🚀 Install & connect the tunnel (one click)", "IP یا دامنه‌ی سرور جدید (خروجی)": "IP or domain of the new (exit) server", "پورت SSH": "SSH port", "کاربر (باید root باشد)": "User (must be root)", "رمز SSH سرور جدید": "SSH password of the new server", "⚡ نصب و برقراری تانل": "⚡ Install & connect the tunnel", "♻️ نصب مجدد / تغییر سرور": "♻️ Reinstall / change server", "⏳ در حال نصب...": "⏳ Installing...", "🔍 تست خروجی": "🔍 Test exit", "🔄 ری‌استارت تانل": "🔄 Restart tunnel", "🗑️ حذف تانل": "🗑️ Remove tunnel", "تانل نصب نشده": "Tunnel not installed", "🟢 متصل": "🟢 Connected", "🔴 قطع / در حال اتصال": "🔴 Down / connecting", "هنوز تانلی تنظیم نشده. فرم کناری را پر کن.": "No tunnel is configured yet. Fill in the form beside this.", "↔️ مسیر دوطرفه (همیشه فعال)": "↔️ Two-way routing (always on)", "🔌 هماهنگی پورت‌ها و فایروال دو سرور": "🔌 Port coordination & firewalls (both servers)", "پورت سرور ۱": "Port on server 1", "پورت روی سرور ۲": "Port on server 2", "Dropbear تانل": "Tunnel Dropbear", "SSH دوم": "2nd SSH", "هم‌شماره": "Same number", "جابه‌جا شد (مشغول بود)": "Moved (port was busy)", "منتشر نشد": "Not published", "هنوز پورتی منتشر نشده": "No port published yet", "اگر پورت Dropbear این سرور را برنامه‌ی دیگری گرفته باشد، خودکار با پورت آزاد عوض می‌شود. اگر پورتی روی سرور ۲ مشغول باشد، با شماره‌ی دیگری روی سرور ۲ منتشر می‌شود (پورت‌های این سرور و کانفیگ کلاینت‌های فعلی تغییر نمی‌کنند). فایروال (ufw یا firewalld) هر دو سرور برای پورت‌ها باز می‌شود. همین بررسی خودکار هم با هر راه‌اندازی پنل، نصب تانل و تغییر پورت انجام می‌شود.": "If another program has taken this server's Dropbear port, it is replaced by a free one automatically. If a port is busy on server 2, it is published there under another number (this server's ports and existing client configs do not change). The firewall (ufw or firewalld) of both servers is opened for the ports. The same check also runs automatically on every panel start, tunnel install and port change.", "🔍 بررسی و رفع تداخل + به‌روزرسانی فایروال هر دو سرور": "🔍 Check & fix conflicts + update the firewalls of both servers", "📜 مراحل نصب": "📜 Installation steps", "هنوز نصبی انجام نشده.": "No installation has been run yet.", "🌐 وضعیت تانل (۲۴ ساعت گذشته)": "🌐 Tunnel status (last 24 hours)", "خط آبی: تأخیر (ms) · نوار قرمز: تانل قطع بوده": "Blue line: latency (ms) · red bar: the tunnel was down", "🖥️ بار سرور (۲۴ ساعت)": "🖥️ Server load (24 h)", "آبی: CPU · نارنجی: RAM": "Blue: CPU · orange: RAM", "📊 مصرف روزانه‌ی کل (۱۴ روز)": "📊 Total daily traffic (14 days)", "🏆 پرمصرف‌ترین کاربران (۷ روز)": "🏆 Top users (7 days)", "تانلی تنظیم نشده یا هنوز نمونه‌ای ثبت نشده (هر دقیقه ثبت می‌شود).": "No tunnel configured or no sample recorded yet (one sample per minute).", "هنوز داده‌ای ثبت نشده": "No data recorded yet", "داده‌ای ثبت نشده": "No data recorded", "🚀 BBR (کنترل ازدحام TCP)": "🚀 BBR (TCP congestion control)", "الگوریتم فعلی": "Current algorithm", "کرنل پشتیبانی نمی‌کند": "Kernel does not support it", "⛔ خاموش کردن BBR": "⛔ Turn BBR off", "🚀 روشن کردن BBR": "🚀 Turn BBR on", "روی اتصال‌های جدید اثر می‌گذارد؛ اتصال‌های فعلی تا اتصال مجدد با الگوریتم قبلی می‌مانند.": "Applies to new connections; existing connections keep the previous algorithm until they reconnect.", "👤 نام کاربری و رمز ادمین پنل": "👤 Panel admin username & password", "نام کاربری ادمین": "Admin username", "رمز جدید ادمین": "New admin password", "🔌 پورت‌های OpenSSH و Dropbear (حداکثر ۶ پورت)": "🔌 OpenSSH & Dropbear ports (max 6)", "پورت SSH دوم": "Second SSH port", "پورت SSH اصلی (پنل)": "Main SSH port (panel)", "🌐 پورت‌های Dropbear مخصوص اکانت تانل (حداکثر ۴)": "🌐 Dropbear ports for tunnel accounts (max 4)", "ذخیره پورت‌ها (اتصال‌های Dropbear لحظه‌ای قطع می‌شوند)": "Save ports (Dropbear connections are briefly dropped)", "پورت (TCP داخل تونل)": "Port (TCP inside the tunnel)", "0.0.0.0 (عمومی)": "0.0.0.0 (public)", "127.0.0.1 (امن)": "127.0.0.1 (safe)", "ذخیره و ری‌استارت BadVPN": "Save and restart BadVPN", "🔒 HTTPS و گواهی": "🔒 HTTPS & certificate", "گواهی (fullchain، فرمت PEM)": "Certificate (fullchain, PEM format)", "کلید خصوصی (PEM)": "Private key (PEM)", "آپلود گواهی": "Upload certificate", "💾 بکاپ و بازیابی": "💾 Backup & restore", "کاربران، حجم‌ها، تنظیمات، پورت‌ها، کلید تانل و تلگرام در یک فایل رمزنگاری‌شده. پسفریز را گم نکن؛ بدون آن فایل قابل بازیابی نیست.": "Users, quotas, settings, ports, the tunnel key and Telegram in one encrypted file. Do not lose the passphrase; without it the file cannot be restored.", "پسفریز (حداقل ۶ کاراکتر)": "Passphrase (at least 6 characters)", "⬇️ دانلود بکاپ": "⬇️ Download backup", "بازیابی از فایل بکاپ (.ckbk)": "Restore from backup file (.ckbk)", "⬆️ بازیابی (پنل ری‌استارت می‌شود)": "⬆️ Restore (the panel restarts)", "🤖 ربات و هشدار تلگرام": "🤖 Telegram bot & alerts", "توکن ربات": "Bot token", "پسفریز بکاپ خودکار": "Automatic backup passphrase", "ساعت بکاپ روزانه (۰ تا ۲۳)": "Daily backup hour (0 to 23)", "قطع/وصل تانل": "Tunnel down/up", "۹۰٪ و پر شدن حجم": "90% and quota full", "نزدیک/پایان انقضا": "Expiry near/reached", "فشار CPU/RAM": "High CPU/RAM load", "بکاپ روزانه به تلگرام": "Daily backup to Telegram", "📨 پیام آزمایشی": "📨 Test message", "🔎 پیدا کردن Chat ID": "🔎 Find Chat ID", "💾 ارسال بکاپ همین حالا": "💾 Send a backup now", "ℹ️ نحوه‌ی کار": "ℹ️ How it works", "رمز باید حداقل ۸ کاراکتر و غیر از admin باشد": "The password must be at least 8 characters and not 'admin'", "تکرار رمز یکسان نیست": "The passwords do not match", "تلاش‌های ناموفق زیاد؛ ۵ دقیقه صبر کنید": "Too many failed attempts; wait 5 minutes", "نام کاربری یا رمز عبور اشتباه است": "Wrong username or password", "پورت‌ها ذخیره شد": "Ports saved", "BadVPN به‌روز شد": "BadVPN updated", "نام کاربری یا رمز جدید را وارد کنید": "Enter a new username or password", "مشخصات ورود تغییر کرد": "Login details changed", "IP و رمز سرور جدید را وارد کن": "Enter the IP and password of the new server", "گواهی جدید فعال شد (اتصال‌های بعدی از آن استفاده می‌کنند)": "New certificate activated (new connections will use it)", "پسفریز حداقل ۶ کاراکتر": "The passphrase must be at least 6 characters", "فایل بکاپ را انتخاب کن": "Choose the backup file", "پسفریز را وارد کن": "Enter the passphrase", "بازیابی تنظیمات و کاربران فعلی را بازنویسی می‌کند. ادامه؟": "Restore will overwrite the current settings and users. Continue?", "ذخیره شد": "Saved", "پیام ارسال شد": "Message sent", "ارسال نشد: توکن/Chat ID یا دسترسی به تلگرام (مستقیم و از مسیر تانل) را بررسی کن": "Not sent: check the token/Chat ID or the connection to Telegram (direct and through the tunnel)", "پیامی پیدا نشد. اول به ربات پیام /start بده و دوباره امتحان کن": "No message found. First send /start to the bot, then try again", "بکاپ به تلگرام ارسال شد": "Backup sent to Telegram", "نام قالب:": "Template name:", "پیشوند نام را وارد کن": "Enter a name prefix", "⏳ در حال ساخت...": "⏳ Creating...", "لینک هنوز ساخته نشده؛ چند ثانیه بعد دوباره امتحان کن": "The link has not been created yet; try again in a few seconds", "QR در دسترس نیست": "QR unavailable", "ری‌استارت شد؛ چند ثانیه بعد وضعیت را ببین": "Restarted; check the status in a few seconds", "تانل حذف شود؟ اکانت‌های تانل به «مستقیم» تبدیل می‌شوند.": "Remove the tunnel? Tunnel accounts will become “Direct”.", "✔ تانل برقرار شد. در «ساخت کاربر» برای Out گزینه‌ی «سرور ۲» را انتخاب کن.": "✔ The tunnel is up. In “Create new user” choose “Server 2” for Out.", "✖ نصب ناموفق بود؛ تغییری روی کاربران فعلی اعمال نشد.": "✖ Installation failed; no change was made to existing users.", "تانل سالم است": "Tunnel is healthy", "بررسی ابزارهای لازم": "Checking the required tools", "ساخت کلید SSH مخصوص تانل": "Creating the tunnel's SSH key", "تست ورود با کلید": "Testing the key login", "آماده‌سازی سرور مقصد (PermitTunnel / فوروارد / NAT)": "Preparing the exit server (PermitTunnel / forwarding / NAT)", "راه‌اندازی تانل روی این سرور": "Starting the tunnel on this server", "انتظار برای برقراری تانل": "Waiting for the tunnel to come up", "تست خروجی اینترنت از مسیر تانل": "Testing internet access through the tunnel", "خطای داخلی": "Internal error", "رمز عبور یا نام کاربری اشتباه است (wrong password/user)": "Wrong password or username", "کاربر باید root باشد (برای ساخت کارت شبکه تانل)": "The user must be root (needed to create the tunnel network device)", "کلید SSH روی سرور مقصد نصب شد (رمز ذخیره نمی‌شود)": "SSH key installed on the exit server (the password is not stored)", "PermitTunnel + ip_forward + NAT روی سرور مقصد فعال شد": "PermitTunnel + ip_forward + NAT enabled on the exit server", "تانل برقرار است ولی تست اینترنت از مسیر تانل جواب نداد (سرور مقصد اینترنت دارد؟)": "The tunnel is up but the internet test through it got no answer (does the exit server have internet?)", "📋 لینک اشتراک (برای برنامه‌ها)": "📋 Subscription link (for apps)", "📋 متن ساده": "📋 Plain-text list", "📋 لینک SSH": "📋 SSH link", "📋 لینک SSH (base64)": "📋 SSH link (base64 login)", "🔗 باز کردن صفحه": "🔗 Open the page", "اگر برنامه‌ی تانل لینک را نپذیرفت، یکی از حالت‌های دیگر را امتحان کن. برنامه‌هایی که گواهی self-signed را رد می‌کنند به گواهی معتبر نیاز دارند، یا لینک اشتراک را روی HTTP ساده فعال کن (تنظیمات ← HTTPS).": "If a tunnel app does not accept the link, try one of the other formats. Apps that reject a self-signed certificate need a valid certificate, or enable the subscription link over plain HTTP (Settings → HTTPS).", "اجازه‌ی لینک اشتراک روی HTTP ساده (برای برنامه‌هایی که گواهی self-signed را نمی‌پذیرند)": "Allow the subscription link over plain HTTP (for apps that do not accept a self-signed certificate)", "⚠️ رمز اکانت داخل لینک است و روی HTTP ساده در مسیر قابل شنود است. فقط در صورت نیاز روشن کن؛ بقیه‌ی پنل همیشه HTTPS می‌ماند.": "⚠️ The account password is inside the link and can be sniffed on the way over plain HTTP. Turn it on only if you need it; the rest of the panel always stays HTTPS.", "🔒 TLS و دامنه": "🔒 TLS & Domain", "نوع اتصال": "Connection type", "فقط TLS": "TLS only", "🔒 SSH روی TLS": "🔒 SSH over TLS", "فعال‌سازی SSH روی TLS": "Enable SSH over TLS", "پورت(های) TLS اکانت‌های معمولی (با کاما جدا کن)": "TLS port(s) for normal accounts (comma-separated)", "پورت(های) TLS اکانت‌های تانل": "TLS port(s) for tunnel accounts", "💾 ذخیره‌ی پورت‌ها": "💾 Save ports", "📜 گواهی فعلی": "📜 Current certificate", "↩️ بازگشت به گواهی self-signed": "↩️ Back to a self-signed certificate", "🌍 دامنه و گواهی (یک‌کلیک)": "🌍 Domain and certificate (one click)", "منبع دامنه": "Domain source", "دامنه‌ی رایگان (خودکار)": "Free domain (automatic)", "دامنه‌ی خودم را دارم": "I have my own domain", "ایمیل (اختیاری؛ برای هشدار انقضا از Let's Encrypt)": "E-mail (optional; Let's Encrypt expiry warnings)", "سرویس دامنه‌ی رایگان": "Free-domain service", "sslip.io — بدون ثبت‌نام": "sslip.io — no sign-up", "nip.io — بدون ثبت‌نام": "nip.io — no sign-up", "DuckDNS — زیردامنه‌ی ثابت (حساب رایگان لازم است)": "DuckDNS — fixed sub-domain (free account needed)", "سرویس wildcard-DNS دیگر (خودت وارد کن)": "Another wildcard-DNS service (enter it yourself)", "نام زیردامنه در DuckDNS": "DuckDNS sub-domain name", "توکن DuckDNS": "DuckDNS token", "پسوند سرویس (مثلاً sslip.io)": "Service suffix (e.g. sslip.io)", "دامنه‌ی شما": "Your domain", "⚡ دریافت دامنه و گواهی": "⚡ Get domain and certificate", "⏳ در حال دریافت...": "⏳ Working...", "⬆️ آپلود گواهی دلخواه (PEM)": "⬆️ Upload your own certificate (PEM)", "دامنه‌ی این گواهی (برای لینک‌ها و SNI)": "Domain of this certificate (used in links and SNI)", "🔒 رفتن به تب TLS و دامنه": "🔒 Go to the TLS & Domain tab", "پنل روی همین پورت HTTPS است (آدرس http قدیمی خودکار به https می‌رود). گواهی و دامنه در تب «TLS و دامنه» مدیریت می‌شود (یک گواهی برای HTTPS پنل و SSH روی TLS)؛ گواهی پیش‌فرض self-signed است و مرورگر هشدار می‌دهد.": "The panel uses HTTPS on this same port (an old http address redirects to https automatically). The certificate and domain are managed in the “TLS & Domain” tab (one certificate for the panel's HTTPS and for SSH over TLS); the default certificate is self-signed and the browser shows a warning.", "خاموش": "Off", "🟢 فعال": "🟢 Active", "🔴 سرویس بالا نیست": "🔴 Service is not running", "دامنه را وارد کن": "Enter the domain", "به گواهی self-signed برگردیم؟ دامنه‌ی فعلی پاک می‌شود.": "Go back to a self-signed certificate? The current domain will be cleared.", "معمولی + TLS": "Normal + TLS", "فقط معمولی": "Normal only", "🔄 تمدید گواهی": "🔄 Renew certificate", "گواهی همین حالا از Let's Encrypt دوباره صادر شود؟ (تمدید خودکار هم هر روز بررسی می‌شود؛ این دکمه برای تمدید فوری است.)": "Re-issue the certificate from Let's Encrypt right now? (Automatic renewal is also checked every day; this button is for an immediate renewal.)", "حداکثر اتصال هم‌زمان از هر IP روی پورت‌های TLS (۰ = بدون محدودیت)": "Max simultaneous connections per IP on the TLS ports (0 = no limit)", "حالت آزمایشی Let's Encrypt (staging): برای امتحان کردن مراحل بدون مصرف سقف؛ گواهی آن معتبر نیست": "Let's Encrypt test mode (staging): to try the steps without using the rate limit; its certificate is not trusted", "📋 مشخصات TLS (ورود دستی)": "📋 TLS details (manual entry)", "نوع تانل": "Tunnel type", "WireGuard — سریع (UDP، پیشنهادی)": "WireGuard — fast (UDP, recommended)", "SSH — سازگار (TCP، کندتر)": "SSH — compatible (TCP, slower)", "⬆️ به‌روزرسانی سرور مقصد": "⬆️ Update exit server", "🛡️ آدرس‌های مجاز برای ورود به پنل": "🛡️ Addresses allowed to open the panel", "فقط این آدرس‌ها (یا محدوده‌ها مثل 203.0.113.0/24) به پنل می‌رسند؛ خالی یعنی همه. هر آدرس در یک خط یا جدا با ویرگول. آدرس فعلی خودت باید در لیست باشد. لینک‌های اشتراک کاربران همیشه باز می‌مانند.": "Only these addresses (or ranges such as 203.0.113.0/24) can reach the panel; empty means everybody. One address per line or separated by commas. Your own current address must be in the list. Users' subscription links always stay reachable.", "ذخیره‌ی آدرس‌های مجاز": "Save allowed addresses", "اگر قفل شدی، روی سرور بزن: ": "If you lock yourself out, run on the server: ", "اگر قفل شدی، روی سرور بزن:": "If you lock yourself out, run on the server:", "🎮 Game Profile (پینگ پایدار)": "🎮 Game Profile (stable ping)", "فعال‌سازی Game Profile": "Enable Game Profile", "تنظیمات OpenSSH (اختیاری)": "OpenSSH settings (optional)", "اعمال Compression no، UseDNS no و IPQoS lowdelay روی OpenSSH": "Apply Compression no, UseDNS no and IPQoS lowdelay to OpenSSH", "اعمال روی OpenSSH (sshd را reload می‌کند)": "Apply to OpenSSH (reloads sshd)", "Send buffer (بایت، ۰ = پیش‌فرض)": "Send buffer (bytes, 0 = default)", "فقط تنظیمات صف و ارسال همین سرور را برای تأخیر کمتر عوض می‌کند: fq به‌جای صف پیش‌فرض، BBR، tcp_notsent_lowat=16384 و tcp_slow_start_after_idle=0. مقدارهای قبلی ذخیره می‌شوند و با خاموش کردن دقیقاً برمی‌گردند. این تنظیمات جیتر مسیر اپراتور گوشی تا سرور را درست نمی‌کنند؛ برای تشخیص آن از «مانیتور شبکه» استفاده کن.": "Only changes this server's queue and sending settings to lower latency: fq instead of the default queue, BBR, tcp_notsent_lowat=16384 and tcp_slow_start_after_idle=0. The previous values are saved and restored exactly when you turn it off. These settings cannot fix jitter on the mobile operator path between the phone and the server; use the network monitor to tell the two apart.", "Compression no و UseDNS no در sshd فقط به‌صورت سراسری ممکن‌اند و روی همه‌ی پورت‌های SSH (پورت اصلی شما هم) اثر می‌گذارند. IPQoS lowdelay فقط روی پورت‌های SSH همین پنل اعمال می‌شود. اعمال، sshd را reload می‌کند (نشست‌های باز قطع نمی‌شوند). Dropbear به این تنظیمات ربطی ندارد.": "In sshd, Compression no and UseDNS no can only be global, so they also apply to every other SSH port (your main port included). IPQoS lowdelay is applied only to this panel's SSH ports. Applying reloads sshd (open sessions are not dropped). Dropbear is not affected by these settings.", "فقط رمزهای سبک chacha20-poly1305 و aes128-gcm (روی همه‌ی پورت‌های OpenSSH؛ کلاینت‌های قدیمی ممکن است وصل نشوند)": "Only the light ciphers chacha20-poly1305 and aes128-gcm (on all OpenSSH ports; old clients may fail to connect)", "🎮 Game (پورت جدا)": "🎮 Game (own port)", "Game DB 1 (اکانت‌های Game)": "Game DB 1 (Game accounts)", "🛰️ مانیتور شبکه": "🛰️ Network monitor", "فعال‌سازی پایش پینگ": "Enable ping monitoring", "هدف‌ها (حداکثر ۳، با ویرگول)": "Targets (up to 3, comma separated)", "میانگین RTT به میلی‌ثانیه (۱۲ ساعت گذشته)؛ هر خط یک هدف": "Mean RTT in milliseconds (last 12 hours); one line per target", "پکت‌لاس به درصد": "Packet loss in percent", "نشست‌های متصل (RTT از TCP همین سرور)": "Connected sessions (RTT from this server's TCP stack)", "پینگ از همین سرور به هدف‌ها (هر دقیقه ۱۰ بسته). این مسیر «سرور تا هدف» را می‌سنجد و مسیر گوشی تا سرور را نشان نمی‌دهد؛ برای آن جدول نشست‌ها در پایین (RTT از TCP همین سرور) را ببین. جیتر = میانگین اختلاف پاسخ‌های پشت‌سرهم.": "Ping from this server to the targets (10 packets per minute). This measures server-to-target, not the phone-to-server path; for that, see the sessions table below (RTT from this server's own TCP stack). Jitter = mean absolute difference between consecutive replies.", "تعداد IP همزمان": "Concurrent IPs", "UDP MTU: دیتاگرامی بزرگ‌تر از این مقدار، کل نشست UDPGW (همه‌ی جریان‌های UDP آن کلاینت) را قطع می‌کند و بازی وارد لابی نمی‌شود؛ ۱۵۰۰ پیشنهاد می‌شود چون بازی‌ها تا حدود ۱۴۷۲ بایت می‌فرستند.": "UDP MTU: a datagram larger than this resets the whole UDPGW session (every UDP flow of that client) and the game cannot enter the lobby; 1500 is recommended because games send up to about 1472 bytes.", "جریان‌های UDP خروجی (UDPGW، زنده)": "Outgoing UDP flows (UDPGW, live)", "وقتی بازی را باز می‌کنی اینجا می‌بینی بازی UDP می‌فرستد یا نه و سرور بازی جواب می‌دهد یا نه. اگر بازی پینگ نشان نمی‌دهد: «بدون جواب» یعنی بسته رفته ولی جوابی برنگشته؛ نبودن جریان یعنی بازی اصلاً UDP از UDPGW نمی‌فرستد (مثلاً UDPGW در کلاینت خاموش است یا بازی پینگ را با ICMP می‌سنجد که از SSH عبور نمی‌کند).": "When you open the game you can see here whether it sends UDP and whether the game server answers. If the game shows no ping: \"no reply\" means packets went out and nothing came back; no flows at all means the game sends no UDP through UDPGW (for example UDPGW is off in the client, or the game measures ping with ICMP, which cannot pass through SSH).", "ثبت ترافیک UDP (برای وقتی جدول بالا کار نمی‌کند)": "Record UDP traffic (for when the table above does not work)", "دکمه را بزن و در همین ۸ ثانیه در بازی وارد لابی یا مچ شو. برای هر مقصد می‌شمارد چند بسته رفت و چند بسته برگشت؛ فقط سرآیند بسته‌ها خوانده می‌شود، نه محتوا. DNS جدا شمرده می‌شود.": "Press the button and, during these 8 seconds, enter the lobby or a match in the game. For each destination it counts how many packets went out and how many came back; only packet headers are read, never the content. DNS is counted separately.", "ثبت ۸ ثانیه ترافیک UDP": "Record 8 s of UDP traffic", "🐚 Snell (پروتکل Surge)": "🐚 Snell (Surge protocol)", "یک پراکسی جدا از SSH با یک کلید مشترک (PSK) برای همه. حساب جدا، حجم و تاریخ انقضا برای هر کاربر ندارد. کلاینت لازم دارد: Surge، Shadowrocket، Stash یا Loon (Amnezia/HTTP Injector با آن کار نمی‌کنند). فایل snell-server بسته‌متن است و موقع نصب از سرور خود Surge دانلود می‌شود. به SSH و Dropbear دست نمی‌زند.": "A proxy separate from SSH with one shared key (PSK) for everyone: no per-user account, quota or expiry. Needs a client: Surge, Shadowrocket, Stash or Loon (Amnezia/HTTP Injector do not work with it). snell-server is closed source and is downloaded from Surge's own server at install time. It does not touch SSH or Dropbear.", "نصب Snell": "Install Snell", "کلید جدید (PSK)": "New key (PSK)", "فعال‌سازی": "Enable", "کلیدها (پورت + PSK)": "Keys (port + PSK)", "هر کلید یک پورت و یک PSK جدا دارد و فقط به یک اکانت داده می‌شود (Snell کاربر ندارد؛ حجم و زمان هر اکانت از همین کلید شمرده می‌شود). اول کلید بساز، بعد هنگام ساخت کاربر یکی از کلیدهای آزاد را انتخاب کن.": "Every key has its own port and PSK and is given to one account only (Snell has no users; each account's volume and time are counted from its key). Create keys first, then pick a free one when creating a user.", "ساخت کلید": "Create key", "ویرایش اکانت Snell": "Edit Snell account", "کلید (پورت + PSK)": "Key (port + PSK)", "بدون انقضا": "No expiry", "دانلود فایل:": "Download file:", "همه (v1–v5 کنار هم)": "All (v1-v5 side by side)", "ویرایش اکانت AmneziaWG": "Edit AmneziaWG account", "کلید جدید برای دستگاه (کانفیگ باید دوباره وارد شود)": "New key for the device (the config must be imported again)", "🛡️ AmneziaWG 3.1 (VPN کامل روی UDP)": "🛡️ AmneziaWG 3.1 (full VPN over UDP)", "WireGuard با ترافیک مبهم‌شده. همهٔ ترافیک گوشی (UDP، پینگ بازی و ICMP) را می‌برد. هر اکانت یک کلید و یک آدرس خودش را دارد و حجم و تاریخ انقضایش شمرده می‌شود؛ هر کلید فقط برای یک دستگاه است (برای دستگاه دوم یک اکانت دیگر بساز). کلاینت باید AmneziaWG با پشتیبانی همین نسخه باشد (۳.۱ یا ۲.۰). نصب فقط با فشردن دکمه انجام می‌شود و به SSH، Dropbear و Snell دست نمی‌زند.": "WireGuard with obfuscated traffic. It carries all of the phone's traffic (UDP, game ping and ICMP). Every account has its own key and address, and its volume and expiry are counted; a key is for one device only (make another account for a second device). The client must be AmneziaWG with support for the same version (3.1 or 2.0). Installation only happens when you press the button and does not touch SSH, Dropbear or Snell.", "نصب AmneziaWG": "Install AmneziaWG", "⚠️ پیش‌نیاز مهم: کرنل ۶.۷ یا بالاتر (برای پروفایل ۳.۱)": "⚠️ Important prerequisite: kernel 6.7 or newer (for the 3.1 profile)", "نسخهٔ کرنل لازم: ۶.۷ یا بالاتر. با دستور uname -r نسخهٔ فعلی کرنل سرور را ببین (مثلاً 5.15.0-204-generic یعنی کرنل ۵.۱۵ و کافی نیست).": "Kernel version needed: 6.7 or newer. See the server's current kernel with uname -r (for example 5.15.0-204-generic means kernel 5.15 and is not enough).", "نسخه‌هایی که از اوبونتو می‌گیری (از حافظه؛ قبل از نصب با apt-cache policy ببین): اوبونتو ۲۲.۰۴ با بستهٔ HWE معمولاً کرنل ۶.۸؛ اوبونتو ۲۴.۰۴ کرنل پیش‌فرضش ۶.۸ است و نیازی به ارتقا ندارد؛ اوبونتو ۲۰.۰۴ بالاتر از ۵.۱۵ ندارد (پروفایل ۲.۰ را بگیر).": "Versions you get from Ubuntu (from memory; check with apt-cache policy before installing): Ubuntu 22.04 with the HWE package usually gets kernel 6.8; Ubuntu 24.04's default kernel is 6.8 and needs no upgrade; Ubuntu 20.04 has nothing above 5.15 (use the 2.0 profile).", "اگر کرنل کمتر است، یا کرنل را دستی ارتقا بده و سرور را خودت و آگاهانه ری‌استارت کن (پنل هرگز ری‌استارت نمی‌کند)، یا پروفایل ۲.۰ را انتخاب کن. ری‌استارت، SSH و Dropbear و Snell و پنل را ۱ تا ۳ دقیقه قطع می‌کند؛ قبلش به کنسول پنل هاست دسترسی داشته باش (کرنل قبلی در GRUB می‌ماند و راه برگشت است).": "If the kernel is older, either upgrade it by hand and restart the server yourself, knowingly (the panel never restarts it), or choose the 2.0 profile. A restart cuts SSH, Dropbear, Snell and the panel for 1 to 3 minutes; have access to your host's console first (the old kernel stays in GRUB as a way back).", "دستورهای نصب کرنل برای اوبونتو ۲۲.۰۴ (به ترتیب):": "Kernel install commands for Ubuntu 22.04 (in order):", "بعد از ری‌استارت: uname -r باید ۶.۷ یا بالاتر باشد؛ سپس همین تب، پروفایل ۳.۱، «فعال‌سازی». دستور dkms status قبل از ری‌استارت باید ماژول amneziawg را برای کرنل جدید نشان بدهد؛ اگر نشان نداد ری‌استارت نکن.": "After the restart: uname -r must show 6.7 or newer; then this tab, profile 3.1, \"Enable\". Before the restart dkms status must show the amneziawg module for the new kernel; if it does not, do not restart.", "ویرایش اکانت Reality": "Edit Reality account", "UUID جدید (لینک و کانفیگ باید دوباره وارد شود)": "New UUID (the link and config must be imported again)", "نصب Xray": "Install Xray", "فعال‌سازی خودکار": "Enable (automatic)", "تعداد IP همزمان (۰ = نامحدود)": "Simultaneous IPs (0 = unlimited)", "VLESS با Reality و XTLS-Vision: ترافیک شبیه اتصال TLS واقعی به یک سایت معروف است و روی TCP کار می‌کند. «فعال‌سازی» خودکار بهترین تنظیم را می‌سازد: پورت آزاد (اول ۴۴۳)، سریع‌ترین سایت پوششی که از خود سرور با TLS 1.3 و HTTP/2 جواب می‌دهد، و کلیدهای تازه. هر اکانت یک UUID دارد و حجم و تاریخ انقضایش شمرده می‌شود. تعداد IP همزمان هر اکانت قابل تنظیم است (۰ = نامحدود): IPهای اضافهٔ جدیدتر ۵ دقیقه بلاک می‌شوند؛ این از لاگ دسترسی Xray و جدول اتصال سرور خوانده می‌شود. نصب فقط با فشردن دکمه انجام می‌شود و به SSH، Dropbear، Snell و AmneziaWG دست نمی‌زند.": "VLESS with Reality and XTLS-Vision: the traffic looks like a real TLS connection to a well-known site and runs over TCP. The automatic \"Enable\" builds the best setup: a free port (443 first), the fastest camouflage site that answers with TLS 1.3 and HTTP/2 from the server itself, and fresh keys. Every account has a UUID and its volume and expiry are counted. The number of simultaneous client IPs per account can be set (0 = unlimited): extra, newer IPs are blocked for 5 minutes; this is read from Xray's access log and the server's connection table. Installation only happens when you press the button and does not touch SSH, Dropbear, Snell or AmneziaWG.", "ویرایش اکانت MTProto": "Edit MTProto account", "رمز (secret) جدید؛ لینک باید دوباره وارد شود": "New secret; the link must be imported again", "✈️ MTProto تلگرام": "✈️ Telegram MTProto", "✈️ پروکسی MTProto تلگرام (Telemt)": "✈️ Telegram MTProto proxy (Telemt)", "فقط MTProto با Fake-TLS (بدون SOCKS5 و بدون وب). هر اکانت یک secret جدا دارد و حجم، تاریخ انقضا و تعداد IP همزمان را خود Telemt اعمال می‌کند. «فعال‌سازی» پورت آزاد و دامنهٔ پوششی را خودکار انتخاب می‌کند. لینک اکانت را در تلگرام باز کن.": "MTProto with Fake-TLS only (no SOCKS5, no web). Every account has its own secret, and Telemt itself enforces the volume, the expiry date and the simultaneous-IP limit. “Enable” picks a free port and the cover domain automatically. Open an account's link in Telegram.", "نصب Telemt": "Install Telemt"}, ENP=[["ویرایش: {0}", "Edit: {0}"], ["پورت‌های فعال sshd: {0} (پورت‌هایی که بیرون از پنل تعریف شده‌اند، مثل پورت اصلی شما، دست نمی‌خورند)", "Active sshd ports: {0} (ports defined outside the panel, such as your own main port, are never touched)"], ["دسترس‌پذیری ۲۴ ساعت: {0}٪ · میانگین تأخیر: {1} ms · {2} نمونه قطع", "24 h availability: {0}% · average latency: {1} ms · {2} samples down"], ["بازیابی انجام شد ({0} کاربر). پنل چند ثانیه دیگر ری‌استارت می‌شود؛ دوباره وارد شو.", "Restore finished ({0} users). The panel restarts in a few seconds; log in again."], ["ارسال نشد: {0}", "Not sent: {0}"], ["قالب «{0}» حذف شود؟", "Delete template “{0}”?"], ["{0} اکانت با پیشوند {1} ساخته شود؟", "Create {0} accounts with prefix {1}?"], ["تانل سالم است. IP خروجی: {0}", "The tunnel is healthy. Exit IP: {0}"], ["تانل حذف شد. اکانت‌های تبدیل‌شده به مستقیم: {0}", "Tunnel removed. Accounts converted to Direct: {0}"], ["اتصال به {0}:{1} با رمز و نصب کلید", "Connecting to {0}:{1} with the password and installing the key"], ["اتصال SSH برقرار نشد: {0}", "SSH connection failed: {0}"], ["ورود با کلید ناموفق: {0}", "Key login failed: {0}"], ["تداخل پورت روی این سرور رفع شد: {0}", "Port conflicts on this server were fixed: {0}"], ["تانل بالا نیامد: {0}", "The tunnel did not come up: {0}"], ["IP خروجی تانل: {0}", "Tunnel exit IP: {0}"]], HT={"tnNote": "The password is only used to install an SSH key and is not stored; after that the link uses the key.<br>⚠️ If you prefer not to type the server's password into the web page, run this in a terminal on this server:<br><code dir=\"ltr\">sshplus-tunnel-setup IP_SERVER [PORT] [USER]</code>", "biNote": "When creating an account the admin has two choices, <bdi dir=\"ltr\"><b>In</b></bdi> and <bdi dir=\"ltr\"><b>Out</b></bdi>: <bdi dir=\"ltr\"><b>In</b></bdi> is which server's IP the user connects to and <bdi dir=\"ltr\"><b>Out</b></bdi> is which server's IP the user reaches the internet with. All four combinations (<span dir=\"ltr\">1→1</span>, <span dir=\"ltr\">1→2</span>, <span dir=\"ltr\">2→1</span>, <span dir=\"ltr\">2→2</span>) are active and UDPGW (games/calls) works on all of them. No separate mode needs to be configured.", "how": "<bdi dir=\"ltr\"><b>In</b></bdi> is the server whose IP the user connects to and <bdi dir=\"ltr\"><b>Out</b></bdi> is the server whose IP is seen on the internet. “Server 1” is this server and “Server 2” is the tunnel server.<br>\n    1) When <bdi dir=\"ltr\"><b>Out</b></bdi> is “Server 2”, the traffic goes through the tunnel. This account works on the <b>SSH (OpenSSH)</b> ports and the <b>tunnel Dropbear</b> ports; the normal Dropbear ports are only for accounts whose <bdi dir=\"ltr\"><b>Out</b></bdi> is “Server 1”. Ports can be changed in the Settings tab.<br>\n    2) When <bdi dir=\"ltr\"><b>In</b></bdi> is “Server 2”, this server's ports are opened on server 2 and forwarded through the tunnel to this server. Port 22 and any port server 2 itself listens on are never touched, so admin access to both servers and to the panel always stays open. The firewall of server 2 must allow these ports and the real IP of the user is not visible on this server.<br>\n    3) If the tunnel goes down, every path that goes through it is <b>blocked</b> (instead of leaking out through the direct IP). It reconnects automatically.<br>\n    4) UDPGW (games/calls) works on all four combinations. When <bdi dir=\"ltr\"><b>Out</b></bdi> is “Server 2” it goes through the tunnel. The client keeps using <span dir=\"ltr\">127.0.0.1:7300</span>.<br>\n    5) The tunnel runs over SSH (TCP); for better speed keep BBR on for both servers.", "tgNote": "First create a bot in Telegram with @BotFather and paste the token here; then send <span dir=\"ltr\">/start</span> to the bot and press “Find Chat ID”. If Telegram cannot be reached from this server, the panel automatically sends through the tunnel.", "tgCmd": "Bot commands (only from the configured Chat ID): <span dir=\"ltr\">/status /users /online /backup</span>", "tlsNote": "SSH is wrapped inside a TLS connection, for apps or networks that want TLS/SNI.<br>• A “Normal only” account cannot log in on a TLS port, and a “TLS only” account cannot log in on the plain Dropbear ports.<br>• A “TLS only” account is also refused on the OpenSSH ports (such as 22); “Normal only” and “Both” accounts can log in there.<br>• Tunnel accounts have their own TLS port (they exit through the tunnel).<br>• The <span dir=\"ltr\">ssh://</span> link format for TLS is not standardised; if your app does not accept it, enter the address, port and SNI by hand.", "tlsShared": "This same certificate and domain are also used for the panel's own HTTPS; nothing else needs to be set up elsewhere."};
const FAre=/[؀-ۿ]/, nrm=s=>String(s).replace(/\s+/g," ").trim(), ATTRS=["placeholder","title","aria-label"];
const PATRE=ENP.map(p=>new RegExp("^"+nrm(p[0]).split(/(\{\d+\})/).map(x=>/^\{\d+\}$/.test(x)?"(.+?)":x.replace(/[.*+?^$()|[\]\\]/g,"\\$&")).join("")+"$","s"));
function tr(s){
  const k=nrm(s); if(!FAre.test(k)) return null;
  const r=EN[k]; if(r!==undefined) return r;
  for(let i=0;i<PATRE.length;i++){const m=k.match(PATRE[i]); if(m) return ENP[i][1].replace(/\{(\d+)\}/g,(_,j)=>m[+j+1])}
  return null;
}
const inTH=n=>{for(let e=n.parentElement;e;e=e.parentElement){if(e.dataset&&e.dataset.th)return true}return false};
function trText(n){
  const v=n.nodeValue; if(!FAre.test(v)) return; const e=tr(v); if(e===null) return;
  n.__fa=v; n.__en=v.match(/^\s*/)[0]+e+v.match(/\s*$/)[0]; n.nodeValue=n.__en;
}
function trEl(el){ATTRS.forEach(a=>{const v=el.getAttribute(a); if(v&&FAre.test(v)){const e=tr(v); if(e!==null){el["__fa_"+a]=v; el.setAttribute(a,e)}}})}
function trTree(root){
  if(root.nodeType===3){ if(!inTH(root)) trText(root); return }
  if(root.nodeType!==1||/^(SCRIPT|STYLE)$/.test(root.tagName)) return;
  if(root.dataset&&root.dataset.th&&HT[root.dataset.th]!==undefined){ if(root.__fa===undefined) root.__fa=root.innerHTML; root.innerHTML=HT[root.dataset.th]; return }
  trEl(root); Array.from(root.childNodes).forEach(trTree);
}
function revert(){
  document.querySelectorAll("[data-th]").forEach(el=>{if(el.__fa!==undefined){el.innerHTML=el.__fa; el.__fa=undefined}});
  const w=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT); let n;
  while((n=w.nextNode())){if(n.__fa!==undefined&&n.nodeValue===n.__en) n.nodeValue=n.__fa; n.__fa=undefined}
  document.querySelectorAll("*").forEach(el=>ATTRS.forEach(a=>{if(el["__fa_"+a]!==undefined){el.setAttribute(a,el["__fa_"+a]); el["__fa_"+a]=undefined}}));
}
const MOopt={childList:true,subtree:true,characterData:true,attributes:true,attributeFilter:ATTRS};
const MO=new MutationObserver(ms=>{
  if(LANG!=="en") return; MO.disconnect();
  try{ms.forEach(m=>{
    if(m.type==="childList") m.addedNodes.forEach(trTree);
    else if(m.type==="characterData"){const n=m.target; if(n.nodeValue!==n.__en&&!inTH(n)){n.__fa=undefined; trText(n)}}
    else if(m.type==="attributes") trEl(m.target);
  })}finally{MO.observe(document.body,MOopt)}
});
const _al=window.alert.bind(window), _cf=window.confirm.bind(window), _pr=window.prompt.bind(window);
const trMsg=m=>{if(LANG!=="en") return m; const e=tr(String(m)); return e===null?m:e};
window.alert=m=>_al(trMsg(m)); window.confirm=m=>_cf(trMsg(m)); window.prompt=(m,d)=>_pr(trMsg(m),d);
function setLang(l,init){
  LANG=l; try{localStorage.setItem("lang",l)}catch(e){}
  const h=document.documentElement; h.lang=l; h.dir=l==="en"?"ltr":"rtl";
  MO.disconnect();
  if(l==="en"){trTree(document.body); MO.observe(document.body,MOopt)} else revert();
  document.querySelectorAll(".langBtn").forEach(b=>b.textContent=l==="en"?"FA":"EN");
  if(!init&&tok&&$("lBox").classList.contains("hid")){
    load(1); if(!$("secT").classList.contains("hid")) loadTun(); if(!$("secL").classList.contains("hid")) loadTls(true); if(!$("secH").classList.contains("hid")){loadHist();loadNet();loadUdp()} if(!$("secN").classList.contains("hid")) loadSnell(); if(!$("secW").classList.contains("hid")) loadAwg(); if(!$("secR").classList.contains("hid")) loadRl(); if(!$("secS").classList.contains("hid")){loadCert();loadTg()}
  }
}
function toggleLang(){setLang(LANG==="en"?"fa":"en")}
const esc=s=>String(s==null?"":s).replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
let tnCfg={};
function lsGet(k){try{return localStorage.getItem(k)}catch(e){return null}}      // storage can be blocked (private mode, site data off, in-app browsers): the panel must still work for the session
function lsSet(k,v){try{localStorage.setItem(k,v)}catch(e){}}
function lsDel(k){try{localStorage.removeItem(k)}catch(e){}}
let stLast={}, tok=lsGet("tok")||"", ul=[], pCfg={ssh:22,ssh2:0,db:[]}, bv={}, bbrOn=false, lastSig="", tlsB={}, tlsS={};
function swTab(t){
  const T={c:"secC",k:"secK",u:"secU",t:"secT",l:"secL",h:"secH",n:"secN",w:"secW",g:"secG",y:"secY",r:"secR",m:"secM",s:"secS"}, B={c:"bTabC",k:"bTabK",u:"bTabU",t:"bTabT",l:"bTabL",h:"bTabH",n:"bTabN",w:"bTabW",g:"bTabG",y:"bTabY",r:"bTabR",m:"bTabM",s:"bTabS"};
  Object.keys(T).forEach(k=>{$(T[k]).classList.toggle("hid",k!==t); $(B[k]).classList.toggle("act",k===t)});
  if(t==="t") loadTun();
  if(t==="l") loadTls(true);
  if(t==="h"){loadHist();loadNet();loadUdp()}
  if(t==="n") loadSnell();
  if(t==="w") loadAwg();
  if(t==="g") loadWgu();
  if(t==="y") loadHy();
  if(t==="r") loadRl();
  if(t==="m") loadMtp();
  if(t==="k") loadCk();
  if(t==="s"){loadCert();loadTg()}
}
function srvName(v){return v==="B"?"S2":"S1"}
function revMap(){const m={};(tnCfg.rev_map||[]).forEach(r=>{m[r.a]=r.b});return m}
function routeBadge(x){
  const inH=x.en==="B"?(tnCfg.host||"S2"):location.hostname, outH=x.tm==="tunnel"?(tnCfg.exit||tnCfg.host||"S2"):location.hostname;
  return `<span class="bdg ${(x.en==="B"||x.tm==="tunnel")?"wn":"ok"}" title="In: ${esc(inH)} | Out: ${esc(outH)}">${srvName(x.en)} → ${srvName(x.tm==="tunnel"?"B":"A")}</span>`+cxBadge(x);
}
function cxBadge(x){
  const c=x.cx||"both", t=c==="game"?L("اکانت Game (پورت جدا)","Game account (own port)"):c==="all"?L("معمولی + TLS + Game","Normal + TLS + Game"):c==="tls"?L("فقط TLS","TLS only"):(c==="normal"?L("فقط معمولی","Normal only"):L("معمولی + TLS","Normal + TLS"));
  return ` <span class="bdg ${c==="both"?"ok":"wn"}" title="${esc(t)}">${c==="game"?"🎮 Game":c==="all"?"N+TLS+🎮":c==="tls"?"TLS":(c==="normal"?"Normal":"N+TLS")}</span>`;
}
function cxRules(p){
  // a game account is direct-only: "Out = server 2" and "game" exclude each other
  const ex=$(p+"ex"), cx=$(p+"cx"), gm=cx.value==="game"||cx.value==="all";
  [...cx.options].filter(o=>o.value==="game"||o.value==="all").forEach(o=>o.disabled=ex.value==="B"); if(gm&&ex.value==="B") ex.value="A";
  if(ex.options[1]) ex.options[1].disabled=!tnCfg.conf||gm;
}
function cxHint(en,cx){
  const w=[];
  if(cx==="game"){
    const g=(pCfg.gdb||[]).join(", ");
    w.push(g?L("🎮 این اکانت فقط روی پورت Game Dropbear وصل می‌شود ("+g+"). پورت جدا فقط وقتی کمک می‌کند که کلاینت ترافیک بازی را با اتصال SSH جدا بفرستد؛ ترافیک UDP بازی داخل UDPGW و یک جریان TCP می‌رود و افت بسته می‌تواند آن را کند کند. پیشنهاد: کاربر همزمان ۲.","🎮 This account connects only on the game Dropbear port ("+g+"). A separate port only helps if the client sends game traffic over a separate SSH connection; UDP game traffic rides UDPGW inside one TCP stream, so packet loss can still slow it. Suggested concurrent users: 2."):L("⚠️ هیچ پورت Game Dropbear تنظیم نشده (تنظیمات سرور > پورت‌ها).","⚠️ No game Dropbear port is set (Server settings > Ports)."));
    return w.join("<br>");
  } if(cx==="all"&&!(pCfg.gdb||[]).length) w.push(L("⚠️ پورت Game Dropbear تنظیم نشده (تنظیمات سرور > پورت‌ها).","⚠️ No game Dropbear port is set (Server settings > ports)."));
  if(cx!=="normal"&&!tlsB.on) w.push(L("⚠️ SSH روی TLS هنوز روشن نیست (تب «TLS و دامنه»)؛ تا آن موقع اکانت «فقط TLS» جایی وارد نمی‌شود.","⚠️ SSH over TLS is not switched on yet (TLS & Domain tab); until then a TLS-only account cannot log in on a Dropbear port."));
  return w.join("<br>");
}
function fillSrv(){
  ["nen","nex","een","eex","bu_en","bu_ex","snEex","awEex","rlEex","snEen","awEen","rlEen"].forEach(id=>{
    const o=$(id).options; o[0].text="سرور ۱"; o[0].title=location.hostname;
    o[1].text=tnCfg.conf?"سرور ۲":"سرور ۲ (تانل نصب نیست)"; o[1].title=tnCfg.host||""; o[1].disabled=!tnCfg.conf;
    if(!tnCfg.conf&&$(id).value==="B") $(id).value="A";
  });
}
function fillPorts(cn,ce){
  const sk=tnCfg.rev_skipped||[];
  cxRules("n"); cxRules("e");
  if(($("ncx").value==="game"||$("ncx").value==="all")&&+$("nl").value<2) $("nl").value=2;

  const mk=(en,ex,cx)=>{
    if(cx==="game"){const g=pCfg.gdb||[]; if(en==="B"){const mp=revMap(); return portOpts([],g.map(p=>mp[p]).filter(Boolean),[])} return portOpts([],g,[])}
    let db=(ex==="B"?(pCfg.tdb||[]):(pCfg.db||[]));
    if(cx==="all") db=db.concat((pCfg.gdb||[]).filter(p=>!db.includes(p)));        // normal ports + the game port
    const tl0=(cx!=="normal"&&tlsB.on)?(ex==="B"?(tlsB.tports||[]):(tlsB.ports||[])):[];
    if(en==="B"){const mp=revMap(), s2=(pCfg.ssh2&&pCfg.ssh2!=22)?[pCfg.ssh2]:[], tl2=tl0.map(p=>mp[p]).filter(Boolean), only2=cx==="tls"&&tl2.length>0; return portOpts(only2?[]:s2.map(p=>mp[p]).filter(Boolean),only2?[]:db.map(p=>mp[p]).filter(Boolean),tl2)}
    const tl=tl0, only=cx==="tls"&&tl.length>0;
    return portOpts(only?[]:((pCfg.ssh_all&&pCfg.ssh_all.length)?pCfg.ssh_all:[22]),only?[]:db,tl);
  };
  const n=cn!==undefined?cn:$("npt").value, e=ce!==undefined?ce:$("ept").value;
  $("npt").innerHTML=mk($("nen").value,$("nex").value,$("ncx").value); $("ept").innerHTML=mk($("een").value,$("eex").value,$("ecx").value);
  $("nCx").innerHTML=cxHint($("nen").value,$("ncx").value); $("eCx").innerHTML=cxHint($("een").value,$("ecx").value);
  if([...$("npt").options].some(o=>o.value===n)) $("npt").value=n;
  if([...$("ept").options].some(o=>o.value===e)) $("ept").value=e;
  const ip=v=>v==="B"?(tnCfg.host||"سرور ۲"):location.hostname, xp=v=>v==="B"?(tnCfg.exit||tnCfg.host||"سرور ۲"):location.hostname;
  const hint=(en,ex)=>L(`کاربر به <b dir="ltr">${esc(ip(en))}</b> وصل می‌شود و با IP <b dir="ltr">${esc(xp(ex))}</b> به اینترنت می‌رسد.`,`The user connects to <b dir="ltr">${esc(ip(en))}</b> and reaches the internet with the IP <b dir="ltr">${esc(xp(ex))}</b>.`);
  $("nHint").innerHTML=hint($("nen").value,$("nex").value); $("eHint").innerHTML=hint($("een").value,$("eex").value);
}
async function api(u,m="GET",b=null){
  const o={method:m,headers:{"Authorization":"Bearer "+tok}};
  if(b){o.headers["Content-Type"]="application/json";o.body=JSON.stringify(b)}
  const r=await fetch(u,o);
  if(r.status===401){lsDel("tok");$("lBox").classList.remove("hid");throw new Error("401")}
  if(r.status===403){const e=await r.clone().json().catch(()=>({})); if(e.err===3){alert(L("آدرس شما در لیست آدرس‌های مجاز پنل نیست.","Your address is not in the panel's allowed list."));throw new Error("403")}}
  const j=await r.json().catch(()=>({}));
  if(r.status===403&&j.err==="must_change"){showFp();throw new Error("must_change")}
  return j;
}
function showFp(){$("fpBox").classList.remove("hid")}
async function saveFp(){
  const a=$("fp1").value, b=$("fp2").value;
  if(a.length<8||a==="admin"){alert("رمز باید حداقل ۸ کاراکتر و غیر از admin باشد");return}
  if(a!==b){alert("تکرار رمز یکسان نیست");return}
  const r=await fetch("/api/admin",{method:"POST",headers:{"Content-Type":"application/json","Authorization":"Bearer "+tok},body:JSON.stringify({p:a})});
  const j=await r.json();
  if(j.ok){tok=j.tok;lsSet("tok",tok);$("fpBox").classList.add("hid");$("fp1").value="";$("fp2").value="";$("lp").value="";load(1);loadTpl().catch(()=>{})}else alert(j.msg||"Error");
}
async function login(){
  // every outcome is shown inside the login box (not only in a pop-up that a browser or extension may suppress), and a request that never gets an answer ends after 15 s
  const E=$("lErr"), B=$("lBtn"), say=(fa,en)=>{E.innerText=L(fa,en)}, done=()=>{B.disabled=false};
  E.innerText=""; B.disabled=true; const lbl=B.innerText; B.innerText="…";
  const ac=new AbortController(), to=setTimeout(()=>ac.abort(),15000); let r,j;
  try{r=await fetch("/api/login",{method:"POST",signal:ac.signal,headers:{"Content-Type":"application/json"},body:JSON.stringify({u:$("lu").value.trim(),p:$("lp").value.trim()})})}
  catch(e){clearTimeout(to);B.innerText=lbl;done();
    const ab=e&&e.name==="AbortError", det=" ["+(e&&e.name||"Error")+": "+((e&&e.message)||"")+" · "+location.protocol+"//"+location.host+"]";
    say(ab?"پنل ۱۵ ثانیه جواب نداد: درخواست ورود در مسیر شبکه (فیلتر، پروکسی یا فایروال) گم می‌شود. با آدرس IP امتحان کن."+det:"اتصال به پنل برقرار نشد (شبکه، فیلترینگ یا DNS). اگر فقط با دامنه این‌طور است، با آدرس IP امتحان کن."+det,
        ab?"The panel gave no answer for 15 s: the login request is being lost on the network path (filter, proxy or firewall). Try the IP address."+det:"Could not reach the panel (network, filtering or DNS). If this only happens with the domain name, try the IP address."+det);
    // second probe: does a plain GET still reach the panel? tells "everything is cut" from "only the login POST is cut"
    try{const a2=new AbortController(), t2=setTimeout(()=>a2.abort(),8000); const g=await fetch("/?probe="+Date.now(),{signal:a2.signal,cache:"no-store"}); clearTimeout(t2);
      E.innerText+=L("\n۱) GET به همین آدرس جواب می‌دهد (HTTP "+g.status+") ولی POST ورود قطع می‌شود: فیلتر/پروکسی روی درخواست POST یا اتصال قبلی نیمه‌باز بوده؛ صفحه را با Ctrl+F5 دوباره باز کن و اگر ماند، با IP وارد شو.","\nA plain GET to this address works (HTTP "+g.status+") but the login POST is cut: a filter/proxy on POST requests, or a stale connection. Reload with Ctrl+F5; if it stays, use the IP.")}
    catch(e2){E.innerText+=L("\nحتی GET هم به این آدرس نمی‌رسد: دامنه/گواهی یا مسیر شبکه تا پنل مشکل دارد (با دامنه SNI فیلتر می‌شود یا DNS به IP دیگری می‌رود).","\nEven a plain GET does not reach this address: the domain, its certificate or the network path is the problem (the domain may be filtered by SNI, or DNS points elsewhere).")}
    return}
  clearTimeout(to); B.innerText=lbl; done();
  if(r.status===429){say("تلاش‌های ناموفق زیاد؛ ۵ دقیقه صبر کنید","Too many failed attempts: wait 5 minutes");return}
  if(r.status===403){say("آدرس شما در لیست آدرس‌های مجاز پنل نیست.","Your address is not in the panel's allowed list.");return}
  try{j=await r.json()}catch(e){say("پاسخ نامعتبر از سرور (HTTP "+r.status+"): احتمالاً یک پروکسی، فایروال یا Cloudflare بین تو و پنل است.","Invalid answer from the server (HTTP "+r.status+"): a proxy, firewall or Cloudflare is probably between you and the panel.");return}
  if(j.tok){tok=j.tok;lsSet("tok",tok);$("lBox").classList.add("hid");if(j.chg)showFp();else{load(1);loadTpl().catch(()=>{})}}else say("نام کاربری یا رمز عبور اشتباه است","Wrong username or password");
}
function portOpts(sp,db,tl){
  let o='<option value="All">همه پورت‌ها</option>';
  sp.forEach(p=>o+=`<option value="SSH:${p}">SSH: ${p}</option>`);
  db.forEach(p=>o+=`<option value="Dropbear:${p}">Dropbear: ${p}</option>`);
  (tl||[]).forEach(p=>o+=`<option value="TLS:${p}">TLS: ${p}</option>`);
  return o;
}
async function load(force){
  let d; try{d=await api("/api/overview")}catch(e){return}
  ul=d.users||[]; pCfg=d.ports||pCfg; bv=d.bv||{}; const bb=d.bbr||{};
  bbrOn=!!bb.on;
  const sp=(pCfg.ssh_all&&pCfg.ssh_all.length)?pCfg.ssh_all:[22];
  const db=pCfg.db||[];
  $("stU").innerText=d.st.on_tot+" / "+ul.length;
  const tn=d.tun||{}; tnCfg=tn; tlsB=d.tls||{}; fillSrv(); ovExtra(d);
  $("stTn").innerHTML=(tn.conf?(tn.up?`<span class="bdg ok">TUNNEL UP</span> <span style="font-size:.75rem;color:var(--mu)">${esc(tn.exit||"")}</span>`:`<span class="bdg er">TUNNEL DOWN</span>`):`<span class="bdg wn">OFF</span>`)
    +" "+(d.st.dbt?`<span class="bdg ok">DB-T (${(pCfg.tdb||[]).join(",")})</span>`:`<span class="bdg er">DB-T STOPPED</span>`);
  stLast=d.st;
  $("stDb").innerHTML=(d.st.db?`<span class="bdg ok">ACTIVE (${db.join(",")})</span>`:`<span class="bdg er">STOPPED</span>`)+(d.st.dbg===null||d.st.dbg===undefined?"":` <span class="bdg ${d.st.dbg?"ok":"er"}">GAME (${(pCfg.gdb||[]).join(",")})</span>`)+` <span class="bdg ${d.st.ssh?"ok":"er"}">OpenSSH</span>`+(tlsB.on?" "+(tlsB.up?`<span class="bdg ok">TLS (${(tlsB.ports||[]).concat(tlsB.tports||[]).join(",")})</span>`:`<span class="bdg er">TLS ✖</span>`):"");
  $("stBv").innerHTML=(d.st.bvt?"":'<span class="bdg er">UDPGW-T ✖</span> ')+(d.st.bv?`<span class="bdg ok">UDPGW ${esc(bv.BIND_ADDR||"")}:${esc(bv.UDP_PORT||7300)}</span>`:`<span class="bdg er">STOPPED</span>`);
  $("stBbr").innerHTML=bbrOn?`<span class="bdg ok">BBR ON</span>`:`<span class="bdg wn">${esc(bb.cc||"?")}</span>`;
  $("stRes").innerText=`CPU:${d.st.cpu}% | RAM:${d.st.mem}% | ↓${d.st.rx}M ↑${d.st.tx}M`;
  $("pBan").innerText=`OpenSSH: ${sp.join(", ")} | Dropbear: ${db.join(", ")} | Tunnel-Dropbear: ${(pCfg.tdb||[]).join(", ")}${(pCfg.gdb||[]).length?" | Game-Dropbear: "+pCfg.gdb.join(", "):""} | UDPGW: 127.0.0.1:${bv.UDP_PORT||7300}`+(tlsB.on?` | TLS: ${(tlsB.ports||[]).join(", ")} / ${(tlsB.tports||[]).join(", ")}`:"");
  $("bbrCc").value=bb.cc||""; $("bbrQd").value=bb.qdisc||"";
  $("bbrSt").innerHTML=bbrOn?`<span class="bdg ok">فعال</span>`:(bb.avail?`<span class="bdg wn">غیرفعال</span>`:`<span class="bdg er">کرنل پشتیبانی نمی‌کند</span>`);
  $("bbrBtn").innerText=bbrOn?"⛔ خاموش کردن BBR":"🚀 روشن کردن BBR";
  $("bbrBtn").className="btn "+(bbrOn?"btn-e":"btn-o");
  const sig=sp.join(",")+"|"+db.join(",")+"|"+JSON.stringify(bv)+"|"+pCfg.ssh+"|"+pCfg.ssh2+"|"+(pCfg.tdb||[]).join(",");
  if(force||sig!==lastSig){
    lastSig=sig;
    const cn=$("npt").value, ce=$("ept").value;
    $("s1").value=pCfg.ssh||22; $("s2").value=pCfg.ssh2||0;
    for(let i=1;i<=6;i++) $("d"+i).value=db[i-1]||"";
    for(let i=1;i<=4;i++) $("td"+i).value=(pCfg.tdb||[])[i-1]||"";
    for(let i=1;i<=2;i++) $("gd"+i).value=(pCfg.gdb||[])[i-1]||"";
    $("bp").value=bv.UDP_PORT||7300; $("bm").value=bv.UDP_MTU||1500; $("bc").value=bv.MAX_CLIENTS||1000;
    $("bn").value=bv.MAX_CONN||64; $("bb").value=bv.BIND_ADDR||"127.0.0.1"; $("bs").value=bv.SEND_BUFFER===undefined?65536:bv.SEND_BUFFER;
    $("sshAll").innerText="پورت‌های فعال sshd: "+sp.join(", ")+" (پورت‌هایی که بیرون از پنل تعریف شده‌اند، مثل پورت اصلی شما، دست نمی‌خورند)";
    if(!$("au").value && document.activeElement!==$("au")) $("au").value=d.adm||"admin";
    fillPorts(cn,ce);
  }
  $("tb").innerHTML=ul.map(x=>`<tr>
    <td><b>${esc(x.u)}</b><div style="font-size:.75rem;color:var(--mu)">🔑 ${esc(x.pw||"***")}</div></td>
    <td>${routeBadge(x)}</td>
    <td><span class="bdg ok">${esc(x.pt)}</span></td>
    <td><b>${x.dev||0}</b> / ${x.lim}${x.on>(x.dev||0)?` <span style="font-size:.7rem;color:var(--mu)" title="${esc(L("تعداد اتصال‌ها","connections"))}">(${x.on} ${esc(L("اتصال","conn"))})</span>`:""}${Object.keys(x.ipc||{}).length?`<div dir="ltr" style="font-size:.7rem;color:var(--mu);max-width:170px;overflow-wrap:anywhere">${Object.entries(x.ipc).map(([ip,n])=>esc(ip)+(n>1?" ×"+n:"")).join(", ")}</div>`:""}${(x.drop||[]).length?`<div dir="ltr" style="font-size:.7rem;color:var(--er);max-width:170px;overflow-wrap:anywhere" title="${esc(L("بیش از حد مجاز بودند و قطع شدند","over the limit, cut"))}">✂ ${esc(L("ردشده","dropped"))}: ${esc(x.drop.join(", "))}</div>`:""}</td>
    <td><b>${esc(x.ugb)}</b> / ${x.q>0?x.q+" GB":"∞"}</td>
    <td>${esc(x.exp)}</td>
    <td><span class="bdg ${x.qfull||x.expd?'er':'ok'}">${x.qfull?'Quota Full':x.expd?'Expired':'Active'}</span></td>
    <td style="display:flex;gap:.3rem;flex-wrap:wrap">${acts("ssh",x.u)}</td></tr>`).join("");
}
function editU(u){
  const x=ul.find(i=>i.u===u); if(!x) return;
  $("eTit").innerText="ویرایش: "+x.u; $("eu").value=x.u; $("epw").value=x.pw||"";
  fillSrv(); $("een").value=x.en==="B"?"B":"A"; $("eex").value=x.tm==="tunnel"?"B":"A"; $("ecx").value=x.cx||"both"; fillPorts(undefined,x.pt);
  $("eq").value=x.q||0; $("el").value=x.lim||1; $("ed").value=""; $("erst").checked=false; $("eBox").classList.remove("hid");
}
async function saveUser(edit){
  const b=edit?{edit:1,u:$("eu").value,pw:$("epw").value,pt:$("ept").value,en:$("een").value,tm:$("eex").value==="B"?"tunnel":"direct",cx:$("ecx").value,q:$("eq").value,l:$("el").value,d:$("ed").value,rst:$("erst").checked}
              :{edit:0,u:$("nu").value,pw:$("npw").value,pt:$("npt").value,en:$("nen").value,tm:$("nex").value==="B"?"tunnel":"direct",cx:$("ncx").value,q:$("nq").value,l:$("nl").value,d:$("nd").value};
  if(!edit){
    const ps=ntSel(); if(!ps.length){alert(L("حداقل یک پروتکل را تیک بزن.","Tick at least one protocol."));return}
    const okL=[], bad=[]; const T={rl:"Reality",awg:"AmneziaWG",wgu:"WireGuard",hy2:"Hysteria 2",snell:"Snell",mtp:"MTProto",ssh:"SSH"};
    for(const p of ps){
      let r;
      if(p==="mtp") r=await api("/api/mtp/user","POST",{u:b.u,q:b.q,l:b.l,d:b.d});
      else if(p==="rl") r=await api("/api/reality/peer","POST",{u:b.u,q:b.q,l:b.l,d:b.d,tm:b.tm,en:b.en});
      else if(p==="awg") r=await api("/api/awg/peer","POST",{u:b.u,q:b.q,d:b.d,tm:b.tm,en:b.en});
      else if(p==="hy2") r=await api("/api/hy2/peer","POST",{u:b.u,q:b.q,d:b.d,tm:b.tm,en:b.en});
      else if(p==="wgu") r=await api("/api/wgu/peer","POST",{u:b.u,q:b.q,d:b.d,tm:b.tm,en:b.en});
      else if(p==="snell") r=await api("/api/snell/acct","POST",{u:b.u,q:b.q,l:b.l,d:b.d,key:$("nkey").value,tm:b.tm,en:b.en});
      else r=await api("/api/user/save","POST",b);
      if(r&&r.ok){okL.push(T[p]); if(p==="ssh"&&r.warn==="tls_off") bad.push("SSH: "+L("SSH روی TLS هنوز روشن نیست (تب «TLS و دامنه»).","SSH over TLS is not switched on yet (TLS & Domain tab)."))} else bad.push(T[p]+": "+((r&&r.msg)||"Error"));
    }
    if(okL.length){$("nu").value="";$("npw").value="";load(0);loadRl();loadAwg();loadWgu();loadHy();loadSnell();loadMtp()}
    alert((okL.length?L("ساخته شد: ","Created: ")+okL.join(" + ")+L("\nلینک‌ها در تب هر پروتکل است.","\nLinks are in each protocol's tab."):"")+(bad.length?"\n\n⚠ "+bad.join("\n⚠ "):"")); return}
  const r=await api("/api/user/save","POST",b);
  if(r.ok){$("eBox").classList.add("hid");$("nu").value="";$("npw").value="";load(0); if(r.warn==="tls_off") alert(L("حساب ذخیره شد، ولی SSH روی TLS هنوز روشن نیست (تب «TLS و دامنه»).","Account saved, but SSH over TLS is not switched on yet (TLS & Domain tab)."))}else alert(r.msg||"Error");
}
async function delU(u){if(confirm("Delete "+u+"?")){await api("/api/user/del","POST",{u});load(0)}}
async function savePorts(){
  const r=await api("/api/ports","POST",{ssh:$("s1").value,ssh2:$("s2").value,db:[1,2,3,4,5,6].map(i=>$("d"+i).value),tdb:[1,2,3,4].map(i=>$("td"+i).value),gdb:[1,2].map(i=>$("gd"+i).value)});
  if(!r.ok){alert(r.msg||"Error");return}
  alert(L("پورت‌ها ذخیره شد","Ports saved")+(r.dropped&&r.dropped.length?L("\nنادیده گرفته شد (تکراری/رزرو): ","\nIgnored (duplicate/reserved): ")+r.dropped.join(", "):""));
  load(1);
}
async function saveBv(){
  const r=await api("/api/badvpn","POST",{p:$("bp").value,m:$("bm").value,c:$("bc").value,n:$("bn").value,b:$("bb").value,s:$("bs").value});
  alert(r.ok?"BadVPN به‌روز شد":(r.msg||"Error")); load(1);
}
async function toggleBbr(){
  const r=await api("/api/bbr","POST",{on:!bbrOn});
  if(!r.ok) alert(r.msg||"Error"); load(1);
}
async function saveAdm(){
  const u=$("au").value.trim(), p=$("ap").value.trim();
  if(!u&&!p){alert("نام کاربری یا رمز جدید را وارد کنید");return}
  const r=await api("/api/admin","POST",{u,p});
  if(r.ok){tok=r.tok;lsSet("tok",tok);$("au").value=r.u;$("ap").value="";$("lu").value=r.u;$("lp").value=r.p;alert("مشخصات ورود تغییر کرد")}
  else alert(r.msg||"Error");
}
// ---- the same five actions for every protocol: QR, copy link, download, edit, delete (+ the protocol's own "listen" test)
const PROTO={ssh:{edit:"editU",del:"delU"},rl:{edit:"rlEdit",del:"rlDel",cap:"rlCap",dl:"rlDl"},snell:{edit:"snellEdit",del:"snellDel",cap:"snellCap",dl:"snellDl"},
  awg:{edit:"awgEdit",del:"awgDel",cap:"awgCap",dl:"awgDl"},wgu:{edit:"wguEdit",del:"wguDel",dl:"wguDl",cap:"wguCap"},hy2:{edit:"hyEdit",del:"hyDel",dl:"hyDl",cap:"hyCap"},mtp:{edit:"mtpEdit",del:"mtpDel"}};
function acts(p,u){
  const b=(fn,t,txt,cls)=>`<button class="btn btn-s${cls?" "+cls:""}" data-p="${p}" data-u="${esc(u)}" onclick="${fn}(this.dataset.p,this.dataset.u)" title="${esc(t)}">${txt}</button>`;
  const c=PROTO[p].cap?`<button class="btn btn-s" data-u="${esc(u)}" onclick="${PROTO[p].cap}(this.dataset.u)" title="${esc(L("۱۰ ثانیه گوش می‌دهد؛ همان لحظه در کلاینت وصل شو","Listens for 10 s; connect in the client meanwhile"))}">🔍</button> `:"";
  return c+b("pQr",L("QR کد","QR code"),"▦")+" "+b("pCopy",L("کپی لینک","Copy link"),"📋")+" "+b("pDl",L("دانلود فایل","Download file"),"⬇")+" "+b("pEdit",L("ویرایش","Edit"),"✎","btn-o")+" "+b("pDel",L("حذف اکانت","Delete account"),"✕","btn-d");
}
function pEdit(p,u){window[PROTO[p].edit](u)}
function pDel(p,u){window[PROTO[p].del](u)}
async function pFetch(url){const r=await fetch(url,{headers:{"Authorization":"Bearer "+tok}}); if(!r.ok) throw new Error(r.status); return (await r.text()).trim()}
async function pLink(p,u){
  // the link a client imports: ssh = subscription link, rl / hy2 = the account URI, snell = the Surge line, mtp = tg:// link, awg / wgu = the CK Client link of the account
  if(p==="ssh"){const x=ul.find(i=>i.u===u); if(!x||!x.st) throw new Error(L("لینک هنوز ساخته نشده؛ چند ثانیه بعد دوباره امتحان کن","The link is not ready yet; try again in a few seconds")); return location.origin+"/s/"+x.st}
  if(p==="rl") return pFetch("/api/reality/file?u="+encodeURIComponent(u)+"&fmt=link");
  if(p==="hy2") return pFetch("/api/hy2/file?u="+encodeURIComponent(u)+"&fmt=link");
  if(p==="snell"){const a=(window._snellAccts||[]).find(x=>x.u===u); if(!a||!a.line) throw new Error(L("لینک وقتی ساخته می‌شود که سرویس روشن باشد.","The link is available once the service is running.")); return a.line}
  if(p==="mtp"){const a=(window._mtUsers||[]).find(x=>x.u===u); if(!a||!a.link) throw new Error(L("لینک وقتی ساخته می‌شود که سرویس روشن باشد.","The link is available once the service is running.")); return a.link}
  const r=await api("/api/bundle","POST",{name:(p==="wgu"?"WG-":"AWG-")+u,items:[{t:p,u}]}); if(!r.ok) throw new Error(r.msg||"Error");
  return location.origin+"/s/"+r.tok
}
async function pQrText(p,u){                              // what the QR holds: WireGuard / AmneziaWG apps scan the whole config, the others the link
  if(p==="awg"||p==="wgu") return pFetch("/api/"+p+"/file?u="+encodeURIComponent(u)+"&fmt=conf");
  return pLink(p,u)
}
async function pCopy(p,u){
  try{const t=await pLink(p,u); copyText(t)}catch(e){alert(e.message||"Error")}
}
async function pQr(p,u){
  let t; try{t=await pQrText(p,u)}catch(e){alert(e.message||"Error");return}
  if(p==="ssh"){subU(u);return}
  $("lkTit").innerText=u; $("lkLink").value=(p==="awg"||p==="wgu")?await pLink(p,u).catch(()=>t):t; $("lkQr").innerHTML="⏳"; $("lkBox").classList.remove("hid");
  try{const r=await fetch("/api/qrtext",{method:"POST",headers:{"Authorization":"Bearer "+tok,"Content-Type":"application/json"},body:JSON.stringify({text:t})}), x=await r.text();
    $("lkQr").innerHTML=x.indexOf("<svg")>=0?x:"<div style='color:#555;font-size:.8rem'>"+esc(L("QR در دسترس نیست","QR is not available"))+"</div>"}catch(e){$("lkQr").innerHTML=""}
  const sv=$("lkQr").querySelector("svg"); if(sv){sv.setAttribute("width","100%");sv.removeAttribute("height")}
}
function dlText(t,nm){const bl=new Blob([t],{type:"text/plain"}), a=document.createElement("a"); a.href=URL.createObjectURL(bl); a.download=nm; document.body.appendChild(a); a.click(); a.remove(); setTimeout(()=>URL.revokeObjectURL(a.href),2000)}
async function pDl(p,u){
  if(p==="ssh"){dlText(sshInfo(u),"ck-ssh-"+u+".txt");return}
  if(p==="mtp"){try{dlText(await pLink(p,u)+"\n","ck-mtproto-"+u+".txt")}catch(e){alert(e.message||"Error")} return}
  window[PROTO[p].dl](u)
}
function copyU(u){const t=sshInfo(u); if(t) copyText(t)}
function sshInfo(u){
  const x=ul.find(i=>i.u===u); if(!x) return "";
  const out=x.tm==="tunnel", inB=x.en==="B", sk=tnCfg.rev_skipped||[];
  const host=inB?(tnCfg.host||"?"):location.hostname;
  const exitIp=out?(tnCfg.exit||tnCfg.host||"server 2"):location.hostname;
  let ssh=pCfg.ssh_all||[22], dbl=out?(pCfg.tdb||[]):(pCfg.db||[]);
  if(inB){const mp=revMap(); ssh=((pCfg.ssh2&&pCfg.ssh2!=22)?[pCfg.ssh2]:[]).map(p=>mp[p]).filter(Boolean); dbl=dbl.map(p=>mp[p]).filter(Boolean)}
  const cx=x.cx||"both"; let tp=(cx!=="normal"&&tlsB.on)?(out?tlsB.tports:tlsB.ports)||[]:[];
  if(inB){const mp=revMap(); tp=tp.map(p=>mp[p]).filter(Boolean)}
  const useTls=tp.length>0;
  if(useTls&&cx==="tls"){ssh=[]; dbl=[]}
  const tlsTxt=useTls?`\nTLS Ports: ${tp.join(", ")}${tlsB.dom?"\nSNI / TLS Host: "+tlsB.dom:""}`:"";
  const t=`Host/IP: ${host}\nIn: ${inB?"Server 2":"Server 1"} | Out: ${out?"Server 2":"Server 1"} (exit IP: ${exitIp})\nSSH Ports: ${ssh.join(", ")||"-"}\nDropbear Ports: ${dbl.join(", ")||"-"}${tlsTxt}\nUser: ${x.u}\nPass: ${x.pw}\nLimit: ${x.lim}\nQuota: ${x.q>0?x.q+" GB":"Unlimited"}\nUDPGW: 127.0.0.1:${bv.UDP_PORT||7300}`;
  return t;
}
async function loadTun(){
  let d; try{d=await api("/api/tunnel")}catch(e){return}
  const sp=d.setup||{steps:[]}; const run=!!sp.run;
  $("tnStat").innerHTML=!d.conf?'<span class="bdg wn">تانل نصب نشده</span>':(d.up?'<span class="bdg ok">🟢 متصل</span>':'<span class="bdg er">🔴 قطع / در حال اتصال</span>');
  $("tnInfo").innerHTML=d.conf?L(`سرور خروجی: <b dir="ltr">${esc(d.user)}@${esc(d.host)}:${esc(d.port)}</b><br>نوع تانل: <b dir="ltr">${d.mode==="wg"?"WireGuard":"SSH"}</b><br>IP خروجی: <b dir="ltr">${esc(d.exit||"—")}</b><br>پورت‌های Dropbear تانل: <b dir="ltr">${esc((d.tdb||[]).join(", ")||"—")}</b><br>اکانت‌های تانل: <b>${(d.users||[]).length}</b>`,`Exit server: <b dir="ltr">${esc(d.user)}@${esc(d.host)}:${esc(d.port)}</b><br>Tunnel type: <b dir="ltr">${d.mode==="wg"?"WireGuard":"SSH"}</b><br>Exit IP: <b dir="ltr">${esc(d.exit||"—")}</b><br>Tunnel Dropbear ports: <b dir="ltr">${esc((d.tdb||[]).join(", ")||"—")}</b><br>Tunnel accounts: <b>${(d.users||[]).length}</b>`):"هنوز تانلی تنظیم نشده. فرم کناری را پر کن.";
  $("tnBtns").classList.toggle("hid",!d.conf);
  if(d.conf&&!$("tnMode").dataset.set){$("tnMode").value=d.mode==="wg"?"wg":"ssh"; $("tnMode").dataset.set="1"}
  tnModeUi();
  $("tnBiBox").classList.toggle("hid",!d.conf);
  $("tnPortBox").classList.toggle("hid",!d.conf);
  if(d.conf){
    const kind=p=>(pCfg.tdb||[]).includes(p)?"Dropbear تانل":((pCfg.db||[]).includes(p)?"Dropbear":(((tlsB.ports||[]).concat(tlsB.tports||[])).includes(p)?"TLS":"SSH دوم"));
    const rows=(d.rev_map||[]).map(r=>`<tr><td dir="ltr">${r.a}</td><td>${kind(r.a)}</td><td dir="ltr">${r.b}</td><td>${r.a===r.b?'<span class="bdg ok">هم‌شماره</span>':'<span class="bdg wn">جابه‌جا شد (مشغول بود)</span>'}</td></tr>`)
      .concat((d.rev_skipped||[]).map(p=>`<tr><td dir="ltr">${p}</td><td>${kind(p)}</td><td>—</td><td><span class="bdg er">منتشر نشد</span></td></tr>`)).join("");
    $("tnPorts").innerHTML=`<table><thead><tr><th>پورت سرور ۱</th><th>نوع</th><th>پورت روی سرور ۲</th><th>وضعیت</th></tr></thead><tbody>${rows||'<tr><td colspan="4" style="color:var(--mu)">هنوز پورتی منتشر نشده</td></tr>'}</tbody></table>`;
  }
  if(d.conf){
    const me=location.hostname;
    $("tnBi").innerHTML=L(`<div>سرور ۱ (این سرور): <b dir="ltr">${esc(me)}</b> &nbsp;|&nbsp; سرور ۲: <b dir="ltr">${esc(d.host)}</b> <span style="color:var(--mu)">(IP خروجی: <span dir="ltr">${esc(d.exit||d.host)}</span>)</span></div>`,`<div>Server 1 (this server): <b dir="ltr">${esc(me)}</b> &nbsp;|&nbsp; Server 2: <b dir="ltr">${esc(d.host)}</b> <span style="color:var(--mu)">(exit IP: <span dir="ltr">${esc(d.exit||d.host)}</span>)</span></div>`)
      +L(`<div>پورت‌هایی که روی سرور ۲ به این سرور فوروارد شده‌اند: <b dir="ltr">${esc((d.rev_map||[]).map(r=>r.b).join(", ")||"—")}</b></div>`,`<div>Ports forwarded from server 2 to this server: <b dir="ltr">${esc((d.rev_map||[]).map(r=>r.b).join(", ")||"—")}</b></div>`)
      +((d.rev_skipped||[]).length?L(`<div style="color:var(--wn)">⚠️ این پورت‌ها روی سرور ۲ از قبل مشغول‌اند و فوروارد نشدند: <b dir="ltr">${esc(d.rev_skipped.join(", "))}</b></div>`,`<div style="color:var(--wn)">⚠️ These ports are already in use on server 2 and were not forwarded: <b dir="ltr">${esc(d.rev_skipped.join(", "))}</b></div>`):"");
  }
  $("tnGo").disabled=run; $("tnGo").innerText=run?"⏳ در حال نصب...":(d.conf?"♻️ نصب مجدد / تغییر سرور":"⚡ نصب و برقراری تانل");
  if(sp.steps.length){
    const ic={run:"⏳",ok:"✅",err:"❌",warn:"⚠️"}, cl={err:"var(--er)",warn:"var(--wn)"};
    $("tnLog").innerHTML=sp.steps.map(x=>`<div><span>${ic[x.s]||""}</span> <span>${esc(x.m)}</span>${x.d?`<div style="font-size:.78rem;padding-inline-start:1.5rem;color:${cl[x.s]||"var(--mu)"}">${esc(x.d)}</div>`:""}</div>`).join("")
      +(!run&&sp.ok===true?'<div style="color:var(--ok);margin-top:.5rem"><b>✔ تانل برقرار شد. در «ساخت کاربر» برای Out گزینه‌ی «سرور ۲» را انتخاب کن.</b></div>':"")
      +(!run&&sp.ok===false?'<div style="color:var(--er);margin-top:.5rem"><b>✖ نصب ناموفق بود؛ تغییری روی کاربران فعلی اعمال نشد.</b></div>':"");
  }
}
function tnModeUi(){
  $("tnModeNote").innerHTML=esc($("tnMode").value==="wg"
    ?L("WireGuard با UDP کار می‌کند و تانل SSH ترافیک TCP را داخل یک اتصال TCP می‌برد (در تأخیر یا افت بسته بسیار کند می‌شود). پورت UDP 51820 روی سرور مقصد باید باز باشد؛ اگر نصب شکست خورد «SSH» را انتخاب کن.","WireGuard uses UDP, while the SSH tunnel carries TCP inside a TCP connection (very slow with latency or packet loss). UDP port 51820 must be open on the exit server; if setup fails choose “SSH”.")
    :L("تانل SSH روی هر سروری کار می‌کند ولی چون TCP داخل TCP است در مسیرهای دور یا پرافت کند می‌شود.","The SSH tunnel works on any server but, being TCP inside TCP, becomes slow on long or lossy routes."));
}
async function tunSetup(){
  if(!$("tnH").value.trim()||!$("tnW").value){alert("IP و رمز سرور جدید را وارد کن");return}
  const r=await api("/api/tunnel/setup","POST",{host:$("tnH").value.trim(),port:$("tnP").value,user:$("tnU").value.trim(),pw:$("tnW").value,mode:$("tnMode").value});
  if(!r.ok){alert(r.msg||"Error");return}
  $("tnW").value=""; loadTun();
}
async function tunPorts(){
  const r=await api("/api/tunnel/ports","POST",{}); const m=[];
  (r.a_changes||[]).forEach(c=>m.push(L(`سرور ۱: پورت ${c.from} (مشغول توسط ${c.by||"برنامه‌ی دیگر"}) ← ${c.to}`,`Server 1: port ${c.from} (in use by ${c.by||"another program"}) → ${c.to}`)));
  (r.map||[]).filter(x=>x.a!==x.b).forEach(x=>m.push(L(`سرور ۲: پورت ${x.a} مشغول بود ← منتشر شد روی ${x.b}`,`Server 2: port ${x.a} was busy → published on ${x.b}`)));
  if(!m.length) m.push(L("تداخلی پیدا نشد.","No conflicts found."));
  m.push(L(`فایروال سرور ۱: ${r.fw_a||"-"} | سرور ۲: ${r.fw_b||"-"}`,`Firewall server 1: ${r.fw_a||"-"} | server 2: ${r.fw_b||"-"}`));
  if(r.err) m.push(L("خطا: ","Error: ")+r.err);
  alert(m.join("\n")); load(1); loadTun();
}
// ---- version / feature warnings
function ovExtra(d){
  if($("ver")&&d.ver) $("ver").innerText="v"+d.ver;
  const w=[]; if(!d.fer) w.push(L("python3-cryptography نصب نیست: رمزها رمزنگاری نمی‌شوند و بکاپ کار نمی‌کند.","python3-cryptography is not installed: passwords are not encrypted and backups do not work.")); if(!d.qr) w.push(L("python3-qrcode نصب نیست: QR نمایش داده نمی‌شود.","python3-qrcode is not installed: QR codes are not shown."));
  $("bkWarn").innerText=w.join(" ");
}
// ---- HTTPS
async function savePlainSub(){const r=await api("/api/plainsub","POST",{on:$("plainSub").checked}); if(!r.ok) alert("Error")}
async function loadGame(){
  const d=await api("/api/game"); $("gameOn").checked=!!d.on;
  $("gameKeys").innerHTML=(d.keys||[]).map(k=>`<div>${k.cur===k.want?"✅":"▫️"} ${esc(k.k)} = <b>${esc(k.cur||"n/a")}</b> <span style="color:var(--mu)">(${esc(L("هدف","target"))} ${esc(k.want)})</span></div>`).join("")
    +`<div>${d.qdisc==="fq"?"✅":"▫️"} ${esc(L("صف اصلی کارت شبکه","root qdisc"))} ${esc(d.dev||"?")} = <b>${esc(d.qdisc||"n/a")}</b></div>`;
  $("gameNotes").innerText=(d.notes||[]).join("\n"); $("gameSshd").checked=!!(d.sshd&&d.sshd.on); $("gameCip").checked=!!(d.sshd&&d.sshd.ciphers);
}
async function gameToggle(){
  const on=$("gameOn").checked, r=await api("/api/game","POST",{on});
  if(!r.ok) alert(r.msg||"Error"); else if((r.notes||[]).length) alert(r.notes.join("\n"));
  loadGame(); load(1)
}
async function gameSshdApply(){
  if(!confirm(L("sshd یک‌بار reload می‌شود (همه‌ی پورت‌های SSH، از جمله پورت اصلی شما، لحظه‌ای دوباره گوش می‌دهند؛ نشست‌های باز می‌مانند). ادامه؟","sshd will be reloaded once (every SSH port, your main one included, briefly re-listens; open sessions stay). Continue?"))) return;
  const r=await api("/api/game/sshd","POST",{on:$("gameSshd").checked,ciphers:$("gameCip").checked});
  alert(r.ok?(r.reloaded?L("اعمال شد و sshd reload شد.","Applied; sshd was reloaded."):L("تغییری لازم نبود.","Nothing to change.")):(r.msg||"Error")); loadGame()
}
// ---- Snell
let snellPoll=null;
async function loadSnell(live){
  const d=await api("/api/snell"); if(!d||d.err) return; const j=d.job||{};
  $("snellStatus").innerHTML=[(d.installed?"✅ ":"▫️ ")+L("نصب: ","Installed: ")+(d.installed?"snell-server":L("نشده","no")),
    (d.up?"✅ ":"▫️ ")+L("سرویس: ","Service: ")+(d.up?L("روشن (TCP ","running (TCP ")+d.port+")":L("خاموش","off"))]
    .concat(d.on&&d.fw==="ufw"?[L("ufw: پورت TCP/UDP باز شد. فایروال هاست را هم باید خودت باز کنی.","ufw: the TCP/UDP port was opened. Open it in your provider's firewall too.")]:[]).map(x=>`<div>${esc(x)}</div>`).join("");
  $("snellJob").innerHTML=(j.steps||[]).map(x=>`<div>${x.ok?"✅":"❌"} ${esc(x.t)}${x.ok?"":"<br><span style='color:var(--wn)'>"+esc(x.x||"")+"</span>"}</div>`).join("");
  $("snellInst").disabled=!!j.run; $("snellInst").innerText=j.run?L("در حال نصب…","Installing…"):(d.installed?L("نصب دوباره","Reinstall"):L("نصب Snell","Install Snell"));
  $("snellTog").innerText=d.on?L("خاموش کردن","Turn off"):L("فعال‌سازی","Enable");
  if(!live){ if(document.activeElement!==$("snellPort")) $("snellPort").value=d.port;
  if($("snellVer").value!=="all") $("snellVer").value=d.ver; $("snellObfs").value=d.obfs; snellRelSw(); }
  $("snellBins").innerHTML=Object.keys(d.bins||{}).map(v=>`<span style="margin-inline-end:.5rem">${d.bins[v]?"✅":"▫️"} v${esc(v)}</span>`).join("")+`<span style="color:var(--mu)">${esc(L("(نسخه‌های ۱ تا ۳ با یک سرور open-snell اجرا می‌شوند)","(versions 1-3 run on one open-snell server)"))}</span>`;
  $("snellAccts").innerHTML=(d.accts||[]).length?`<table style="width:100%;font-size:.76rem;border-collapse:collapse"><tr style="color:var(--mu)"><td>${esc(L("نام","Name"))}</td><td>${esc(L("مصرف","Used"))}</td><td>${esc(L("انقضا","Expiry"))}</td><td>IP</td><td></td></tr>`
    +d.accts.map(a=>`<tr style="border-top:1px solid var(--bd)"><td><b>${esc(a.u)}</b>${a.over?" ⛔":""}${a.en==="B"?` <span style="color:var(--pr)" title="${esc(a.inw?L("سرور ۲ این پورت را نتوانست بردارد؛ پورت را عوض کن","Server 2 could not take this port over; change the port"):L("ورود از سرور ۲","Enters through server 2"))}">In S2${a.inw?" ⚠":""}</span>`:""}${a.tm==="tunnel"?` <span style="color:var(--pr)" title="${esc(L("خروج از سرور ۲ (تانل)","Leaves through server 2 (tunnel)"))}">Out S2</span>`:""}<br><span style="color:var(--mu)">${a.port} · fp ${esc(a.fp)}</span></td><td>${esc(a.ugb)} / ${a.q>0?esc(a.q+" GB"):"∞"}</td><td>${esc(a.exp)}${a.exp!=="Never"?" ("+a.dl+esc(L(" روز"," d"))+")":""}</td><td>${a.ips.length}/${a.lim}${a.ips.length?"<br><span style='color:var(--mu);font-size:.7rem'>"+a.ips.map(esc).join(", ")+"</span>":""}</td><td style="white-space:nowrap">${acts("snell",a.u)}</td></tr>`).join("")+"</table>"
    +(d.kill_ok===false?`<div style="color:var(--wn);font-size:.74rem;margin-top:.3rem">${esc(L("این کرنل قطع اتصال انتخابی (ss -K) را پشتیبانی نمی‌کند؛ محدودیت IP اعمال نمی‌شود.","This kernel does not support targeted socket kill (ss -K): the IP limit is not enforced."))}</div>`:""):"";
  window._snellAccts=d.accts||[];
  $("snellKeys").innerHTML=(d.keys||[]).length?`<table style="width:100%;border-collapse:collapse">`+(d.keys).map(k=>`<tr style="border-top:1px solid var(--bd)"><td><b>${esc(k.id)}</b></td><td>${k.port} <span style="color:var(--mu)">fp ${esc(k.fp)}</span></td><td>v${esc(k.ver)}${k.obfs!=="off"?" · "+esc(k.obfs):""}${k.mode&&k.mode!=="default"?" · "+esc(k.mode):""}${k.exact?"":` <span title="${esc(L("باینری این نسخه نصب نیست؛ سرور پیش‌فرض (v5) اجرا می‌شود. نسخهٔ همین کلید را از بالا نصب کن.","The binary of this version is not installed; the default server (v5) runs it. Install this version above."))}">⚠️</span>`}</td><td>${k.acct?"👤 "+esc(k.acct):esc(L("آزاد","free"))}</td><td>${k.acct?"":`<button class="btn btn-s btn-d" data-id="${esc(k.id)}" onclick="snellKeyDel(this.dataset.id)">✕</button>`}</td></tr>`).join("")+"</table>":"";
  const e=$("snellLine"); e.style.display=d.on&&d.line?"block":"none"; e.innerText=d.line||""; $("snellRegen").style.display=d.on?"inline":"none";
  if(j.run&&!snellPoll) snellPoll=setInterval(loadSnell,3000);
  if(!j.run&&snellPoll){clearInterval(snellPoll); snellPoll=null}
}
function snellRelSw(){const v=$("snellVer").value, known=v==="all"||v==="1"||v==="2"||v==="3"||v==="4"||v==="5"||v==="6"; $("snellRel").classList.toggle("hid",known);
  if(known) $("snellRel").value=""}
async function snellInstall(){
  if(!confirm(L("snell-server از سرور رسمی Surge دانلود می‌شود. SSH و Dropbear تغییری نمی‌کنند. ادامه؟","snell-server will be downloaded from Surge's own server. SSH and Dropbear are not changed. Continue?"))) return;
  const r=await api("/api/snell/install","POST",{ver:$("snellVer").value,rel:$("snellRel").value}); if(!r.ok) alert(r.msg||"Error"); loadSnell()
}
async function snellToggle(){
  const d=await api("/api/snell"), r=await api("/api/snell","POST",{on:!d.on,port:$("snellPort").value,obfs:$("snellObfs").value});
  if(!r.ok) alert(r.msg||"Error"); loadSnell()
}
async function snellEdit(u){
  const a=(window._snellAccts||[]).find(x=>x.u===u); if(!a) return;
  const d=await api("/api/snell"), free=(d.keys||[]).filter(k=>!k.acct||k.acct===u);
  $("snEu").value=u; $("snETit").innerText=L("ویرایش اکانت Snell: ","Edit Snell account: ")+u;
  $("snEkey").innerHTML=free.map(k=>`<option value="${esc(k.id)}">${esc(k.id)} · ${k.port} · v${esc(k.ver)}${k.obfs!=="off"?" · "+esc(k.obfs):""}${k.acct?" ("+esc(L("فعلی","current"))+")":""}</option>`).join("");
  if(a.key) $("snEkey").value=a.key; else $("snEkey").insertAdjacentHTML("afterbegin",`<option value="">${esc(L("کلید فعلی (قدیمی) ","current (legacy) "))}${a.port}</option>`), $("snEkey").value="";
  $("snEex").value=a.tm==="tunnel"?"B":"A"; $("snEen").value=a.en==="B"?"B":"A"; $("snEq").value=a.q; $("snEl").value=a.lim; $("snEd").value=""; $("snEnever").checked=false; $("snErst").checked=false;
  $("snEexp").innerText=L("انقضای فعلی: ","Current expiry: ")+a.exp+(a.exp!=="Never"?" ("+a.dl+L(" روز مانده"," days left")+")":"");
  $("snEdit").classList.remove("hid")
}
async function snellSave(){
  const b={edit:1,u:$("snEu").value,q:$("snEq").value,l:$("snEl").value,d:$("snEd").value||"0",rst:$("snErst").checked,never:$("snEnever").checked,key:$("snEkey").value,tm:$("snEex").value==="B"?"tunnel":"direct",en:$("snEen").value};
  const r=await api("/api/snell/acct","POST",b); if(!r.ok){alert(r.msg||"Error");return}
  $("snEdit").classList.add("hid"); loadSnell()
}
async function snellCap(u){
  const e=$("snellCapOut"); e.style.display="block"; e.innerText=L("۱۰ ثانیه گوش می‌دهم… الان در کلاینت Connect بزن.","Listening for 10 s… press Connect in the client now.");
  const r=await api("/api/snell/capture","POST",{u,secs:10}); if(!r.ok){e.innerText=r.msg||"Error";return}
  const V={none:L("هیچ بسته‌ای به این پورت نرسید: کلاینت وصل نشد یا چیزی در مسیر بسته است (فایروال هاست، IP/پورت اشتباه).","No packet reached this port: the client did not connect, or something on the way blocks it (provider firewall, wrong IP/port)."),
    no_data:L("اتصال TCP برقرار شد ولی کلاینت چیزی نفرستاد.","TCP connected but the client sent nothing."),
    silent:L("کلاینت داده فرستاد ولی سرور هیچ جوابی نداد. معمولاً یعنی PSK، obfs یا نسخهٔ پروتکل کلاینت با سرور نمی‌خواند (Snell بی‌صدا رد می‌کند). این تفسیر است نه اثبات.","The client sent data but the server answered nothing. Usually the PSK, obfs or protocol version of the client does not match the server (Snell drops silently). An interpretation, not proof."),
    psk:L("سرور لاگ کرد «Decryption failed / message authentication failed»: اتصال رسید و obfs خوانده شد ولی رمزگشایی نشد. یا PSK کلاینت با سرور فرق دارد، یا لایهٔ رمزنگاری کلاینت برای این نسخه با سرور نمی‌خواند (اگر نسخهٔ دیگری از همین پنل با همین کلاینت کار می‌کند، مشکل از پیاده‌سازی کلاینت است).","The server logged “Decryption failed / message authentication failed”: the connection arrived and was read but could not be decrypted. Either the client's PSK differs from the server's, or the client's cipher layer for this version does not match the server (if another version from this panel works with the same client, the client implementation is the suspect)."),
    answered:L("سرور جواب داد: handshake رد نشده؛ مشکل جای دیگری است (مسیر برگشت، کلاینت).","The server answered: the handshake was not rejected; the problem is elsewhere (return path, client).")}[r.verdict];
  const G=r.gen_mismatch?L("⚠️ اندازهٔ بسته‌های کلاینت نشان می‌دهد نسخهٔ "+r.client_gen+" صحبت می‌کند ولی کلید این اکانت "+r.key_gen+" است (نسخهٔ کلاینت و کلید را یکی کن). این حدس از اندازهٔ بسته‌هاست.","⚠️ The client's packet sizes look like "+r.client_gen+" but this account's key is "+r.key_gen+" (make client and key the same version). A guess from packet sizes.")+"\n":"";
  e.innerText=V+"\n"+G+(r.fp?"PSK fingerprint (panel): "+r.fp+" — "+L("باید با اثرانگشت PSK در لاگ کلاینت یکی باشد؛ اگر فرق دارد، پروفایل کلاینت کهنه است (کلید عوض شده).","must equal the PSK fingerprint in the client log; if it differs the client profile is stale (the key was changed).")+"\n":"")+(r.log&&r.log.length?"server log: "+r.log.join(" | ")+"\n":"")+(r.rows||[]).map(x=>`${x.ip}:${x.port}  → ${x.c2s} B (${x.pk_c2s} pk)  ← ${x.s2c} B (${x.pk_s2c} pk)${x.syn?" SYN":""}${x.fin_srv?" server-FIN":""}${x.rst_srv?" server-RST":""}`).join("\n")
}
async function snellDl(u){
  const fmt=$("snFmt").value, ver=$("snFver").value;
  const r=await fetch("/api/snell/acct/file?u="+encodeURIComponent(u)+"&fmt="+fmt+"&ver="+ver,{headers:{"Authorization":"Bearer "+tok}});
  if(!r.ok){alert("Error");return}
  const nm=((r.headers.get("Content-Disposition")||"").match(/filename="([^"]+)"/)||[])[1]||("ck-"+u+".txt");
  const bl=await r.blob(), a=document.createElement("a"); a.href=URL.createObjectURL(bl); a.download=nm; document.body.appendChild(a); a.click(); a.remove(); setTimeout(()=>URL.revokeObjectURL(a.href),2000)
}
async function snellDel(u){ if(!confirm(L("حذف اکانت Snell ","Delete Snell account ")+u+"؟")) return; await api("/api/snell/acct/del","POST",{u}); loadSnell() }
const NSSH_IDS=["npw","ncx","npt"];                             // the In / Out choices (nen, nex) stay for every protocol
function ntSel(){return [...document.querySelectorAll("#ntp input:checked")].map(i=>i.dataset.p)}
function ntypeSw(){
  const ps=ntSel(), has=p=>ps.includes(p), sn=has("snell"), ssh=has("ssh"), onlyAw=ps.length===1&&(has("awg")||has("wgu")||has("hy2")), onlyMt=ps.length===1&&has("mtp");
  $("nkeyBox").classList.toggle("hid",!sn);
  NSSH_IDS.forEach(i=>{const b=$(i).closest("div"); if(b) b.classList.toggle("hid",!ssh)});
  ["nen","nex"].forEach(i=>{const b=$(i).closest("div"); if(b) b.classList.toggle("hid",onlyMt)});                // MTProto has no In / Out choice
  $("nHint").style.display=$("nCx").style.display=ssh?"":"none";
  { const nb=$("nl").closest("div"); if(nb) nb.classList.toggle("hid",onlyAw) }              // AmneziaWG: 1 key = 1 device, there is no IP limit
  if(sn) loadSnellKeys()
}
async function loadSnellKeys(){
  const d=await api("/api/snell"); if(!d||d.err) return; const free=(d.keys||[]).filter(k=>!k.acct);
  const cur=$("nkey").value;
  $("nkey").innerHTML=`<option value="">${esc(L("🆕 خودکار: کلید جدید ساخته و وصل می‌شود","🆕 Automatic: a new key is made and linked"))}</option>`+free.map(k=>`<option value="${esc(k.id)}">${esc(k.id)} · ${k.port} · v${esc(k.ver)}${k.obfs!=="off"?" · "+esc(k.obfs):""}</option>`).join("");
  if(cur&&free.some(k=>k.id===cur)) $("nkey").value=cur
}
function skVerSw(){const v=$("skVer").value, v6=v==="6"; if(v6) $("skObfs").value="off"; $("skObfs").disabled=v6; $("skMode").classList.toggle("hid",!v6); if(!v6) $("skMode").value="default";
  $("skWarn").innerText=(+v>=4&&!v6&&$("skObfs").value==="tls")?L("⛔ obfs tls با Snell v4/v5 کار نمی‌کند (آزمون واقعی با کلاینت مرجع: tls ناموفق، http و بدون obfs موفق). obfs را خاموش یا http بگذار، یا برای tls از v3 استفاده کن.","⛔ obfs tls does not work with Snell v4/v5 (field test with the reference client: tls failed, http and off worked). Use obfs off or http, or v3 for tls."):""}
async function snellKeyAdd(){
  const n=Math.min(Math.max(parseInt($("skCount").value)||1,1),20); let err="";
  for(let i=0;i<n;i++){
    const r=await api("/api/snell/key","POST",{port:i===0?$("skPort").value:"",obfs:$("skObfs").value,ver:$("skVer").value,mode:$("skMode").value});
    if(!r.ok){err=r.msg||"Error";break}
  }
  $("skPort").value=""; if(err) alert(err); loadSnell()
}
async function snellKeyDel(id){ if(!confirm(L("حذف کلید ","Delete key ")+id+"؟")) return; const r=await api("/api/snell/key/del","POST",{id}); if(!r.ok) alert(r.msg||"Error"); loadSnell() }
async function snellRegen(){
  if(!confirm(L("کلید جدید ساخته می‌شود و همه‌ی کلاینت‌ها باید آن را عوض کنند. ادامه؟","A new key is generated; every client must change it. Continue?"))) return;
  const r=await api("/api/snell/regen","POST",{}); if(!r.ok) alert(r.msg||"Error"); loadSnell()
}
// ---- AmneziaWG
let awgPoll=null;
async function loadAwg(live){
  const d=await api("/api/awg"); if(!d||d.err) return; const j=d.job||{};
  const st=[(d.installed?"✅ ":"▫️ ")+L("نصب: ","Installed: ")+(d.installed?(d.module?"kernel module":(d.userspace?"amneziawg-go":L("بدون ماژول","no module")))+(d.ver?" · "+d.ver:""):L("نشده","no")),
    (d.up?"✅ ":"▫️ ")+L("سرویس: ","Service: ")+(d.up?L("روشن (UDP ","running (UDP ")+d.port+")":L("خاموش","off")),
    (d.ok31?"✅ ":"⚠️ ")+L("هستهٔ لینوکس: ","Linux kernel: ")+d.kernel+(d.ok31?"":L(" — پروفایل ۳.۱ به هستهٔ ۶.۷ یا بالاتر نیاز دارد","  — the 3.1 profile needs kernel 6.7+"))];
  if(d.on&&d.fw==="ufw") st.push(L("ufw: پورت UDP باز شد. فایروال هاست را هم باید خودت باز کنی.","ufw: the UDP port was opened. Open it in your provider's firewall too."));
  $("awgStatus").innerHTML=st.map(x=>`<div>${esc(x)}</div>`).join("");
  $("awgJob").innerHTML=(j.steps||[]).map(x=>`<div>${x.ok?"✅":"❌"} ${esc(x.t)}${x.ok?"":"<br><span style='color:var(--wn)'>"+esc(x.x||"")+"</span>"}</div>`).join("");
  $("awgKern").disabled=!!j.run; $("awgKern").classList.toggle("hid",!!d.ok31);
  $("awgInst").disabled=!!j.run; $("awgInst").innerText=j.run?L("در حال نصب…","Installing…"):(d.installed?L("نصب دوباره","Reinstall"):L("نصب AmneziaWG","Install AmneziaWG"));
  $("awgTog").innerText=d.on?L("خاموش کردن","Turn off"):L("فعال‌سازی","Enable");
  if(!live){ if(document.activeElement!==$("awgPort")) $("awgPort").value=d.port||"";
  if(!d.on) $("awgProf").value=d.profile; $("awgProf").disabled=!!d.on; }
  const p=d.params; $("awgParams").innerHTML=p?"Profile "+esc(d.profile)+" · Jc="+p.jc+" Jmin="+p.jmin+" Jmax="+p.jmax+" S1-4="+[p.s1,p.s2,p.s3,p.s4].join("/")+" H1-4="+[p.h1,p.h2,p.h3,p.h4].map(esc).join("/")+(p.hpk_fp?" · key fp "+esc(p.hpk_fp):"")+(p.cpa?" · pad "+esc(p.cpa):"")+` · MTU ${d.mtu} <a href="#" onclick="awgRegen();return false">${esc(L("پارامترهای جدید","new parameters"))}</a>`:"";
  window._awgPeers=d.peers||[];
  $("awgPeers").innerHTML=(d.peers||[]).length?`<table style="width:100%;font-size:.76rem;border-collapse:collapse"><tr style="color:var(--mu)"><td>${esc(L("نام","Name"))}</td><td>${esc(L("مصرف","Used"))}</td><td>${esc(L("انقضا","Expiry"))}</td><td>${esc(L("اتصال","Link"))}</td><td></td></tr>`
    +d.peers.map(a=>`<tr style="border-top:1px solid var(--bd)"><td><b>${esc(a.u)}</b>${a.over?" ⛔":""}${a.en==="B"?` <span style="color:var(--pr)" title="${esc(a.inw?L("سرور ۲ این پورت را نتوانست بردارد؛ پورت را عوض کن","Server 2 could not take this port over; change the port"):L("ورود از سرور ۲","Enters through server 2"))}">In S2${a.inw?" ⚠":""}</span>`:""}${a.tm==="tunnel"?` <span style="color:var(--pr)" title="${esc(L("خروج از سرور ۲ (تانل)","Leaves through server 2 (tunnel)"))}">Out S2</span>`:""}<br><span style="color:var(--mu)">${esc(a.ip)}</span></td><td>${esc(a.ugb)} / ${a.q>0?esc(a.q+" GB"):"∞"}</td><td>${esc(a.exp)}${a.exp!=="Never"?" ("+a.dl+esc(L(" روز"," d"))+")":""}</td><td>${a.hs==null?esc(L("بدون هندشیک","no handshake")):esc(a.hs+" s")}${a.ep?"<br><span style='color:var(--mu)'>"+esc(a.ep)+"</span>":""}</td><td style="white-space:nowrap">${acts("awg",a.u)}</td></tr>`).join("")+"</table>":"";
  if(j.run&&!awgPoll) awgPoll=setInterval(loadAwg,3000);
  if(!j.run&&awgPoll){clearInterval(awgPoll); awgPoll=null}
}
async function awgInstall(){
  if(!confirm(L("AmneziaWG از PPA رسمی Amnezia نصب می‌شود (ماژول کرنل با DKMS ساخته می‌شود؛ چند دقیقه طول می‌کشد). SSH، Dropbear و Snell تغییری نمی‌کنند. ادامه؟","AmneziaWG will be installed from the official Amnezia PPA (the kernel module is built with DKMS; takes a few minutes). SSH, Dropbear and Snell are not changed. Continue?"))) return;
  await api("/api/awg/install","POST",{}); loadAwg()
}
async function awgKernel(){
  if(!confirm(L("کرنل جدید (HWE ۶.۸) نصب می‌شود؛ چند دقیقه طول می‌کشد. سرور ری‌استارت نمی‌شود: بعد از پایان، خودت و آگاهانه ری‌استارت کن (SSH، Dropbear، Snell و پنل ۱ تا ۳ دقیقه قطع می‌شوند) و بعد AmneziaWG را نصب کن. فقط اوبونتو. ادامه؟","A new kernel (HWE 6.8) will be installed; it takes a few minutes. The server is NOT restarted: restart it yourself afterwards (SSH, Dropbear, Snell and the panel are down for 1-3 minutes), then install AmneziaWG. Ubuntu only. Continue?"))) return;
  const r=await api("/api/awg/kernel","POST",{}); if(!r.ok) alert(r.msg||"Error"); loadAwg()
}
async function awgToggle(){
  const d=await api("/api/awg"), r=await api("/api/awg","POST",{on:!d.on,port:$("awgPort").value,profile:$("awgProf").value});
  if(!r.ok) alert(r.msg||"Error"); else if(r.regenerated&&(d.peers||[]).length) alert(L("پارامترها عوض شد: کانفیگ همهٔ اکانت‌ها را دوباره دانلود و وارد کن.","Parameters changed: download and import every account's config again."));
  loadAwg()
}
async function awgRegen(){
  if(!confirm(L("پارامترها و کلید سرور جدید ساخته می‌شود و کانفیگ همهٔ اکانت‌ها باید دوباره وارد شود. ادامه؟","New parameters will be generated; every account must import its config again. Continue?"))) return;
  const r=await api("/api/awg/regen","POST",{}); if(!r.ok) alert(r.msg||"Error"); loadAwg()
}
async function awgDl(u){
  const fmt=$("awgFmt").value, r=await fetch("/api/awg/file?u="+encodeURIComponent(u)+"&fmt="+fmt,{headers:{"Authorization":"Bearer "+tok}});
  if(!r.ok){alert("Error");return}
  const nm=((r.headers.get("Content-Disposition")||"").match(/filename="([^"]+)"/)||[])[1]||("ck-"+u+".conf");
  const bl=await r.blob(), a=document.createElement("a"); a.href=URL.createObjectURL(bl); a.download=nm; document.body.appendChild(a); a.click(); a.remove(); setTimeout(()=>URL.revokeObjectURL(a.href),2000)
}
async function awgCap(u){
  const e=$("awgCapOut"); e.style.display="block"; e.innerText=L("۱۰ ثانیه گوش می‌دهم… الان در کلاینت وصل شو.","Listening for 10 s… connect in the client now.");
  const r=await api("/api/awg/capture","POST",{u,secs:10}); if(!r.ok){e.innerText=r.msg||"Error";return}
  const V={ok:L("هندشیک موفق است: کلاینت وصل است.","Handshake is fresh: the client is connected."),
    none:L("هیچ بستهٔ UDP به این پورت نرسید: آدرس، پورت یا فایروال (هاست و سرور) را بررسی کن.","No UDP packet reached the port: check the address, the port and the firewalls (provider and server)."),
    params:L("بسته می‌رسد ولی endpoint هم‌تای کلاینت هیچ‌وقت عوض نشد: S1–S4، H1–H4 یا کلید HeaderProtectionKey کلاینت با سرور فرق دارد. کانفیگ را دوباره از همین‌جا دانلود و وارد کن.","Packets arrive but the peer's endpoint never changed: S1-S4, H1-H4 or the HeaderProtectionKey differ between client and server. Download the config again and re-import it."),
    handshake:L("endpoint عوض شد ولی هندشیک کامل نشد: معمولاً I1/مبهم‌سازی نمی‌خواند یا کلید این اکانت نیست. کانفیگ تازه وارد کن.","The endpoint changed but no handshake completed: usually I1/obfuscation does not match, or the key is not this account's. Import a fresh config."),
    over:L("این اکانت حجم یا تاریخش تمام شده؛ از اینترفیس برداشته شده است.","This account is over its volume or date; its peer is removed from the interface.")}[r.verdict];
  e.innerText=V+"\n"+L("(تفسیر، نه اثبات؛ قاعده‌ها از مستند نصب‌کنندهٔ AmneziaWG)","(an interpretation, not proof; rules from the AmneziaWG installer documentation)")+"\n"+(r.rows||[]).map(x=>`${x.ip}  → ${x.in} pk / ${x.bin} B   ← ${x.out} pk / ${x.bout} B`).join("\n")+`\nrx ${r.rx} B · tx ${r.tx} B · endpoint ${r.ep||"-"} · handshake ${r.hs==null?"-":r.hs+" s ago"}`
}
function awgEdit(u){
  const a=(window._awgPeers||[]).find(x=>x.u===u); if(!a) return;
  $("awEu").value=u; $("awETit").innerText=L("ویرایش اکانت AmneziaWG: ","Edit AmneziaWG account: ")+u;
  $("awEex").value=a.tm==="tunnel"?"B":"A"; $("awEen").value=a.en==="B"?"B":"A"; $("awEq").value=a.q; $("awEd").value=""; $("awEnever").checked=false; $("awErst").checked=false; $("awEkey").checked=false;
  $("awEexp").innerText=L("انقضای فعلی: ","Current expiry: ")+a.exp+(a.exp!=="Never"?" ("+a.dl+L(" روز مانده"," days left")+")":"");
  $("awEdit").classList.remove("hid")
}
async function awgSave(){
  const b={edit:1,u:$("awEu").value,q:$("awEq").value,d:$("awEd").value||"0",rst:$("awErst").checked,never:$("awEnever").checked,newkey:$("awEkey").checked,tm:$("awEex").value==="B"?"tunnel":"direct",en:$("awEen").value};
  const r=await api("/api/awg/peer","POST",b); if(!r.ok){alert(r.msg||"Error");return}
  $("awEdit").classList.add("hid"); loadAwg()
}
async function awgDel(u){ if(!confirm(L("حذف اکانت AmneziaWG ","Delete AmneziaWG account ")+u+"؟")) return; await api("/api/awg/peer/del","POST",{u}); $("awgCapOut").style.display="none"; loadAwg() }
let wguPoll=null;
async function loadWgu(live){
  const d=await api("/api/wgu"); if(!d||d.err) return; const j=d.job||{};
  const st=[(d.installed?"✅ ":"▫️ ")+L("نصب: ","Installed: ")+(d.installed?(d.support==="kernel"?"kernel module":(d.support==="go"?"wireguard-go":L("بدون پشتیبانی","no support"))):L("نشده","no")),
    (d.up?"✅ ":"▫️ ")+L("سرویس: ","Service: ")+(d.up?L("روشن (UDP ","running (UDP ")+d.port+")":L("خاموش","off"))];
  if(d.on&&d.fw==="ufw") st.push(L("ufw: پورت UDP باز شد. فایروال هاست را هم باید خودت باز کنی.","ufw: the UDP port was opened. Open it in your provider's firewall too."));
  $("wguStatus").innerHTML=st.map(x=>`<div>${esc(x)}</div>`).join("");
  $("wguJob").innerHTML=(j.steps||[]).map(x=>`<div>${x.ok?"✅":"❌"} ${esc(x.t)}${x.ok?"":"<br><span style='color:var(--wn)'>"+esc(x.x||"")+"</span>"}</div>`).join("");
  $("wguInst").disabled=!!j.run; $("wguInst").innerText=j.run?L("در حال نصب…","Installing…"):(d.installed?L("نصب دوباره","Reinstall"):L("نصب WireGuard","Install WireGuard"));
  $("wguTog").innerText=d.on?L("خاموش کردن","Turn off"):L("فعال‌سازی","Enable");
  if(!live&&document.activeElement!==$("wguPort")) $("wguPort").value=d.port||"";
  window._wguPeers=d.peers||[];
  $("wguPeers").innerHTML=(d.peers||[]).length?`<table style="width:100%;font-size:.76rem;border-collapse:collapse"><tr style="color:var(--mu)"><td>${esc(L("نام","Name"))}</td><td>${esc(L("مصرف","Used"))}</td><td>${esc(L("انقضا","Expiry"))}</td><td>${esc(L("اتصال","Link"))}</td><td></td></tr>`
    +d.peers.map(a=>`<tr style="border-top:1px solid var(--bd)"><td><b>${esc(a.u)}</b>${a.over?" ⛔":""}${a.en==="B"?` <span style="color:var(--pr)" title="${esc(a.inw?L("سرور ۲ این پورت را نتوانست بردارد؛ پورت را عوض کن","Server 2 could not take this port over; change the port"):L("ورود از سرور ۲","Enters through server 2"))}">In S2${a.inw?" ⚠":""}</span>`:""}${a.tm==="tunnel"?` <span style="color:var(--pr)" title="${esc(L("خروج از سرور ۲ (تانل)","Leaves through server 2 (tunnel)"))}">Out S2</span>`:""}<br><span style="color:var(--mu)">${esc(a.ip)}</span></td><td>${esc(a.ugb)} / ${a.q>0?esc(a.q+" GB"):"∞"}</td><td>${esc(a.exp)}${a.exp!=="Never"?" ("+a.dl+esc(L(" روز"," d"))+")":""}</td><td>${a.hs==null?esc(L("بدون هندشیک","no handshake")):esc(a.hs+" s")}${a.ep?"<br><span style='color:var(--mu)'>"+esc(a.ep)+"</span>":""}</td><td style="white-space:nowrap">${acts("wgu",a.u)}</td></tr>`).join("")+"</table>":"";
  if(j.run&&!wguPoll) wguPoll=setInterval(loadWgu,3000);
  if(!j.run&&wguPoll){clearInterval(wguPoll); wguPoll=null}
}
async function udpCapShow(out,r,msgs){
  const e=$(out); if(!r.ok){e.innerText=r.msg||"Error";return}
  e.innerText=msgs[r.verdict]+"\n"+L("(تفسیر، نه اثبات)","(an interpretation, not proof)")+"\n"+(r.rows||[]).map(x=>`${x.ip}  → ${x.in} pk / ${x.bin} B   ← ${x.out} pk / ${x.bout} B`).join("\n")
    +(r.rx!==undefined?`\nrx ${r.rx} B · tx ${r.tx} B · endpoint ${r.ep||"-"} · handshake ${r.hs==null?"-":r.hs+" s ago"}`:"")+(r.log?"\n--- log ---\n"+r.log:"")
}
async function wguCap(u){
  const e=$("wguCapOut"); e.style.display="block"; e.innerText=L("۱۰ ثانیه گوش می‌دهم… الان در برنامهٔ WireGuard وصل شو.","Listening for 10 s… connect in the WireGuard app now.");
  const r=await api("/api/wgu/capture","POST",{u,secs:10});
  udpCapShow("wguCapOut",r,{ok:L("هندشیک موفق است: کلاینت وصل است. اگر اینترنت نمی‌آید مشکل از مسیر برگشت/NAT سرور است.","Handshake is fresh: the client is connected. If there is no internet, the problem is the return path / NAT on the server."),
    none:L("هیچ بستهٔ UDP به این پورت نرسید: پورت در فایروال هاست/سرور بسته است یا ISP یا فیلترینگ بسته را نمی‌رساند (WireGuard ساده را فیلترینگ ایران معمولاً می‌بندد؛ AmneziaWG را امتحان کن).","No UDP packet reached the port: the port is closed in the provider/server firewall, or the ISP / censorship drops it (plain WireGuard is commonly blocked in Iran; try AmneziaWG)."),
    handshake:L("بسته می‌رسد ولی هندشیک کامل نشد: کلید این اکانت با کانفیگ کلاینت یکی نیست (کانفیگ را دوباره دانلود کن) یا پاسخ سرور به کلاینت نمی‌رسد (بستهٔ برگشتی فیلتر می‌شود).","Packets arrive but no handshake completed: the client's key is not this account's (download the config again) or the server's reply never reaches the client (filtered)."),
    over:L("این اکانت حجم یا تاریخش تمام شده.","This account is over its volume or date.")})
}
async function hyCap(){
  const e=$("hyCapOut"); e.style.display="block"; e.innerText=L("۱۰ ثانیه گوش می‌دهم… الان در کلاینت Hysteria وصل شو.","Listening for 10 s… connect in the Hysteria client now.");
  const r=await api("/api/hy2/capture","POST",{secs:10});
  udpCapShow("hyCapOut",r,{down:L("سرویس Hysteria روشن نیست؛ لاگ پایین را ببین.","The Hysteria service is not running; see the log below."),
    none:L("هیچ بستهٔ UDP به این پورت نرسید: پورت در فایروال هاست/سرور بسته است یا ISP/فیلترینگ UDP یا QUIC را می‌بندد. پورت دیگری (بالای ۱۰۰۰۰) امتحان کن.","No UDP packet reached the port: the port is closed in the provider/server firewall, or the ISP / censorship drops UDP or QUIC. Try another port (above 10000)."),
    seen:L("بسته‌ها به سرور می‌رسند: مشکل از احراز هویت/گواهی است. نام کاربری و رمز لینک، pinSHA256 و SNI را در کلاینت چک کن و لاگ پایین را ببین.","Packets reach the server: the problem is authentication / the certificate. Check the user name and password, pinSHA256 and SNI in the client, and see the log below.")})
}
async function wguInstall(){
  if(!confirm(L("بستهٔ wireguard-tools از مخزن رسمی سیستم نصب می‌شود. SSH، Dropbear و Snell تغییری نمی‌کنند. ادامه؟","The wireguard-tools package will be installed from the system repository. SSH, Dropbear and Snell are not changed. Continue?"))) return;
  await api("/api/wgu/install","POST",{}); loadWgu()
}
async function wguToggle(){
  const d=await api("/api/wgu"), np=$("wguPort").value, chg=d.on&&np&&+np!==d.port, r=await api("/api/wgu","POST",{on:chg?true:!d.on,port:np});
  if(!r.ok) alert(r.msg||"Error"); loadWgu()
}
async function wguDl(u){
  const fmt=$("wguFmt").value, r=await fetch("/api/wgu/file?u="+encodeURIComponent(u)+"&fmt="+fmt,{headers:{"Authorization":"Bearer "+tok}});
  if(!r.ok){alert("Error");return}
  const nm=((r.headers.get("Content-Disposition")||"").match(/filename="([^"]+)"/)||[])[1]||("ck-wg-"+u+".conf");
  const bl=await r.blob(), a=document.createElement("a"); a.href=URL.createObjectURL(bl); a.download=nm; document.body.appendChild(a); a.click(); a.remove(); setTimeout(()=>URL.revokeObjectURL(a.href),2000)
}
function wguEdit(u){
  const a=(window._wguPeers||[]).find(x=>x.u===u); if(!a) return;
  $("wgEu").value=u; $("wgETit").innerText=L("ویرایش اکانت WireGuard: ","Edit WireGuard account: ")+u;
  $("wgEex").value=a.tm==="tunnel"?"B":"A"; $("wgEen").value=a.en==="B"?"B":"A"; $("wgEq").value=a.q; $("wgEd").value=""; $("wgEnever").checked=false; $("wgErst").checked=false; $("wgEkey").checked=false;
  $("wgEexp").innerText=L("انقضای فعلی: ","Current expiry: ")+a.exp+(a.exp!=="Never"?" ("+a.dl+L(" روز مانده"," days left")+")":"");
  $("wgEdit").classList.remove("hid")
}
async function wguSave(){
  const b={edit:1,u:$("wgEu").value,q:$("wgEq").value,d:$("wgEd").value||"0",rst:$("wgErst").checked,never:$("wgEnever").checked,newkey:$("wgEkey").checked,tm:$("wgEex").value==="B"?"tunnel":"direct",en:$("wgEen").value};
  const r=await api("/api/wgu/peer","POST",b); if(!r.ok){alert(r.msg||"Error");return}
  $("wgEdit").classList.add("hid"); loadWgu()
}
async function wguDel(u){ if(!confirm(L("حذف اکانت WireGuard ","Delete WireGuard account ")+u+"؟")) return; await api("/api/wgu/peer/del","POST",{u}); loadWgu() }
let hyPoll=null;
async function loadHy(live){
  const d=await api("/api/hy2"); if(!d||d.err) return; const j=d.job||{};
  const st=[(d.installed?"✅ ":"▫️ ")+L("نصب: ","Installed: ")+(d.installed?(d.ver||"ok"):L("نشده","no")),
    (d.up?"✅ ":"▫️ ")+L("سرویس: ","Service: ")+(d.up?L("روشن (UDP ","running (UDP ")+d.port+")":L("خاموش","off"))];
  if(d.on&&d.fw==="ufw") st.push(L("ufw: پورت UDP باز شد. فایروال هاست را هم باید خودت باز کنی.","ufw: the UDP port was opened. Open it in your provider's firewall too."));
  $("hyStatus").innerHTML=st.map(x=>`<div>${esc(x)}</div>`).join("");
  $("hyJob").innerHTML=(j.steps||[]).map(x=>`<div>${x.ok?"✅":"❌"} ${esc(x.t)}${x.ok?"":"<br><span style='color:var(--wn)'>"+esc(x.x||"")+"</span>"}</div>`).join("");
  $("hyInst").disabled=!!j.run; $("hyInst").innerText=j.run?L("در حال نصب…","Installing…"):(d.installed?L("نصب دوباره","Reinstall"):L("نصب Hysteria 2","Install Hysteria 2"));
  $("hyTog").innerText=d.on?L("خاموش کردن","Turn off"):L("فعال‌سازی","Enable");
  if(!live&&document.activeElement!==$("hyPort")) $("hyPort").value=d.port||"";
  window._hyPeers=d.peers||[];
  $("hyPeers").innerHTML=(d.peers||[]).length?`<table style="width:100%;font-size:.76rem;border-collapse:collapse"><tr style="color:var(--mu)"><td>${esc(L("نام","Name"))}</td><td>${esc(L("مصرف","Used"))}</td><td>${esc(L("انقضا","Expiry"))}</td><td></td></tr>`
    +d.peers.map(a=>`<tr style="border-top:1px solid var(--bd)"><td><b>${esc(a.u)}</b>${a.over?" ⛔":""}${a.en==="B"?` <span style="color:var(--pr)" title="${esc(a.inw?L("سرور ۲ این پورت را نتوانست بردارد؛ پورت را عوض کن","Server 2 could not take this port over; change the port"):L("ورود از سرور ۲","Enters through server 2"))}">In S2${a.inw?" ⚠":""}</span>`:""}${a.tm==="tunnel"?` <span style="color:var(--pr)" title="${esc(L("خروج با IP سرور ۲","Leaves with server 2's IP"))}">Out S2</span>`:""}</td><td>${esc(a.ugb)} / ${a.q>0?esc(a.q+" GB"):"∞"}</td><td>${esc(a.exp)}${a.exp!=="Never"?" ("+a.dl+esc(L(" روز"," d"))+")":""}</td><td style="white-space:nowrap">${acts("hy2",a.u)}</td></tr>`).join("")+"</table>":"";
  if(j.run&&!hyPoll) hyPoll=setInterval(loadHy,3000);
  if(!j.run&&hyPoll){clearInterval(hyPoll); hyPoll=null}
}
async function hyInstall(){
  if(!confirm(L("فایل Hysteria 2 از GitHub (انتشار رسمی apernet/hysteria) دانلود و با SHA-256 بررسی می‌شود. SSH، Dropbear و Snell تغییری نمی‌کنند. ادامه؟","The Hysteria 2 binary will be downloaded from GitHub (official apernet/hysteria release) and checked with SHA-256. SSH, Dropbear and Snell are not changed. Continue?"))) return;
  await api("/api/hy2/install","POST",{}); loadHy()
}
async function hyToggle(){
  const d=await api("/api/hy2"), np=$("hyPort").value, chg=d.on&&np&&+np!==d.port, r=await api("/api/hy2","POST",{on:chg?true:!d.on,port:np});             // a new port while it runs = apply it, not turn off
  if(!r.ok) alert(r.msg||"Error"); loadHy()
}
async function hyDl(u){
  const fmt=$("hyFmt").value, r=await fetch("/api/hy2/file?u="+encodeURIComponent(u)+"&fmt="+fmt,{headers:{"Authorization":"Bearer "+tok}});
  if(!r.ok){alert("Error");return}
  const nm=((r.headers.get("Content-Disposition")||"").match(/filename="([^"]+)"/)||[])[1]||("ck-hy2-"+u+".txt");
  const bl=await r.blob(), a=document.createElement("a"); a.href=URL.createObjectURL(bl); a.download=nm; document.body.appendChild(a); a.click(); a.remove(); setTimeout(()=>URL.revokeObjectURL(a.href),2000)
}
function hyEdit(u){
  const a=(window._hyPeers||[]).find(x=>x.u===u); if(!a) return;
  $("hyEu").value=u; $("hyETit").innerText=L("ویرایش اکانت Hysteria 2: ","Edit Hysteria 2 account: ")+u;
  $("hyEex").value=a.tm==="tunnel"?"B":"A"; $("hyEen").value=a.en==="B"?"B":"A"; $("hyEq").value=a.q; $("hyEd").value=""; $("hyEnever").checked=false; $("hyErst").checked=false; $("hyEkey").checked=false;
  $("hyEexp").innerText=L("انقضای فعلی: ","Current expiry: ")+a.exp+(a.exp!=="Never"?" ("+a.dl+L(" روز مانده"," days left")+")":"");
  $("hyEdit").classList.remove("hid")
}
async function hySave(){
  const b={edit:1,u:$("hyEu").value,q:$("hyEq").value,d:$("hyEd").value||"0",rst:$("hyErst").checked,never:$("hyEnever").checked,newkey:$("hyEkey").checked,tm:$("hyEex").value==="B"?"tunnel":"direct",en:$("hyEen").value};
  const r=await api("/api/hy2/peer","POST",b); if(!r.ok){alert(r.msg||"Error");return}
  $("hyEdit").classList.add("hid"); loadHy()
}
async function hyDel(u){ if(!confirm(L("حذف اکانت Hysteria 2 ","Delete Hysteria 2 account ")+u+"؟")) return; await api("/api/hy2/peer/del","POST",{u}); loadHy() }
// ---- VLESS Reality
let rlPoll=null;
async function loadRl(live){
  const d=await api("/api/reality"); if(!d||d.err) return; const j=d.job||{};
  const st=[(d.installed?"✅ ":"▫️ ")+L("نصب: ","Installed: ")+(d.installed?(d.ver||"xray"):L("نشده","no")),(d.up?"✅ ":"▫️ ")+L("سرویس: ","Service: ")+(d.up?L("روشن (TCP ","running (TCP ")+d.port+")":L("خاموش","off"))];
  if(d.on&&d.fw==="ufw") st.push(L("ufw: پورت TCP باز شد. فایروال هاست را هم باید خودت باز کنی.","ufw: the TCP port was opened. Open it in your provider's firewall too."));
  $("rlStatus").innerHTML=st.map(x=>`<div>${esc(x)}</div>`).join("");
  $("rlJob").innerHTML=(j.steps||[]).map(x=>`<div>${x.ok?"✅":"❌"} ${esc(x.t)}${x.ok?"":"<br><span style='color:var(--wn)'>"+esc(x.x||"")+"</span>"}</div>`).join("");
  $("rlInst").disabled=!!j.run; $("rlInst").innerText=j.run?L("در حال نصب…","Installing…"):(d.installed?L("نصب دوباره (آخرین نسخه)","Reinstall (latest)"):L("نصب Xray","Install Xray"));
  $("rlTog").innerText=d.on?L("خاموش کردن","Turn off"):L("فعال‌سازی خودکار","Enable (automatic)");
  if(!live){ if(document.activeElement!==$("rlPort")) $("rlPort").value=d.on?d.port:""; if(document.activeElement!==$("rlSni")) $("rlSni").value=d.on?d.sni:"";
  $("rlFp").value=d.fp||"chrome"; }
  $("rlParams").innerHTML=d.sni?`SNI ${esc(d.sni)} · fp ${esc(d.fp)} · flow xtls-rprx-vision · key fp ${esc(d.pbk_fp)} · shortId ${esc(d.sid)} <a href="#" onclick="rlScan();return false">${esc(L("تست دوبارهٔ سایت‌ها","re-test sites"))}</a> · <a href="#" onclick="rlRegen();return false">${esc(L("کلید جدید","new keys"))}</a>`:"";
  $("rlTests").innerHTML=(d.tests||[]).length?(d.tests).map(t=>`${t.ok&&t.h2?"✅":"❌"} ${esc(t.host)} ${t.ok?t.ms+" ms":"—"}${t.ok&&!t.h2?" (no h2)":""}${t.host===d.sni?" ← "+esc(L("انتخاب‌شده","chosen")):""}`).join(" · "):"";
  window._rlPeers=d.peers||[];
  $("rlPeers").innerHTML=(d.peers||[]).length?`<table style="width:100%;font-size:.76rem;border-collapse:collapse"><tr style="color:var(--mu)"><td>${esc(L("نام","Name"))}</td><td>${esc(L("مصرف","Used"))}</td><td>${esc(L("انقضا","Expiry"))}</td><td>IP</td><td></td></tr>`
    +d.peers.map(a=>`<tr style="border-top:1px solid var(--bd)"><td><b>${esc(a.u)}</b>${a.over?" ⛔":""}${a.en==="B"?` <span style="color:var(--pr)" title="${esc(a.inw?L("سرور ۲ این پورت را نتوانست بردارد؛ پورت را عوض کن","Server 2 could not take this port over; change the port"):L("ورود از سرور ۲","Enters through server 2"))}">In S2${a.inw?" ⚠":""}</span>`:""}${a.tm==="tunnel"?` <span style="color:var(--pr)" title="${esc(L("خروج از سرور ۲ (تانل)","Leaves through server 2 (tunnel)"))}">Out S2</span>`:""}<br><span style="color:var(--mu)">id ${esc(a.fp)}</span></td><td>${esc(a.ugb)} / ${a.q>0?esc(a.q+" GB"):"∞"}</td><td>${esc(a.exp)}${a.exp!=="Never"?" ("+a.dl+esc(L(" روز"," d"))+")":""}</td><td>${a.ips.length}/${a.lim>0?a.lim:"∞"}${a.ips.length?"<br><span style='color:var(--mu);font-size:.7rem'>"+a.ips.map(esc).join(", ")+"</span>":""}${a.blocked.length?"<br><span style='color:var(--wn)'>⛔ "+a.blocked.map(esc).join(", ")+"</span>":""}</td><td style="white-space:nowrap">${acts("rl",a.u)}</td></tr>`).join("")+"</table>":"";
  if(j.run&&!rlPoll) rlPoll=setInterval(loadRl,3000);
  if(!j.run&&rlPoll){clearInterval(rlPoll); rlPoll=null}
}
async function rlInstall(){
  if(!confirm(L("آخرین نسخهٔ Xray-core از GitHub رسمی XTLS دانلود می‌شود (چک‌سام SHA-256 با فایل .dgst منتشرشده مقایسه می‌شود). SSH، Dropbear، Snell و AmneziaWG تغییری نمی‌کنند. ادامه؟","The latest Xray-core is downloaded from XTLS's official GitHub (SHA-256 is compared with the published .dgst). SSH, Dropbear, Snell and AmneziaWG are not changed. Continue?"))) return;
  await api("/api/reality/install","POST",{}); loadRl()
}
async function rlToggle(){
  const d=await api("/api/reality");
  if(!d.on&&!confirm(L("پورت، سایت پوششی و کلیدها خودکار انتخاب می‌شوند (تست سایت‌ها از خود سرور حدود ۶ ثانیه طول می‌کشد). ادامه؟","The port, camouflage site and keys are chosen automatically (testing the sites from the server takes about 6 seconds). Continue?"))) return;
  const r=await api("/api/reality","POST",{on:!d.on,port:$("rlPort").value,sni:$("rlSni").value,fp:$("rlFp").value}); if(!r.ok) alert(r.msg||"Error"); loadRl()
}
async function rlScan(){ const r=await api("/api/reality/scan","POST",{}); if(!r.ok) alert(r.msg||"Error"); else alert(r.best?L("بهترین سایت: ","Best site: ")+r.best+L(" (برای عوض کردن، SNI را در کادر بنویس و «فعال‌سازی» را بزن؛ بدون تغییر ماند.)"," (to switch, type it into the SNI box and press Enable; nothing was changed)"):L("هیچ سایتی TLS 1.3 + HTTP/2 نداد.","No site answered with TLS 1.3 + HTTP/2.")); loadRl() }
async function rlRegen(){
  if(!confirm(L("کلید عمومی و shortId جدید ساخته می‌شود و لینک همهٔ اکانت‌ها باید دوباره وارد شود. ادامه؟","A new public key and short id are generated; every account must import its link again. Continue?"))) return;
  const r=await api("/api/reality/regen","POST",{}); if(!r.ok) alert(r.msg||"Error"); loadRl()
}
async function rlDl(u){
  const fmt=$("rlFmt").value, r=await fetch("/api/reality/file?u="+encodeURIComponent(u)+"&fmt="+fmt,{headers:{"Authorization":"Bearer "+tok}});
  if(!r.ok){alert("Error");return}
  const nm=((r.headers.get("Content-Disposition")||"").match(/filename="([^"]+)"/)||[])[1]||("ck-"+u+".txt");
  const bl=await r.blob(), a=document.createElement("a"); a.href=URL.createObjectURL(bl); a.download=nm; document.body.appendChild(a); a.click(); a.remove(); setTimeout(()=>URL.revokeObjectURL(a.href),2000);
  if(fmt==="link"){try{await navigator.clipboard.writeText(await (await fetch(URL.createObjectURL(bl))).text())}catch(x){}}
}
async function rlCap(u){
  const e=$("rlCapOut"); e.style.display="block"; e.innerText=L("۱۰ ثانیه گوش می‌دهم… الان در کلاینت وصل شو.","Listening for 10 s… connect in the client now.");
  const r=await api("/api/reality/capture","POST",{u,secs:10}); if(!r.ok){e.innerText=r.msg||"Error";return}
  const V={ok:L("ترافیک همین اکانت شمرده شد: UUID، کلید عمومی، shortId و SNI درست است و کلاینت وصل است.","This account's traffic was counted: the UUID, public key, short id and SNI are right and the client is connected."),
    none:L("هیچ اتصالی به این پورت نرسید: آدرس، پورت یا فایروال (هاست و سرور) را بررسی کن.","No connection reached the port: check the address, the port and the firewalls (provider and server)."),
    auth:L("اتصال رسید ولی ترافیکی برای این اکانت شمرده نشد: UUID، کلید عمومی، shortId یا SNI کلاینت با سرور فرق دارد (در این حالت سرور مثل سایت پوششی رفتار می‌کند). لینک تازه از همین‌جا بگیر.","Connections arrived but nothing was counted for this account: the client's UUID, public key, short id or SNI differ from the server (the server then behaves like the camouflage site). Take a fresh link from here."),
    over:L("این اکانت حجم یا تاریخش تمام شده و از سرور برداشته شده است.","This account is over its volume or date and is left out of the server config.")}[r.verdict];
  e.innerText=V+"\n"+L("(تفسیر، نه اثبات؛ Reality شکست احراز هویت را از شبکه پنهان می‌کند و فقط شمارندهٔ اکانت قطعی است)","(an interpretation, not proof; Reality hides a failed login from the network, only the account's own counter is conclusive)")+"\n"+(r.rows||[]).map(x=>`${x.ip}:${x.port}  → ${x.c2s} B  ← ${x.s2c} B`).join("\n")+`\ncounted ${r.counted} B`
}
function rlEdit(u){
  const a=(window._rlPeers||[]).find(x=>x.u===u); if(!a) return;
  $("rlEu").value=u; $("rlETit").innerText=L("ویرایش اکانت Reality: ","Edit Reality account: ")+u; $("rlEex").value=a.tm==="tunnel"?"B":"A"; $("rlEen").value=a.en==="B"?"B":"A"; $("rlEq").value=a.q; $("rlEl").value=a.lim; $("rlEd").value=""; $("rlEnever").checked=false; $("rlErst").checked=false; $("rlEid").checked=false;
  $("rlEexp").innerText=L("انقضای فعلی: ","Current expiry: ")+a.exp+(a.exp!=="Never"?" ("+a.dl+L(" روز مانده"," days left")+")":""); $("rlEdit").classList.remove("hid")
}
async function rlSave(){
  const r=await api("/api/reality/peer","POST",{edit:1,u:$("rlEu").value,q:$("rlEq").value,l:$("rlEl").value,d:$("rlEd").value||"0",rst:$("rlErst").checked,never:$("rlEnever").checked,newid:$("rlEid").checked,tm:$("rlEex").value==="B"?"tunnel":"direct",en:$("rlEen").value});
  if(!r.ok){alert(r.msg||"Error");return} $("rlEdit").classList.add("hid"); loadRl()
}
async function rlDel(u){ if(!confirm(L("حذف اکانت Reality ","Delete Reality account ")+u+"؟")) return; await api("/api/reality/peer/del","POST",{u}); $("rlCapOut").style.display="none"; loadRl() }
async function loadAllow(){const d=await api("/api/allow"); $("alwList").value=(d.list||[]).join("\n"); $("alwMe").innerText=L("آدرس فعلی تو: ","Your current address: ")+(d.me||"")}
async function saveAllow(){
  const r=await api("/api/allow","POST",{list:$("alwList").value});
  alert(r.ok?(r.list.length?L("ذخیره شد. فقط این آدرس‌ها به پنل می‌رسند.","Saved. Only these addresses can reach the panel."):L("ذخیره شد: همه‌ی آدرس‌ها مجازند.","Saved: every address is allowed.")):(r.msg||"Error")); loadAllow()
}
async function loadCert(){loadAllow(); loadGame(); const d=await api("/api/cert"); $("plainSub").checked=!!d.plain_sub; $("certInfo").innerText=(d.https?"HTTPS: ON":L("HTTPS: OFF (HTTP ساده)","HTTPS: OFF (plain HTTP)"))+"\n"+(d.info||"")}
async function saveCert(){
  const dom=$("tlsUpDom").value.trim();
  const r=await api("/api/cert","POST",{cert:$("certPem").value,key:$("certKey").value});
  if(!r.ok){alert(r.msg||"Error");return}
  if(dom){const r2=await api("/api/tls/save","POST",{domain:dom}); if(!r2.ok) alert(r2.msg||"Error")}
  alert("گواهی جدید فعال شد (اتصال‌های بعدی از آن استفاده می‌کنند)"); $("certPem").value="";$("certKey").value="";$("tlsUpDom").value=""; loadCert(); loadTls(true);
}
// ---- SSH over TLS tab
const lst=s=>String(s||"").split(/[\s,;]+/).filter(Boolean);
function tlsSrcUi(){
  const own=$("tlsSrc").value==="own", pv=$("tlsProv").value;
  $("tlsFree").classList.toggle("hid",own); $("tlsOwnB").classList.toggle("hid",!own);
  $("tlsDuckN").classList.toggle("hid",pv!=="duckdns"); $("tlsDuckT").classList.toggle("hid",pv!=="duckdns"); $("tlsSufB").classList.toggle("hid",pv!=="custom");
  const N={sslip:L("نام دامنه از IP سرور ساخته می‌شود (مثل <bdi dir='ltr'>1-2-3-4.sslip.io</bdi>). بدون ثبت‌نام؛ ولی سقف گواهی Let's Encrypt بین همه‌ی کاربران این سرویس مشترک است و گاهی ممکن است رد شود. اگر رد شد سرویس دیگری را امتحان کن.","The name is built from the server IP (e.g. <bdi dir='ltr'>1-2-3-4.sslip.io</bdi>). No sign-up, but the Let's Encrypt certificate limit is shared by everyone using this service and it can occasionally refuse. If it does, try another service."),
    nip:L("نام دامنه از IP سرور ساخته می‌شود (مثل <bdi dir='ltr'>1-2-3-4.nip.io</bdi>). بدون ثبت‌نام؛ سقف گواهی Let's Encrypt بین همه‌ی کاربران این سرویس مشترک است. اگر رد شد sslip.io یا سرویس دیگری را امتحان کن.","The name is built from the server IP (e.g. <bdi dir='ltr'>1-2-3-4.nip.io</bdi>). No sign-up; the Let's Encrypt certificate limit is shared by everyone using this service. If it refuses, try sslip.io or another service."),
    duckdns:L("یک زیردامنه‌ی ثابت مثل <bdi dir='ltr'>name.duckdns.org</bdi>. در <bdi dir='ltr'>duckdns.org</bdi> حساب رایگان بساز، یک زیردامنه اضافه کن و توکن را از صفحه‌ی حساب اینجا بگذار؛ پنل خودش آن را به IP این سرور وصل می‌کند.","A fixed sub-domain such as <bdi dir='ltr'>name.duckdns.org</bdi>. Create a free account on <bdi dir='ltr'>duckdns.org</bdi>, add a sub-domain and paste the token from the account page; the panel points it to this server itself."),
    custom:L("هر سرویس wildcard-DNS که نام «IP-با-خط‌تیره.پسوند» را به همان IP حل کند. پنل قبل از درخواست گواهی بررسی می‌کند که نام واقعاً به این سرور اشاره کند.","Any wildcard-DNS service that resolves “IP-with-dashes.suffix” to that IP. Before asking for a certificate the panel checks that the name really points to this server."),
    own:L("یک رکورد A از دامنه‌ات به IP این سرور بزن (اگر Cloudflare داری روی «DNS only» بگذار). پنل قبل از درخواست گواهی همین را بررسی می‌کند.","Point an A record of your domain to this server's IP (with Cloudflare, set it to “DNS only”). The panel checks this before asking for the certificate.")};
  $("tlsProvNote").innerHTML=N[own?"own":pv]+"<br>"+(L("پورت 80 این سرور باید آزاد و از بیرون باز باشد (Let's Encrypt از آن تأیید می‌کند).","Port 80 of this server must be free and reachable from the internet (Let's Encrypt validates through it)."));
}
async function loadTls(init){
  let d; try{d=await api("/api/tls")}catch(e){return}
  tlsS=d; const c=d.cfg, m=d.cert||{}, j=d.job||{steps:[]};
  if(init){
    $("tlsOn").checked=!!c.on; $("tlsP1").value=(c.ports||[]).join(","); $("tlsP2").value=(c.tports||[]).join(","); $("tlsPerIp").value=c.perip; $("tlsStaging").checked=!!c.staging;
    $("tlsSrc").value=c.mode==="own"?"own":"free"; if(["sslip","nip","duckdns","custom"].includes(c.prov)) $("tlsProv").value=c.prov;
    $("tlsDom").value=c.mode==="own"?c.domain:""; $("tlsMail").value=c.email||""; $("tlsDuckName").value=c.duckname||""; $("tlsSuf").value=c.suffix||"";
    $("tlsDuckSet").innerText=c.duck?"(ذخیره شده)":""; tlsSrcUi();
  } else $("tlsOn").checked=!!c.on;
  const sv=Object.keys(d.svc||{}).filter(k=>!d.svc[k]).map(k=>k.replace("sshplus-",""));
  $("tlsStat").innerHTML=!c.on?'<span class="bdg wn">خاموش</span>':(d.up?'<span class="bdg ok">🟢 فعال</span>':'<span class="bdg er">🔴 سرویس بالا نیست</span> <span style="font-size:.75rem;color:var(--mu)" dir="ltr">'+esc(sv.join(", "))+'</span>')
    +(c.on?` <span class="bdg ok" dir="ltr">${esc((c.ports||[]).join(","))}</span> <span class="bdg wn" dir="ltr">${esc((c.tports||[]).join(","))}</span>`:"")
    +(!d.installed.stunnel?` <span class="bdg wn">${L("stunnel نصب نیست؛ با روشن‌کردن خودکار نصب می‌شود","stunnel is not installed; it is installed when you switch TLS on")}</span>`:"");
  const left=m.days, canRenew=!m.self&&(c.mode==="own"||c.mode==="free")&&!!c.domain;
  $("tlsRenewBtn").classList.toggle("hid",!canRenew);
  $("tlsCert").innerHTML=L(`دامنه: <b dir="ltr">${esc(c.domain||"—")}</b><br>گواهی برای: <b dir="ltr">${esc(m.cn||"—")}</b><br>صادرکننده: <span dir="ltr">${esc((m.issuer||"").replace(/^.*CN\s*=\s*/,"")||"—")}</span><br>انقضا: <span dir="ltr">${esc(m.end||"—")}</span>${left!=null?` <span style="color:${left<15?"var(--wn)":"var(--ok)"}">(${left} روز مانده)</span>`:""}<br>${m.self?'<span class="bdg wn">self-signed</span> برنامه‌ها باید «اجازه به گواهی نامعتبر» داشته باشند':(/staging|fake/i.test(m.issuer||"")?'<span class="bdg er">staging</span> گواهی آزمایشی است و برنامه‌ها نمی‌پذیرند':'<span class="bdg ok">معتبر / مورد اعتماد</span>')}`,
    `Domain: <b dir="ltr">${esc(c.domain||"—")}</b><br>Certificate for: <b dir="ltr">${esc(m.cn||"—")}</b><br>Issuer: <span dir="ltr">${esc((m.issuer||"").replace(/^.*CN\s*=\s*/,"")||"—")}</span><br>Expires: <span dir="ltr">${esc(m.end||"—")}</span>${left!=null?` <span style="color:${left<15?"var(--wn)":"var(--ok)"}">(${left} days left)</span>`:""}<br>${m.self?'<span class="bdg wn">self-signed</span> apps must allow an untrusted certificate':(/staging|fake/i.test(m.issuer||"")?'<span class="bdg er">staging</span> a test certificate: apps will not accept it':'<span class="bdg ok">valid / trusted</span>')}`);
  const run=!!j.run; $("tlsGo").disabled=run; $("tlsGo").innerText=run?"⏳ در حال دریافت...":"⚡ دریافت دامنه و گواهی";
  if(j.steps.length){
    const ic={run:"⏳",ok:"✅",err:"❌",warn:"⚠️"}, cl={err:"var(--er)",warn:"var(--wn)"};
    $("tlsLog").innerHTML=j.steps.map(x=>`<div><span>${ic[x.s]||""}</span> <span>${esc(x.m)}</span>${x.d?`<div style="font-size:.78rem;padding-inline-start:1.5rem;color:${cl[x.s]||"var(--mu)"};overflow-wrap:anywhere" dir="ltr">${esc(x.d)}</div>`:""}</div>`).join("")
      +(!run&&j.ok===true?`<div style="color:var(--ok);margin-top:.5rem"><b>${L("✔ دامنه و گواهی آماده شد: ","✔ Domain and certificate are ready: ")}<span dir="ltr">${esc(j.domain)}</span></b></div>`:"")
      +(!run&&j.ok===false?`<div style="color:var(--er);margin-top:.5rem"><b>${L("✖ ناموفق بود؛ چیزی تغییر نکرد.","✖ Failed; nothing was changed.")}</b></div>`:"");
  }
  if(run) setTimeout(()=>{if(!$("secL").classList.contains("hid")) loadTls(false)},2000); else if(tlsS._wasRun){tlsS._wasRun=false; load(1)}
  if(run) tlsS._wasRun=true;
}
async function tlsToggle(){
  const on=$("tlsOn").checked; $("tlsStat").innerHTML="⏳";
  const r=await api("/api/tls/save","POST",{on});
  if(!r.ok){alert(r.msg||"Error"); $("tlsOn").checked=!on}
  loadTls(true); load(1);
}
async function tlsPorts(){
  const r=await api("/api/tls/save","POST",{ports:lst($("tlsP1").value),tports:lst($("tlsP2").value),perip:$("tlsPerIp").value||0});
  if(!r.ok){alert(r.msg||"Error");return}
  alert(L("پورت‌ها ذخیره شد","Ports saved")+(r.dropped&&r.dropped.length?L("\nنادیده گرفته شد (تکراری/رزرو/مشغول): ","\nIgnored (duplicate/reserved/busy): ")+r.dropped.join(", "):""));
  loadTls(true); load(1);
}
async function tlsGo(){
  const own=$("tlsSrc").value==="own", b={mode:own?"own":"free",email:$("tlsMail").value.trim()};
  if(own){b.domain=$("tlsDom").value.trim(); if(!b.domain){alert("دامنه را وارد کن");return}}
  else{b.prov=$("tlsProv").value; b.duckname=$("tlsDuckName").value.trim(); b.duck=$("tlsDuckTok").value.trim(); b.suffix=$("tlsSuf").value.trim()}
  const r=await api("/api/tls/issue","POST",b);
  if(!r.ok){alert(r.msg||"Error");return}
  $("tlsDuckTok").value=""; tlsS._wasRun=true; loadTls(false);
}
async function tlsRenew(){
  if(!confirm("گواهی همین حالا از Let's Encrypt دوباره صادر شود؟ (تمدید خودکار هم هر روز بررسی می‌شود؛ این دکمه برای تمدید فوری است.)")) return;
  const r=await api("/api/tls/renew","POST",{});
  if(!r.ok){alert(r.msg||"Error");return}
  tlsS._wasRun=true; loadTls(false);
}
async function tlsStagingSave(){
  const r=await api("/api/tls/save","POST",{staging:$("tlsStaging").checked}); if(!r.ok) alert(r.msg||"Error"); loadTls(false);
}
async function tlsSelf(){
  if(!confirm("به گواهی self-signed برگردیم؟ دامنه‌ی فعلی پاک می‌شود.")) return;
  const r=await api("/api/tls/self","POST",{}); if(!r.ok) alert(r.msg||"Error"); loadTls(true); load(1);
}
// ---- backup / restore
async function doBackup(){
  const pw=$("bkPass").value; if(pw.length<6){alert("پسفریز حداقل ۶ کاراکتر");return}
  const r=await fetch("/api/backup",{method:"POST",headers:{"Content-Type":"application/json","Authorization":"Bearer "+tok},body:JSON.stringify({pass:pw})});
  if(!r.ok){const j=await r.json().catch(()=>({})); alert(j.msg||"Error"); return}
  const b=await r.blob(), a=document.createElement("a"), cd=r.headers.get("Content-Disposition")||"";
  a.href=URL.createObjectURL(b); a.download=(cd.match(/filename="([^"]+)"/)||[])[1]||"ckvpn.ckbk"; document.body.appendChild(a); a.click(); a.remove();
}
function doRestore(){
  const f=$("bkFile").files[0], pw=$("bkPass").value; if(!f){alert("فایل بکاپ را انتخاب کن");return} if(!pw){alert("پسفریز را وارد کن");return}
  if(!confirm("بازیابی تنظیمات و کاربران فعلی را بازنویسی می‌کند. ادامه؟")) return;
  const rd=new FileReader();
  rd.onload=async()=>{
    const b64=String(rd.result).split(",")[1]||"";
    const r=await api("/api/restore","POST",{data:b64,pass:pw});
    if(r.ok){alert("بازیابی انجام شد ("+r.users+" کاربر). پنل چند ثانیه دیگر ری‌استارت می‌شود؛ دوباره وارد شو.");setTimeout(()=>{lsDel("tok");location.reload()},5000)}else alert(r.msg||"Error");
  };
  rd.readAsDataURL(f);
}
// ---- Telegram
async function loadTg(){
  const d=await api("/api/telegram"); $("tgChat").value=d.chat||""; $("tgHour").value=d.hour??3;
  $("tgSet").innerText=d.set?"(ذخیره شده)":""; $("tgBp").innerText=d.bpass?"(ذخیره شده)":"";
  ["tunnel","quota","expiry","res","daily"].forEach(k=>$("tgA_"+k).checked=!!(d.alerts||{})[k]);
}
function tgBody(){const a={};["tunnel","quota","expiry","res","daily"].forEach(k=>a[k]=$("tgA_"+k).checked);return {token:$("tgToken").value,chat:$("tgChat").value,bpass:$("tgBpass").value,hour:$("tgHour").value,alerts:a}}
async function saveTg(){const r=await api("/api/telegram","POST",tgBody()); if(r.ok){$("tgToken").value="";$("tgBpass").value="";alert("ذخیره شد");loadTg()}else alert(r.msg||"Error")}
async function tgTest(){await saveTg(); const r=await api("/api/telegram/test","POST",{}); alert(r.ok?"پیام ارسال شد":"ارسال نشد: توکن/Chat ID یا دسترسی به تلگرام (مستقیم و از مسیر تانل) را بررسی کن")}
async function tgDetect(){
  await saveTg(); const r=await api("/api/telegram/detect","POST",{});
  if(!r.ok){alert(r.msg||"Error");return}
  if(!(r.chats||[]).length){alert("پیامی پیدا نشد. اول به ربات پیام /start بده و دوباره امتحان کن");return}
  $("tgChat").value=r.chats[r.chats.length-1].id; alert(L("Chat ID پیدا شد: ","Chat ID found: ")+r.chats.map(c=>c.id+" ("+c.name+")").join(", ")+L("\nذخیره را بزن.","\nPress Save."));
}
async function tgBackup(){const r=await api("/api/telegram/backup","POST",{}); alert(r.ok?"بکاپ به تلگرام ارسال شد":("ارسال نشد: "+(r.msg||"")))}
// ---- templates
let tpls=[];
async function loadTpl(){tpls=await api("/api/templates"); $("tplSel").innerHTML='<option value="">— بدون قالب —</option>'+tpls.map(t=>`<option value="${esc(t.name)}">${esc(t.name)}</option>`).join("")}
function applyTpl(){
  const t=tpls.find(x=>x.name===$("tplSel").value); if(!t) return;
  $("nd").value=t.d; $("nq").value=t.q; $("nl").value=t.l; $("nen").value=(t.en==="B"&&tnCfg.conf)?"B":"A"; $("nex").value=(t.tm==="tunnel"&&tnCfg.conf)?"B":"A"; $("ncx").value=t.cx||"both"; fillPorts();
}
async function saveTpl(){
  const name=prompt("نام قالب:"); if(!name) return;
  const r=await api("/api/template/save","POST",{name,d:$("nd").value,q:$("nq").value,l:$("nl").value,en:$("nen").value,tm:$("nex").value==="B"?"tunnel":"direct",cx:$("ncx").value});
  if(r.ok){await loadTpl();$("tplSel").value=name}else alert(r.msg||"Error");
}
async function delTpl(){const n=$("tplSel").value; if(!n||!confirm("قالب «"+n+"» حذف شود؟")) return; await api("/api/template/del","POST",{name:n}); loadTpl()}
// ---- bulk creation
async function doBulk(){
  const b={prefix:$("bu_pf").value.trim(),count:$("bu_n").value,start:$("bu_s").value,d:$("bu_d").value,q:$("bu_q").value,l:$("bu_l").value,en:$("bu_en").value,tm:$("bu_ex").value==="B"?"tunnel":"direct",cx:$("bu_cx").value,pw:$("bu_pw").value};
  if(!b.prefix){alert("پیشوند نام را وارد کن");return}
  if(!confirm(b.count+" اکانت با پیشوند "+b.prefix+" ساخته شود؟")) return;
  $("bkRes").innerHTML="⏳ در حال ساخت...";
  const r=await api("/api/user/bulk","POST",b);
  if(!r.ok){$("bkRes").innerHTML="";alert(r.msg||"Error");return}
  const host=location.hostname, lines=r.created.map(x=>x.u+"\t"+x.pw), txt="user\tpassword\n"+lines.join("\n");
  $("bkRes").innerHTML=`<div style="color:var(--ok);margin-bottom:.4rem">${L(`✅ ${r.created.length} اکانت ساخته شد`,`✅ ${r.created.length} accounts created`)}${r.errors.length?` · <span style="color:var(--er)">${r.errors.length} ${L("خطا","errors")}</span>`:""}</div>
    <textarea id="bkOut" rows="6" dir="ltr" readonly>${esc(txt)}</textarea>
    <div style="display:flex;gap:.4rem;flex-wrap:wrap"><button class="btn btn-s" onclick="bulkCopy()">📋 کپی</button><button class="btn btn-s btn-o" onclick="bulkDl()">⬇️ دانلود CSV</button></div>
    ${r.errors.length?`<div style="font-size:.78rem;color:var(--er);margin-top:.4rem">${r.errors.map(e=>esc(e.u+": "+e.msg)).join("<br>")}</div>`:""}`;
  window._bulk=r.created; load(1);
}
function copyText(t){
  const ok=()=>alert("Copied!");
  const fb=()=>{try{const a=document.createElement("textarea"); a.value=t; a.style.cssText="position:fixed;opacity:0"; document.body.appendChild(a); a.focus(); a.select(); a.setSelectionRange(0,t.length); const r=document.execCommand("copy"); a.remove(); if(r){ok();return}}catch(e){} prompt("Copy:",t)};
  if(window.isSecureContext&&navigator.clipboard&&navigator.clipboard.writeText) navigator.clipboard.writeText(t).then(ok,fb); else fb();
}
function bulkCopy(){copyText($("bkOut").value)}
function bulkDl(){
  const rows=["user,password,host"].concat((window._bulk||[]).map(x=>x.u+","+x.pw+","+location.hostname));
  const a=document.createElement("a"); a.href=URL.createObjectURL(new Blob([rows.join("\n")],{type:"text/csv"})); a.download="ckvpn-accounts.csv"; document.body.appendChild(a); a.click(); a.remove();
}
// ---- subscription link + QR
let subUrl="", subSsh=[], subSshB=[], subTls="";
async function subU(u){
  const x=ul.find(i=>i.u===u); if(!x||!x.st){alert("لینک هنوز ساخته نشده؛ چند ثانیه بعد دوباره امتحان کن");return}
  subUrl=location.origin+"/s/"+x.st; subSsh=[]; subSshB=[]; subTls=""; $("subTlsBtn").classList.add("hid"); $("subTit").innerText=u; $("subLink").value=subUrl; $("subQr").innerHTML="⏳";
  try{const L2=await api("/api/sublinks?u="+encodeURIComponent(u)); subSsh=L2.ssh||[]; subSshB=L2.sshb||[]; subTls=L2.tlsinfo||""; $("subTlsBtn").classList.toggle("hid",!subTls); $("subLink").value=subUrl+"\n"+(subSsh[0]||"")}catch(e){}
  $("subBox").classList.remove("hid");
  try{const r=await fetch("/api/qr?u="+encodeURIComponent(u),{headers:{"Authorization":"Bearer "+tok}}); const t=await r.text(); $("subQr").innerHTML=t.indexOf("<svg")>=0?t:"<div style='color:#555;font-size:.8rem'>QR در دسترس نیست</div>"}catch(e){$("subQr").innerHTML=""}
  const sv=$("subQr").querySelector("svg"); if(sv){sv.setAttribute("width","100%");sv.removeAttribute("height")}
}
// ---- statistics
function fmtB(n){n=+n||0; const u=["B","KB","MB","GB","TB"]; let i=0; while(n>=1024&&i<4){n/=1024;i++} return (i?n.toFixed(i>2?2:1):n.toFixed(0))+" "+u[i]}
function cvs(id,h){const c=$(id), dpr=window.devicePixelRatio||1, w=c.clientWidth||300; c.width=w*dpr; c.height=h*dpr; c.style.height=h+"px"; const x=c.getContext("2d"); x.scale(dpr,dpr); x.direction="ltr"; x.textAlign="left"; return [x,w,h]}
function hours(x,w,h,cut,col){x.fillStyle=col; x.font="10px sans-serif"; for(let i=0;i<=4;i++){x.textAlign=i===0?"left":(i===4?"right":"center"); x.fillText(new Date((cut+i*21600)*1000).getHours()+":00",25+i*(w-30)/4,h-2)} x.textAlign="left"}
const NMC=["--pr","--wn","#a78bfa"];
async function captureUdp(){
  const B=$("capBtn"), lbl=B.innerText; B.disabled=true; B.innerText="… "+L("در حال ثبت (۸ ثانیه)","recording (8 s)"); $("capSum").innerText=""; $("capTbl").innerHTML="";
  let d; try{d=await api("/api/netmon/capture","POST",{secs:8})}catch(e){B.disabled=false;B.innerText=lbl;return}
  B.disabled=false; B.innerText=lbl;
  if(!d.ok){$("capSum").innerText=d.msg||"Error";return}
  const dn=d.dns||{out:0,in:0};
  $("capSum").innerHTML=`<div>${esc(L("DNS","DNS"))}: ${dn.out} ${esc(L("رفت","out"))} / ${dn.in} ${esc(L("برگشت","back"))}${dn.out&&!dn.in?` <span style="color:var(--wn)">⚠ ${esc(L("DNS جواب نمی‌گیرد","DNS gets no answer"))}</span>`:""}</div>`
   +(d.flows?`<div>${d.flows} ${esc(L("مقصد UDP","UDP destinations"))} · ${d.out} ${esc(L("بسته رفت","packets out"))} / ${d.in} ${esc(L("برگشت","back"))} · <span style="color:var(--${d.silent?"wn":"ok"})">${d.silent} ${esc(L("مقصد بدون هیچ جواب","destinations with no answer"))}</span></div>`:`<div style="color:var(--wn)">${esc(L("در این ۸ ثانیه هیچ بسته‌ی UDP (غیر از DNS) از سرور رد نشد: بازی UDP نمی‌فرستد یا پینگ را با ICMP می‌سنجد.","No UDP packet (apart from DNS) crossed the server in these 8 seconds: the game sends no UDP, or measures ping with ICMP."))}</div>`);
  $("capTbl").innerHTML=d.flows?`<tr><th>${L("مقصد","Destination")}</th><th>${L("پورت","Port")}</th><th>${L("رفت","Out")}</th><th>${L("برگشت","Back")}</th><th>${L("وضعیت","State")}</th></tr>`+d.rows.map(r=>`<tr><td dir="ltr">${esc(r.dst)}</td><td>${r.port}</td><td>${r.out}</td><td>${r.in}</td><td style="color:var(--${r.in?"ok":"wn"})">${esc(r.in?L("جواب می‌دهد","answers"):L("بدون جواب","no answer"))}</td></tr>`).join(""):"";
}
async function loadUdp(){
  let d; try{d=await api("/api/netmon/udp")}catch(e){return}
  if(!d.ok){$("udpSum").innerText=L("جدول اتصال‌های کرنل (conntrack) روی این سرور فعال نیست؛ از «ثبت ترافیک UDP» پایین استفاده کن.","The kernel connection table (conntrack) is not active on this server; use \"record UDP traffic\" below instead.");$("udpTbl").innerHTML="";return}
  $("udpSum").innerHTML=d.n?`${d.n} ${esc(L("جریان UDP","UDP flows"))} · <span style="color:${d.unreplied?"var(--wn)":"var(--ok)"}">${d.unreplied} ${esc(L("بدون جواب","without a reply"))}</span>`:esc(L("جریان UDP فعالی نیست.","No active UDP flows."));
  $("udpTbl").innerHTML=d.n?`<tr><th>${L("مقصد","Destination")}</th><th>${L("پورت","Port")}</th><th>${L("وضعیت","State")}</th><th>${L("ثانیه تا انقضا","TTL s")}</th></tr>`+d.rows.map(r=>`<tr><td dir="ltr">${esc(r.dst)}</td><td>${r.port}</td><td style="color:var(--${r.replied?"ok":"wn"})">${esc(r.replied?L("جواب می‌دهد","answers"):L("بدون جواب","no reply"))}</td><td>${r.ttl}</td></tr>`).join(""):"";
}
async function saveNet(){
  const r=await api("/api/netmon/save","POST",{on:$("nmOn").checked,targets:$("nmTg").value});
  if(!r.ok) alert(r.msg||"Error"); loadNet(true)
}
async function loadNet(keepForm){
  let d,s; try{d=await api("/api/netmon"); s=await api("/api/netmon/sessions")}catch(e){return}
  if(!keepForm||!$("nmTg").value){$("nmOn").checked=!!d.on; if(document.activeElement!==$("nmTg")) $("nmTg").value=(d.targets||[]).join(", ")}
  const st=stLast||{}, B=(ok,n)=>`<span class="bdg ${ok?"ok":"er"}">${n}</span>`;
  $("nmSvc").innerHTML=B(st.ssh,"OpenSSH")+" "+B(st.db,"Dropbear")+" "+(st.dbg===null||st.dbg===undefined?"":B(st.dbg,"Game Dropbear")+" ")+B(st.bv,"UDPGW")+` <span class="bdg ok">${esc(L("آنلاین","online"))}: ${st.on_tot||0}</span>`;
  const css=getComputedStyle(document.documentElement), C=n=>n[0]==="-"?(css.getPropertyValue(n).trim()||"#888"):n, now=Date.now()/1000, span=43200, cut=now-span;
  const tg=d.targets||[], sum=[];
  let [x,w,h]=cvs("cNm",120), [x2,w2,h2]=cvs("cNmL",70);
  const all=tg.flatMap(t=>(d.series[t]||[]).filter(r=>r[1]>=0).map(r=>r[1])), mx=Math.max(20,...all), X=(r,W)=>(r[0]-cut)/span*(W-30)+25;
  [[x,w,h],[x2,w2,h2]].forEach(([c,W,H])=>{c.fillStyle=C("--mu"); c.font="10px sans-serif"; c.textAlign="left"; c.fillText("-12h",25,H-3); c.textAlign="center"; c.fillText("-6h",25+(W-30)/2,H-3); c.textAlign="right"; c.fillText("now",W-5,H-3); c.textAlign="left"});
  x.fillText(mx.toFixed(0)+" ms",0,10); x2.fillText("100%",0,10);
  tg.forEach((t,i)=>{
    const pts=(d.series[t]||[]).filter(r=>r[0]>=cut), col=C(NMC[i%3]);
    x.strokeStyle=col; x.lineWidth=1.5; x.beginPath(); let go=false;
    pts.forEach(r=>{if(r[1]<0){go=false;return} const px=X(r,w), py=h-16-(r[1]/mx)*(h-30); if(!go){x.moveTo(px,py);go=true}else x.lineTo(px,py)}); x.stroke();
    x2.strokeStyle=col; x2.lineWidth=1.5; x2.beginPath(); pts.forEach((r,k)=>{const px=X(r,w2), py=h2-16-(Math.min(100,r[3])/100)*(h2-26); k?x2.lineTo(px,py):x2.moveTo(px,py)}); x2.stroke();
    const ok=pts.filter(r=>r[1]>=0), av=a=>a.length?a.reduce((p,q)=>p+q,0)/a.length:0, l=pts[pts.length-1];
    sum.push(`<div><span style="color:${col}">●</span> <b dir="ltr">${esc(t)}</b> — ${l?(l[1]<0?L("بدون پاسخ","no reply"):`RTT ${l[1]} ms · ${L("جیتر","jitter")} ${l[2]} ms · ${L("لاس","loss")} ${l[3]}%`):L("هنوز داده‌ای نیست","no data yet")}`+(ok.length?` <span style="color:var(--mu)">(${L("میانگین ۱۲ ساعت","12 h mean")}: RTT ${av(ok.map(r=>r[1])).toFixed(1)} ms · ${L("جیتر","jitter")} ${av(ok.map(r=>r[2])).toFixed(1)} ms · ${L("لاس","loss")} ${av(pts.map(r=>r[3])).toFixed(1)}%)</span>`:"")+`</div>`);
  });
  $("nmSum").innerHTML=d.on?sum.join(""):`<span style="color:var(--wn)">${L("پایش خاموش است؛ برای ثبت داده فعالش کن.","Monitoring is off; switch it on to record data.")}</span>`;
  $("nmSessSum").innerText=s.n?`${s.n} ${L("نشست","sessions")} · ${L("میانه RTT","median RTT")} ${s.median} ms · ${s.with_retrans} ${L("نشست با بازارسال","with retransmits")}`:L("نشست متصلی نیست.","No connected sessions.");
  $("nmSess").innerHTML=s.n?`<tr><th>${L("کاربر","User")}</th><th>IP</th><th>${L("پورت","Port")}</th><th>RTT (ms)</th><th>${L("نوسان","var")}</th><th>${L("بازارسال","retrans")}</th></tr>`+s.rows.map(r=>`<tr><td>${esc(r.user||"—")}</td><td dir="ltr">${esc(r.peer)}</td><td>${r.port}</td><td>${r.rtt}</td><td>${r.var}</td><td>${r.retrans}</td></tr>`).join(""):"";
}
async function loadHist(){
  let d; try{d=await api("/api/history")}catch(e){return}
  const S=d.s||[], now=Date.now()/1000, cut=now-86400, pts=S.filter(r=>r[0]>=cut);
  const css=getComputedStyle(document.documentElement), C=n=>css.getPropertyValue(n).trim()||"#888";
  // tunnel
  let [x,w,h]=cvs("cTun",130); const T=r=>(r[0]-cut)/86400*(w-30)+25;
  x.fillStyle=C("--mu"); x.font="10px sans-serif"; x.fillText("ms",0,10);
  const tun=pts.filter(r=>r[1]>=0), ups=tun.filter(r=>r[1]===1).length, mx=Math.max(20,...tun.map(r=>r[2]||0));
  tun.forEach(r=>{if(r[1]===0){x.fillStyle="rgba(239,68,68,.35)"; x.fillRect(T(r)-1,0,Math.max(2,(w-30)/1440),h-14)}});
  x.strokeStyle=C("--pr"); x.lineWidth=1.5; x.beginPath(); let st=false;
  tun.forEach(r=>{if(r[1]===1){const X=T(r),Y=h-16-(r[2]/mx)*(h-30); if(!st){x.moveTo(X,Y);st=true}else x.lineTo(X,Y)}else st=false}); x.stroke();
  hours(x,w,h,cut,C("--mu")); x.fillStyle=C("--mu"); x.fillText(mx.toFixed(0),0,22);
  $("hTunSum").innerText=tun.length?`دسترس‌پذیری ۲۴ ساعت: ${(100*ups/tun.length).toFixed(1)}٪ · میانگین تأخیر: ${(tun.filter(r=>r[1]===1).reduce((a,r)=>a+r[2],0)/Math.max(1,ups)).toFixed(0)} ms · ${tun.length-ups} نمونه قطع`:"تانلی تنظیم نشده یا هنوز نمونه‌ای ثبت نشده (هر دقیقه ثبت می‌شود).";
  // load
  [x,w,h]=cvs("cLoad",110); const L=(i,col)=>{x.strokeStyle=col; x.lineWidth=1.5; x.beginPath(); pts.forEach((r,k)=>{const X=(r[0]-cut)/86400*(w-30)+25, Y=h-16-(Math.min(100,r[i])/100)*(h-30); k?x.lineTo(X,Y):x.moveTo(X,Y)}); x.stroke()};
  x.fillStyle=C("--mu"); x.font="10px sans-serif"; x.fillText("100%",0,12); x.fillText("0",8,h-14); L(3,C("--pr")); L(4,C("--wn"));
  hours(x,w,h,cut,C("--mu"));
  // daily traffic
  const days=Object.keys(d.d||{}).sort(), tot=days.map(k=>Object.values(d.d[k]).reduce((a,b)=>a+b,0));
  [x,w,h]=cvs("cDay",150); const m2=Math.max(1,...tot), bw=(w-10)/Math.max(1,days.length);
  x.font="10px sans-serif"; days.forEach((k,i)=>{const bh=(tot[i]/m2)*(h-34); x.fillStyle=C("--pr"); x.fillRect(5+i*bw+3,h-18-bh,bw-6,bh); x.fillStyle=C("--mu"); x.fillText(k.slice(5),5+i*bw+2,h-4); if(tot[i]>0){x.fillStyle=C("--tx"); x.fillText(fmtB(tot[i]),5+i*bw+2,h-22-bh)}});
  if(!days.length){x.fillStyle=C("--mu"); x.fillText("هنوز داده‌ای ثبت نشده",10,20)}
  // top users (7 days)
  const agg={}; days.slice(-7).forEach(k=>Object.entries(d.d[k]).forEach(([u,b])=>agg[u]=(agg[u]||0)+b));
  const top=Object.entries(agg).sort((a,b)=>b[1]-a[1]).slice(0,10), mt=top.length?top[0][1]:1;
  $("hTop").innerHTML=top.length?`<table><tbody>${top.map(([u,b])=>`<tr><td><b>${esc(u)}</b></td><td style="width:55%"><div style="height:8px;border-radius:99px;background:#080c17"><div style="height:100%;width:${Math.max(2,100*b/mt)}%;border-radius:99px;background:var(--pr)"></div></div></td><td dir="ltr">${fmtB(b)}</td></tr>`).join("")}</tbody></table>`:"داده‌ای ثبت نشده";
}
async function tunTest(){const r=await api("/api/tunnel/test","POST",{}); alert(r.ok?("تانل سالم است. IP خروجی: "+r.ip):(r.msg||"Error")); loadTun()}
async function tunRestart(){const r=await api("/api/tunnel/restart","POST",{}); alert(r.ok?"ری‌استارت شد؛ چند ثانیه بعد وضعیت را ببین":(r.msg||"Error")); loadTun()}
async function tunExitUpdate(){
  if(!confirm(L("اسکریپت و قاعده‌های سرور مقصد با نسخه‌ی فعلی پنل دوباره نوشته شود؟ تانل حذف نمی‌شود و ممکن است چند ثانیه اتصال‌های ورودی از سرور ۲ قطع شود.","Rewrite the exit server's script and rules with this panel version? The tunnel is not removed; entries via server 2 may drop for a few seconds."))) return;
  const r=await api("/api/tunnel/exit-update","POST",{});
  alert(r.ok?L("سرور مقصد به‌روزرسانی شد.","Exit server updated.")+((r.skipped||[]).length?"\n"+L("پورت‌های ردشده (روی سرور مقصد مشغول): ","Skipped ports (busy on the exit server): ")+r.skipped.join(", "):""):(r.msg||"Error"));
  loadTun();
}
async function tunRemove(){
  if(!confirm("تانل حذف شود؟ اکانت‌های تانل به «مستقیم» تبدیل می‌شوند."))return;
  const r=await api("/api/tunnel/remove","POST",{});
  alert(r.ok?("تانل حذف شد. اکانت‌های تبدیل‌شده به مستقیم: "+(r.converted||0)):(r.msg||"Error")); load(1); loadTun();
}
if(LANG==="en") setLang("en",true); else{document.documentElement.lang="fa";document.documentElement.dir="rtl";document.querySelectorAll(".langBtn").forEach(b=>b.textContent="EN")}
if(tok){$("lBox").classList.add("hid");load(1);loadTpl().catch(()=>{})}
const LIVE_MS=5000;                                    // every tab that shows live numbers (users, Snell, AmneziaWG, Reality) redraws every 5 s
setInterval(()=>{if(tok&&$("lBox").classList.contains("hid"))load(0)},LIVE_MS);
// ---- one CK Client link for the chosen accounts
async function loadCk(){
  const [rl,sn,bl,aw,wg,hy,cp]=await Promise.all([api("/api/reality"),api("/api/snell"),api("/api/bundles"),api("/api/awg"),api("/api/wgu"),api("/api/hy2"),api("/api/ckports")]);
  { const keep=new Set([...document.querySelectorAll("#ckPorts input:checked")].map(i=>i.value)), ps=(cp&&cp.ports)||[];
    $("ckPortsBox").classList.toggle("hid",!ps.length);
    $("ckPorts").innerHTML=ps.map(x=>`<label style="display:flex;gap:.3rem;align-items:center;margin:0;color:var(--tx)"><input type="checkbox" style="width:auto;margin:0" value="${x.p}"${keep.has(String(x.p))?" checked":""}><bdi dir="ltr">${x.p}</bdi> <span style="color:var(--mu);font-size:.72rem">${esc(x.k)}</span></label>`).join("") }
  const sel=new Set([...document.querySelectorAll("#ckPick input:checked")].map(i=>i.dataset.k));
  const COLS=[["ssh","SSH"],["rl","Reality"],["snell","Snell"],["hy2","Hysteria 2"],["awg","AmneziaWG"],["wgu","WireGuard"]];
  const has={ssh:new Set((ul||[]).map(x=>x.u)),rl:new Set(((rl&&rl.peers)||[]).map(x=>x.u)),snell:new Set(((sn&&sn.accts)||[]).map(x=>x.u)),hy2:new Set(((hy&&hy.peers)||[]).map(x=>x.u)),awg:new Set(((aw&&aw.peers)||[]).map(x=>x.u)),wgu:new Set(((wg&&wg.peers)||[]).map(x=>x.u))};
  const names=[...new Set(COLS.flatMap(([t])=>[...has[t]]))].sort((a,b)=>a.localeCompare(b));
  const ckTable=()=>!names.length?`<div style="color:var(--mu)">${esc(L("هنوز اکانتی نیست.","No accounts yet."))}</div>`:
    `<div style="overflow-x:auto"><table style="width:100%;border-collapse:collapse;font-size:.8rem"><tr><th style="text-align:start;vertical-align:bottom">${esc(L("کاربر","User"))}</th>`
    +COLS.map(([t,n])=>`<th style="padding:.3rem .2rem;vertical-align:bottom;white-space:nowrap">${esc(n)}<div><button type="button" class="btn btn-s btn-o" style="padding:.05rem .4rem;font-size:.68rem;margin:0 .1rem" onclick="ckCol('${t}',true)">${esc(L("همه","All"))}</button><button type="button" class="btn btn-s btn-o" style="padding:.05rem .4rem;font-size:.68rem;margin:0 .1rem" onclick="ckCol('${t}',false)">${esc(L("هیچ","None"))}</button></div></th>`).join("")+"</tr>"
    +names.map(u=>`<tr style="border-top:1px solid var(--bd)"><td style="padding:.35rem .2rem;white-space:nowrap"><b>${esc(u)}</b> <button type="button" class="btn btn-s btn-o" style="padding:.05rem .4rem;font-size:.68rem" data-u="${esc(u)}" onclick="ckRow(this.dataset.u,true)">${esc(L("همه","All"))}</button><button type="button" class="btn btn-s btn-o" style="padding:.05rem .4rem;font-size:.68rem;margin-inline-start:.15rem" data-u="${esc(u)}" onclick="ckRow(this.dataset.u,false)">${esc(L("هیچ","None"))}</button></td>`
      +COLS.map(([t])=>{const k=t+"|"+u; return `<td style="text-align:center">${has[t].has(u)?`<input type="checkbox" style="width:auto;margin:0" data-t="${t}" data-u="${esc(u)}" data-k="${esc(k)}" ${sel.has(k)?"checked":""}>`:`<span style="color:var(--mu)">—</span>`}</td>`}).join("")+"</tr>").join("")+"</table></div>";
  $("ckPick").innerHTML=ckTable();
  $("ckList").innerHTML=((bl&&bl.list)||[]).length?`<table style="width:100%;font-size:.76rem;border-collapse:collapse">`+bl.list.map(b=>`<tr style="border-top:1px solid var(--bd)"><td><b>${esc(b.name)}</b> · ${b.n}</td><td style="white-space:nowrap"><button class="btn btn-s" data-t="${esc(b.tok)}" onclick="ckShow(this.dataset.t)">${esc(L("لینک","Link"))}</button> <button class="btn btn-s btn-e" data-t="${esc(b.tok)}" onclick="ckDel(this.dataset.t)">${esc(L("حذف","Del"))}</button></td></tr>`).join("")+"</table>":`<div style="color:var(--mu)">${esc(L("هنوز لینکی نساخته‌ای.","No links yet."))}</div>`;
}
function ckCol(t,on){document.querySelectorAll("#ckPick input[data-t=\""+t+"\"]").forEach(i=>i.checked=on)}
function ckRow(u,on){document.querySelectorAll("#ckPick input").forEach(i=>{if(i.dataset.u===u)i.checked=on})}
function ckAll(on){document.querySelectorAll("#ckPick input").forEach(i=>i.checked=on)}
function ckShow(tok){ckShowAll([["",tok]])}
async function ckMake(){
  const pt=[...document.querySelectorAll("#ckPorts input:checked")].map(i=>+i.value);
  const all=[...document.querySelectorAll("#ckPick input:checked")].map(i=>({t:i.dataset.t,u:i.dataset.u,...(i.dataset.t==="ssh"&&pt.length?{ports:pt}:{})}));
  const main=all.filter(i=>i.t!=="awg"&&i.t!=="wgu"), awg=all.filter(i=>i.t==="awg"||i.t==="wgu"); if(!all.length){alert(L("حداقل یک اکانت را تیک بزن.","Tick at least one account."));return}
  const out=[], bad=[];
  if(main.length){const r=await api("/api/bundle","POST",{name:$("ckName").value,items:main}); if(r.ok) out.push([L("همهٔ اکانت‌ها","All accounts")+" ("+main.length+")",r.tok]); else bad.push(r.msg||"Error")}
  for(const a of awg){const r=await api("/api/bundle","POST",{name:(a.t==="wgu"?"WG-":"AWG-")+a.u,items:[a]}); if(r.ok) out.push([(a.t==="wgu"?"WireGuard · ":"AmneziaWG · ")+a.u,r.tok]); else bad.push(a.u+": "+(r.msg||"Error"))}
  await loadCk(); ckShowAll(out); if(bad.length) alert(bad.join("\n"))
}
function ckShowAll(rows){
  $("ckLinkBox").style.display="block"; $("ckCopied").innerText="";
  $("ckOut").innerHTML=rows.map(([n,t])=>`<div style="margin:.3rem 0"><div style="font-size:.76rem;color:var(--mu)">${esc(n)}</div><div style="display:flex;gap:.4rem"><input readonly value="${esc(location.origin+"/s/"+t)}" style="flex:1;direction:ltr;text-align:left;font-size:.72rem" onclick="this.select()"><button class="btn btn-s" onclick="ckCopyIn(this)">📋</button></div></div>`).join("")
}
function ckCopyIn(b){const i=b.previousElementSibling; i.select(); let ok=false; try{ok=document.execCommand("copy")}catch(x){} $("ckCopied").innerText=ok?L("لینک کپی شد.","Link copied."):L("Ctrl+C بزن.","Press Ctrl+C.")}
async function ckDel(tok){ if(!confirm(L("این لینک حذف شود؟ CK Client هایی که آن را وارد کرده‌اند دیگر به‌روز نمی‌شوند.","Delete this link? Clients that already imported it keep their profiles."))) return; await api("/api/bundle/del","POST",{tok}); $("ckLinkBox").style.display="none"; loadCk() }
// ---- Telegram MTProto (Telemt)
let mtPoll=null;
async function loadMtp(live){
  const d=await api("/api/mtp"); if(!d||d.err) return; const j=d.job||{};
  const st=[(d.installed?"✅ ":"▫️ ")+L("نصب: ","Installed: ")+(d.installed?"telemt":L("نشده","no")),(d.up?"✅ ":"▫️ ")+L("سرویس: ","Service: ")+(d.up?L("روشن (TCP ","running (TCP ")+d.port+")":L("خاموش","off"))];
  if(d.on&&d.domain) st.push(L("دامنهٔ پوششی: ","Cover domain: ")+d.domain);
  if(d.on&&d.fw==="ufw") st.push(L("ufw: پورت TCP باز شد. فایروال هاست را هم باید خودت باز کنی.","ufw: the TCP port was opened. Open it in your provider's firewall too."));
  $("mtStatus").innerHTML=st.map(x=>`<div>${esc(x)}</div>`).join("");
  $("mtJob").innerHTML=(j.steps||[]).map(x=>`<div>${x.ok?"✅":"❌"} ${esc(x.t)}${x.ok?"":"<br><span style='color:var(--wn)'>"+esc(x.x||"")+"</span>"}</div>`).join("");
  $("mtInst").disabled=!!j.run; $("mtInst").innerText=j.run?L("در حال نصب…","Installing…"):(d.installed?L("نصب دوباره (آخرین نسخه)","Reinstall (latest)"):L("نصب Telemt","Install Telemt"));
  $("mtTog").innerText=d.on?L("خاموش کردن","Turn off"):L("فعال‌سازی خودکار","Enable (automatic)");
  if(!live){ if(document.activeElement!==$("mtPort")) $("mtPort").value=d.on?d.port:""; if(document.activeElement!==$("mtDom")) $("mtDom").value=d.on?d.domain:"" }
  window._mtUsers=d.users||[];
  $("mtUsers").innerHTML=(d.users||[]).length?`<table style="width:100%;font-size:.76rem;border-collapse:collapse"><tr style="color:var(--mu)"><td>${esc(L("نام","Name"))}</td><td>${esc(L("مصرف","Used"))}</td><td>${esc(L("انقضا","Expiry"))}</td><td>IP</td><td></td></tr>`
    +d.users.map(a=>`<tr style="border-top:1px solid var(--bd)"><td><b>${esc(a.u)}</b>${a.over?" ⛔":""}</td><td>${esc(a.ugb)} / ${a.q>0?esc(a.q+" GB"):"∞"}</td><td>${esc(a.exp)}${a.exp!=="Never"?" ("+a.dl+esc(L(" روز"," d"))+")":""}</td><td>${a.ips.length}/${a.lim>0?a.lim:"∞"}${a.ips.length?"<br><span style='color:var(--mu);font-size:.7rem'>"+a.ips.map(esc).join(", ")+"</span>":""}</td><td style="white-space:nowrap">${acts("mtp",a.u)}</td></tr>`).join("")+"</table>"
    :`<div style="color:var(--mu);font-size:.78rem">${esc(L("هنوز اکانتی نیست. از تب کاربران، نوع «MTProto تلگرام» را انتخاب و بساز.","No accounts yet. Create one from the Users tab with the type “Telegram MTProto”."))}</div>`;
  if(j.run&&!mtPoll) mtPoll=setInterval(loadMtp,3000);
  if(!j.run&&mtPoll){clearInterval(mtPoll); mtPoll=null}
}
async function mtpInstall(){
  if(!confirm(L("آخرین نسخهٔ Telemt از GitHub رسمی پروژه دانلود می‌شود (پروژه چک‌سام منتشر نمی‌کند، پس راستی‌آزمایی نمی‌شود). سرویس‌های دیگر دست نمی‌خورند. ادامه؟","The latest Telemt is downloaded from the project's official GitHub (the project publishes no checksum, so it is not verified). Other services are not touched. Continue?"))) return;
  await api("/api/mtp/install","POST",{}); loadMtp()
}
async function mtpToggle(){
  const d=await api("/api/mtp");
  const r=await api("/api/mtp","POST",{on:!d.on,port:$("mtPort").value,domain:$("mtDom").value}); if(!r.ok) alert(r.msg||"Error"); loadMtp()
}
function mtpEdit(u){
  const a=(window._mtUsers||[]).find(x=>x.u===u); if(!a) return;
  $("mtEu").value=u; $("mtETit").innerText=L("ویرایش اکانت MTProto: ","Edit MTProto account: ")+u; $("mtEq").value=a.q; $("mtEl").value=a.lim; $("mtEd").value=""; $("mtEnever").checked=false; $("mtErst").checked=false; $("mtEsec").checked=false;
  $("mtEexp").innerText=L("انقضای فعلی: ","Current expiry: ")+a.exp+(a.exp!=="Never"?" ("+a.dl+L(" روز مانده"," days left")+")":""); $("mtEdit").classList.remove("hid")
}
async function mtpSave(){
  const r=await api("/api/mtp/user","POST",{edit:1,u:$("mtEu").value,q:$("mtEq").value,l:$("mtEl").value,d:$("mtEd").value||"0",rst:$("mtErst").checked,never:$("mtEnever").checked,newsecret:$("mtEsec").checked});
  if(!r.ok){alert(r.msg||"Error");return} $("mtEdit").classList.add("hid"); loadMtp()
}
async function mtpDel(u){ if(!confirm(L("حذف اکانت MTProto ","Delete MTProto account ")+u+"؟")) return; await api("/api/mtp/user/del","POST",{u}); loadMtp() }
// the Snell / AmneziaWG / Reality tabs refresh themselves while they are open (tables and status only: the form fields are left alone)
setInterval(()=>{if(tok&&$("lBox").classList.contains("hid")&&!document.hidden){ if(!$("secN").classList.contains("hid")) loadSnell(true); else if(!$("secW").classList.contains("hid")) loadAwg(true); else if(!$("secR").classList.contains("hid")) loadRl(true); else if(!$("secM").classList.contains("hid")) loadMtp(true) }},LIVE_MS);
setInterval(()=>{if(tok&&$("lBox").classList.contains("hid")&&!$("secT").classList.contains("hid"))loadTun()},2000);
setInterval(()=>{if(tok&&$("lBox").classList.contains("hid")&&!$("secH").classList.contains("hid"))loadHist()},60000);
setInterval(()=>{if(tok&&$("lBox").classList.contains("hid")&&!$("secH").classList.contains("hid"))loadUdp()},3000);
</script>
</body>
</html>
HTMLEOF
sed -i "s/__VERSION__/$VERSION/g" /opt/sshplus-panel/index.html

# firewall: only if ufw is active
FWP="$(sshd -T 2>/dev/null | awk '/^port /{print $2}') 2053 $(python3 -c 'import json;d=json.load(open("/etc/SSHPlus/ports.json"));print(" ".join(map(str,d["db"]+d.get("tdb",[])+d.get("gdb",[]))))') $(python3 -c 'import json;d=json.load(open("/etc/SSHPlus/tls.json"));print(" ".join(map(str,d.get("ports",[])+d.get("tports",[]))) if d.get("on") else "")' 2>/dev/null)"
if ufw status 2>/dev/null | grep -q '^Status: active'; then
  for p in $FWP; do ufw allow "${p}/tcp" >/dev/null 2>&1; done
fi
if command -v firewall-cmd >/dev/null 2>&1 && systemctl is-active --quiet firewalld 2>/dev/null; then
  for p in $FWP; do firewall-cmd --permanent --add-port="${p}/tcp" >/dev/null 2>&1; done
  firewall-cmd --reload >/dev/null 2>&1
fi

systemctl reset-failed sshplus-panel sshplus-dropbear sshplus-dropbear-t sshplus-tunnel-net sshplus-tunnel badvpn badvpn-t 2>/dev/null || true
systemctl enable sshplus-panel sshplus-dropbear sshplus-dropbear-t sshplus-tunnel-net badvpn badvpn-t >/dev/null 2>&1
systemctl restart sshplus-tunnel-net
systemctl restart sshplus-dropbear sshplus-dropbear-t badvpn badvpn-t sshplus-panel
# game instance (own Dropbear + port for "game" accounts): runs while ports.json has a "gdb" port
if python3 -c 'import json,sys;sys.exit(0 if json.load(open("/etc/SSHPlus/ports.json")).get("gdb") else 1)' 2>/dev/null; then
  systemctl enable sshplus-dropbear-g >/dev/null 2>&1; systemctl restart sshplus-dropbear-g
fi
# Snell (opt-in from the panel) stays on after an update
if python3 -c 'import json,sys;sys.exit(0 if json.load(open("/etc/SSHPlus/snell.json")).get("on") else 1)' 2>/dev/null; then
  systemctl enable sshplus-snell >/dev/null 2>&1; systemctl restart sshplus-snell
fi
# AmneziaWG (opt-in from the panel) stays on after an update
if python3 -c 'import json,sys;sys.exit(0 if json.load(open("/etc/SSHPlus/awg.json")).get("on") else 1)' 2>/dev/null; then
  systemctl enable sshplus-awg >/dev/null 2>&1; systemctl restart sshplus-awg
fi
# WireGuard (opt-in from the panel) stays on after an update
if python3 -c 'import json,sys;sys.exit(0 if json.load(open("/etc/SSHPlus/wgu.json")).get("on") else 1)' 2>/dev/null; then
  systemctl enable sshplus-wgu >/dev/null 2>&1; systemctl restart sshplus-wgu
fi
# Hysteria 2 (opt-in from the panel) stays on after an update
if python3 -c 'import json,sys;sys.exit(0 if json.load(open("/etc/SSHPlus/hy2.json")).get("on") else 1)' 2>/dev/null; then
  systemctl enable sshplus-hy2 >/dev/null 2>&1; systemctl restart sshplus-hy2
  [ -s /etc/SSHPlus/hy2t.yaml ] && python3 -c 'import json,sys;sys.exit(0 if json.load(open("/etc/SSHPlus/hy2.json")).get("tport") else 1)' 2>/dev/null \
    && { systemctl enable sshplus-hy2t >/dev/null 2>&1; systemctl restart sshplus-hy2t; }          # accounts that leave through server 2
fi
# VLESS Reality (opt-in from the panel) stays on after an update
if python3 -c 'import json,sys;sys.exit(0 if json.load(open("/etc/SSHPlus/reality.json")).get("on") else 1)' 2>/dev/null; then
  systemctl enable sshplus-xray >/dev/null 2>&1; systemctl restart sshplus-xray
fi
# SSH over TLS stays on after an update if it was switched on from the panel
if python3 -c 'import json,sys;sys.exit(0 if json.load(open("/etc/SSHPlus/tls.json")).get("on") else 1)' 2>/dev/null; then
  systemctl enable sshplus-dropbear-s sshplus-dropbear-ts sshplus-stunnel >/dev/null 2>&1
  systemctl restart sshplus-dropbear-s sshplus-dropbear-ts sshplus-stunnel
fi
# a tunnel configured by a previous run keeps working after an update
if [ -f /etc/SSHPlus/tunnel.conf ]; then
  systemctl enable sshplus-tunnel >/dev/null 2>&1
  systemctl restart sshplus-tunnel
fi
sleep 2

IP=$(curl -sfL --max-time 4 https://api.ipify.org || hostname -I | awk '{print $1}')
echo "=========================================="
echo "Panel:     $(systemctl is-active sshplus-panel)"
echo "Dropbear:  $(systemctl is-active sshplus-dropbear)   (tunnel instance: $(systemctl is-active sshplus-dropbear-t), game instance: $(systemctl is-active sshplus-dropbear-g))"
if systemctl is-active --quiet sshplus-stunnel; then echo "SSH-TLS:   active (Panel -> TLS tab)"; else echo "SSH-TLS:   off (Panel -> TLS tab to switch on)"; fi
if [ -f /etc/SSHPlus/tunnel.conf ]; then echo "Tunnel:    $(systemctl is-active sshplus-tunnel)"; else echo "Tunnel:    not set up (Panel -> Tunnel tab, or: sshplus-tunnel-setup EXIT_IP)"; fi
echo "BadVPN:    $(systemctl is-active badvpn)   (tunnel instance: $(systemctl is-active badvpn-t))"
echo "SSH:       $(systemctl is-active ssh)"
echo "BBR:       $(sysctl -n net.ipv4.tcp_congestion_control) / $(sysctl -n net.core.default_qdisc)"
echo "--- listening:"
ss -tlnp | grep -E 'dropbear|badvpn|python3|sshd|stunnel' | awk '{print $4, $6}'
echo "Version:   $VERSION"
echo "Panel URL: https://${IP}:2053  (first login: admin / admin, you must change it)"
echo "=========================================="
}

# ------------------------------------------------------------------------------
mkdir -p /var/log/sshplus
# SSHPLUS_LIB=1 only loads the functions (used for testing)
if [ -z "$SSHPLUS_LIB" ]; then
  step1
  step2
  step3
  step4
fi
