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
BUNDLE_KINDS=("ssh","rl","snell","hy2","awg","wgu")      # awg / wgu: alone = the raw .conf body; mixed with others = an awg:// line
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
  if len(items)>200: return 400,{"ok":0,"msg":"At most 200 accounts per link"}
  with BUNDLE_LOCK:
    b=bundle_load()
    if len(items)==1 and items[0]["t"] in ("awg","wgu"):                  # one stable link per single AmneziaWG / WireGuard account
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
  # plain text CK Client reads: ssh:// and vless:// links and Surge-style Snell lines, one per line (AmneziaWG / WireGuard as awg:// lines; MTProto cannot be part of it)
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
      elif it["t"] in ("awg","wgu"):                                      # awg://BASE64URL(.conf): CK Client makes an AmneziaWG / WireGuard profile of it
        r=(awg_peer_file if it["t"]=="awg" else wgu_peer_file)(it["u"],"conf",host)
        if r:
          cf=r[0] if r[0].lstrip().startswith("#") else "# "+("AWG-" if it["t"]=="awg" else "WG-")+it["u"]+"\n"+r[0]
          out.append("awg://"+base64.urlsafe_b64encode(cf.encode()).decode().rstrip("="))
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
