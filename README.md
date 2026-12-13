# CK.VPN — SSH Plus Panel

One-command installer for an SSH tunnel server on Ubuntu: **OpenSSH + Dropbear + BadVPN UDPGW + BBR**, a **two-server tunnel**, and a web panel (**CK.VPN**) for managing accounts.

**Windows & Android clients:** connect to this panel's servers with the **CK Client** app (SSH + UDPGW, or **Snell**): **[⬇ Windows installer](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client-Setup.exe)** · **[⬇ Android APK](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client.apk)** · [⬇ Old Android / old CPUs](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client-old-android.apk) · [details](https://github.com/Sinakhani70/sshplus-panel/tree/main/ck-client).

**کلاینت ویندوز و اندروید:** برای اتصال به سرورهای همین پنل از برنامه‌ی **CK Client** استفاده کن (SSH + UDPGW یا **Snell**): **[⬇ نصب‌کننده‌ی ویندوز](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client-Setup.exe)** · **[⬇ دانلود APK اندروید](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client.apk)** · [⬇ اندروید قدیمی / CPU قدیمی](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client-old-android.apk) · [توضیحات](https://github.com/Sinakhani70/sshplus-panel/tree/main/ck-client).

**Language: [English](#english) | [فارسی](#فارسی)**

---

<a name="english"></a>

## English

### Features

**Core**
- OpenSSH direct access (ports 22 and 2222 by default; any extra SSH port you configured yourself is never touched).
- Dropbear on up to 6 configurable ports.
- BadVPN UDPGW (default `127.0.0.1:7300`) for UDP traffic such as online games, DNS and calls through the SSH tunnel.
- BBR congestion control, installed automatically and switchable from the panel.

**Web panel (HTTPS, port 2053)**
- Create, edit, delete accounts; traffic quota (GB), expiry date, simultaneous-login limit.
- Account **templates** and **bulk creation** (1–200 accounts, random or shared passwords, CSV export).
- Per-account **subscription page + QR code**.
- **English / Persian interface**: the language button (top right, also on the login screen) switches the whole panel and its direction; the choice is remembered. The subscription page has the same switch (`?lang=en`).
- Live online users, CPU / RAM / network, **statistics tab** (tunnel health, load, daily traffic, top users).
- Change SSH, Dropbear and BadVPN ports, turn BBR on/off, one-click copy of connection info.

**SSH over TLS (new in 1.7)**
- **TLS & Domain tab**: one switch turns on SSH inside TLS (stunnel in front of two local Dropbear instances). Ports: normal accounts (default 443) and tunnel accounts (default 8843).
- **Per account connection type** (create, edit, bulk, templates): *Normal + TLS*, *Normal only*, *TLS only*. A TLS-only account is refused on the plain Dropbear ports and on OpenSSH (port 22 ...); a normal-only account is refused on the TLS ports. Entry via the second server works with TLS as well (the TLS ports are forwarded).
- **Game accounts** (connection type *Game*): a separate Dropbear instance on its own port(s) (Settings > Ports > *Game DB*, default one free port such as 4455), direct accounts only (they cannot exit through server 2; entering through server 2 works). A game account is refused on the normal Dropbear and TLS ports, a normal account is refused on the game port; OpenSSH accepts both. Default concurrent-user limit 2. **A separate port only helps if the client sends the game traffic over its own SSH connection**; UDP game traffic rides UDPGW inside one TCP stream, so packet loss can still slow it down (head-of-line blocking) and no server setting removes that.
- **Game Profile** (Settings): `fq` + BBR + `tcp_notsent_lowat=16384` + `tcp_slow_start_after_idle=0` (and `fq` on the WAN interface) with exact restore when switched off; optional OpenSSH tuning (`Compression no`, `UseDNS no`, `IPQoS lowdelay` only on the panel's SSH ports, optional light ciphers) behind its own button because it reloads sshd. These tune this server's sending side; they cannot fix jitter on the phone-to-server path.
- **Panel IP allowlist** (Settings, optional) and hardening: request timeouts and size caps, expired sessions pruned, `GatewayPorts no` on OpenSSH. If you lock yourself out: `python3 /opt/sshplus-panel/app.py --allow-off`.
- **Network monitor** (History tab): service status, optional ping/jitter/loss to up to 3 targets with charts, and per-session RTT/retransmits from the server's TCP stack (separates server problems from the client's mobile path).
- **Concurrent-IP limit**: an account's limit counts distinct client IPs (several connections from one IP count once). When it is exceeded the newest IPs are cut and the ones already working are left alone; the Users table lists every connected IP with its connection count and the IPs that were just cut. Give accounts used on a changing network (Wi-Fi/mobile data) a limit of 2.
- **Domain and certificate in one click**: your own domain, or a free one chosen by the admin — `sslip.io`, `nip.io` (no sign-up), `DuckDNS` (free account + token) or any other wildcard-DNS suffix. The panel checks that the name points to this server, that this server can reach Let's Encrypt, installs certbot, gets a Let's Encrypt certificate (HTTP-01 on port 80) and renews it automatically. Without a domain a self-signed certificate is used (apps must allow an untrusted certificate).
- Hardening and visibility: per-IP connection limit on the TLS ports, real client addresses in the *Online* column, a *TLS details* button for apps without an import link, a Let's Encrypt *staging* switch. See [docs/REAL-WORLD-CHECKLIST.md](docs/REAL-WORLD-CHECKLIST.md) for the five steps to verify on a real server.
- The same certificate and domain also serve the panel's own HTTPS (one place to manage them). Subscription links and the subscription page list the TLS ports and SNI.

**Tunnel (two servers)**
- One-click SSH tunnel to a second "exit" server.
- Per account choose **In** (which server the user connects to) and **Out** (whose IP the user leaves with): `1→1`, `1→2`, `2→1`, `2→2`.
- UDPGW works on all four combinations; fail-closed when the tunnel is down; automatic reconnect.
- Port conflict detection/repair on both servers and firewall (ufw / firewalld) updates on both.

**Latency tuning (2.2)**
- MTProto (Telemt) runs with direct connections instead of Telegram middle-proxies, Xray runs without traffic sniffing, the proxy services (Xray, Snell, stunnel, WireGuard, Hysteria) get a higher CPU priority than the panel, and sensible network sysctl defaults (`/etc/sysctl.d/98-sshplus.conf`: BBR + `fq`, larger buffers, no slow-start after idle) are installed. These remove overhead on the server side only; they were not benchmarked on a real server here, so compare ping before/after on your own server. They cannot improve the client-to-server path.

**Security and operations**
- HTTPS with automatic self-signed certificate (upload your own in Settings), forced change of the default password at first login, login rate limit (5 failures / 5 minutes).
- Passwords shown in the panel are encrypted at rest.
- Encrypted backup / restore.
- Telegram bot: alerts and daily backup.
- Safe to re-run: existing users, ports, tunnel and settings are kept.

### More protocols and panel tabs (2.0)

Tabs, in order: **Create account · SSH · Reality · AmneziaWG · WireGuard · Hysteria 2 · Snell · MTProto · TLS & Domain · Tunnel · Stats · Settings · CK Client link**.

- **Create account (first tab):** tick one or more protocols (SSH, Reality, AmneziaWG, WireGuard, Hysteria 2, Snell, MTProto); one click creates the account in each of them under the same name. Bulk creation (SSH) is below it. SSH connection types: Normal + TLS, Normal only, TLS only, Game, and **Normal + TLS + Game** (direct only: one account that works on the plain, TLS and game ports).
- **VLESS Reality (Xray):** per-account UUID, quota, expiry and concurrent-IP limit; link, Clash/Mihomo and Xray formats.
- **AmneziaWG 3.1 / 2.0:** obfuscated WireGuard, one key and address per account; `.conf`, JSON and text downloads. 3.1 needs Linux kernel 6.7+: the tab shows your kernel and has an **Install kernel 6.7+** button (Ubuntu HWE kernel; it never restarts the server: restart it yourself, then install AmneziaWG). The panel never updates or reboots the system on its own.
- **WireGuard (plain):** one key and address per account (interface `ckwg0`, subnet 10.78.0.0/24), quota / expiry / In-Out like the others; `.conf`, JSON and text downloads and a CK Client link. Installs from the system package `wireguard-tools`. Plain WireGuard is not obfuscated and is reported to be easy for censorship systems to detect, so prefer AmneziaWG for users inside Iran.
- **Hysteria 2 (QUIC / UDP):** one `user:password` per account, quota and expiry, In and Out = server 2; `hy2://` link with a QR code, Clash/Mihomo and text downloads. The binary is downloaded from the official GitHub release when you press Install. Self-signed certificate, pinned in the link. Out = server 2 runs a second Hysteria process on its own UDP port (as the system user `sshplus-tun`, routed into the tunnel, fail-closed); the panel manages it. Salamander obfuscation is on (password shown in the tab and put in the link); CK Client reads the link. The UDP port is random by default and can be changed while the service is on (it is applied immediately).
- **Same buttons in every protocol tab:** ▦ QR, 📋 copy link, ⬇ download, ✎ edit, ✕ delete (and 🔍 where a test exists) look and behave the same for SSH, Reality, AmneziaWG, WireGuard, Hysteria 2, Snell and MTProto.
- **🔍 Connection test (AmneziaWG, WireGuard, Hysteria 2):** listens for a few seconds on the UDP port and tells you whether any packet from the client arrives. *Nothing arrives* usually means a provider/cloud firewall or the ISP is dropping UDP to that port (open the port in the provider's firewall, try another port or network); *packets arrive but no connection* points at keys, obfuscation or the client app.
- **Snell (Surge protocol):** one key = one port + PSK; the account is linked to a key. When you create a Snell account the key can be created **automatically**. Versions v1–v6 (v1–v3 are served by the open-source `open-snell`).
- **MTProto (Telegram, Telemt):** Fake-TLS proxy with per-account quota, expiry and IP limit; `tg://` link.
- **In / Out for Snell, AmneziaWG, WireGuard and Reality** too (enter through server 2 and/or leave through server 2), same as SSH accounts. Hysteria 2 supports both too (Out via a second process).
- **CK Client link tab:** tick accounts (SSH, Reality, Snell, Hysteria 2) and get **one** link that CK Client imports in one go; AmneziaWG and WireGuard accounts get their own link each (the client takes such a config only as a single profile; the 🔗 button in their tabs gives the same link). Hysteria 2 accounts can be ticked as well. MTProto is not supported by CK Client. Under the account list, **SSH ports in the link** lets you tick which ports (OpenSSH, Dropbear, tunnel Dropbear, Game, TLS) go into the link; each SSH account gets only the ones that apply to it, and its first port when none is ticked.
- Details per protocol: [`docs/`](docs/); structure and behaviour map: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

### Requirements
- Ubuntu 22.04 or 24.04 (fresh server recommended), root access.
- Internet access (packages and BadVPN are downloaded/compiled during install).
- For the tunnel: a second Linux server (Debian/Ubuntu with systemd) where root can log in with a password **once** during setup.

### Install

```bash
bash <(curl -Ls https://raw.githubusercontent.com/Sinakhani70/sshplus-panel/main/install.sh)
```

If curl is missing: `apt-get update && apt-get install -y curl`

Run it **only on the panel server** ("server 1"). The exit server is configured by the panel over SSH — never run the installer there.

At the end you should see something like:

```
Panel:     active
Dropbear:  active   (tunnel instance: active)
Tunnel:    not set up (Panel -> Tunnel tab, or: sshplus-tunnel-setup EXIT_IP)
BadVPN:    active   (tunnel instance: active)
SSH:       active
BBR:       bbr / fq
Version:   2.1.0
Panel URL: https://YOUR_SERVER_IP:2053  (first login: admin / admin, you must change it)
```

### After install
1. Open `https://YOUR_SERVER_IP:2053`. The default certificate is self-signed, so the browser warns once — continue. (An old `http://` address is redirected to `https://`.)
2. Log in with `admin` / `admin`. The panel asks for a new password (8+ characters) and stays locked until you set it.
3. Create an account. In your SSH client connect to the server IP using one of the Dropbear / SSH ports shown in the panel.
4. Set the UDPGW address in your client to `127.0.0.1:7300`.
5. Settings → **Backup**: download a backup and keep the passphrase safe. Optionally connect Telegram (see below).

The version is shown next to the logo, so you always know what is installed.

### Updating
Run the same install command again on server 1. Users, ports, tunnel, passwords and settings are kept. The panel re-applies the exit-server side by itself a few seconds after it starts. After updating from a version older than 1.5 the panel address is `https://`.

### Downloads (CK Client)

| Platform | Link |
|---|---|
| Windows (installer) | [CK-Client-Setup.exe](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client-Setup.exe) |
| Windows (portable `.exe`, no install) | [ck-client.exe](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/ck-client.exe) |
| Android (APK) | [CK-Client.apk](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client.apk) |
| Old Android / old CPUs (APK) | [CK-Client-old-android.apk](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client-old-android.apk) |

### Windows and Android clients
Use the **CK Client** app to connect to this panel: **[⬇ Windows installer](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client-Setup.exe)** · **[⬇ Android APK](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client.apk)** · [details](https://github.com/Sinakhani70/sshplus-panel/tree/main/ck-client). **SSH account:** copy the account link (or the subscription link) in the panel, open the app, tap **Import**, then **Connect**; UDPGW stays on `127.0.0.1:7300`. **Snell** (Settings > Snell in the panel, v4/v5 servers): copy the *Surge-style line* the panel shows (`CK-Snell = snell, HOST, PORT, psk=..., version=5, obfs=...`) and use **Import** the same way. Android: allow "install unknown apps" and choose *Install anyway* if Play Protect asks. The apps are young: the Snell part is checked against another Snell implementation, not yet against a real `snell-server`.

### Tunnel

Users connect to this server (server 1). The exit server (server 2) is only used for the traffic you send through it.

**Set up** — Panel → **Tunnel** tab → exit server IP, SSH port, root password → **Install & connect**. One click installs a key-based SSH login, prepares the exit server (`PermitTunnel`, IP forwarding, NAT, firewall) and brings up an SSH layer-3 tunnel (`ssh -w`, device `tun99`, `10.99.0.0/30`). The password is used once and never stored. Terminal alternative (nothing typed into the web page): `sshplus-tunnel-setup EXIT_IP [PORT] [USER]`.

**In / Out per account** — when you create or edit an account:

| In | Out | Meaning |
|----|-----|---------|
| server 1 | server 1 | normal "Direct" account |
| server 1 | server 2 | "Tunnel" account: user connects to server 1, leaves with server 2's IP |
| server 2 | server 1 | user connects to server 2's IP, leaves with server 1's IP |
| server 2 | server 2 | user connects to and leaves with server 2's IP |

- Out = server 2 accounts work on the OpenSSH ports and the dedicated **tunnel Dropbear** ports (default 2087, 2096); the normal Dropbear ports accept only Out = server 1 accounts.
- In = server 2: this server's ports are published on the exit server and forwarded through the tunnel. Port 22 and every port the exit server already listens on are never taken over, so admin access to both servers stays open. Entry via server 2 is *published*, not enforced (the same account can also connect straight to server 1); the Out side is enforced.
- **Fail-closed:** if the tunnel is down, every path that goes through it is blocked instead of leaking out through the wrong IP (IPv6 is blocked for tunnel accounts). The tunnel reconnects automatically.
- **UDPGW** (games/calls) works on all combinations; for Out = server 2 a second badvpn instance (UDP port + 1) runs in the tunnel path and connections to `127.0.0.1:7300` are redirected to it transparently, so clients keep the same setting.

**Port coordination and firewalls** — the installer and the panel never pick ports that another program (nginx, x-ui, …) already listens on; a configured port that gets taken is replaced by a free one. On the exit server a busy port is published under another number (e.g. 442 → 10442) so this server's ports and client configs do not change. ufw / firewalld of **both** servers are updated. The Tunnel tab shows the port table and a **Check & fix conflicts** button; the check also runs on panel start, tunnel install and every port change. Your cloud provider's own firewall / security group must still allow the published ports.

**Limits** — the tunnel is IPv4-only and runs over TCP/SSH (keep BBR on for both servers); one exit server at a time; users entering through server 2 are seen by server 1 with the exit server's address.

### Panel features

**Subscription page and QR** — every account has a secret link `https://HOST:2053/s/<token>` (button 🔗 in the account list): a login-free page with expiry, usage, connection info (follows In/Out and port mapping), an `ssh://` link and a QR code. Wrong tokens are rate-limited per IP. The same link also works for **apps**: browsers get the page, apps get the standard subscription list (base64 of `ssh://` links, with usage/expiry headers); force a format with `?fmt=plain|b64|html` (`?auth=b64` for the base64-login variant). If an app rejects the self-signed certificate, install a real certificate or enable the optional plain-HTTP subscription URL in Settings → HTTPS (the password is inside the link, so use it only if needed).

**Templates and bulk creation** — save the create form as a template and apply it later. *Bulk creation*: prefix + count (1–200) + days/quota/limit/In/Out; random passwords (or one shared password); copy or download the result as CSV; name collisions are reported per account.

**Statistics tab** — every minute the panel records tunnel state and latency, CPU/RAM and per-user traffic: tunnel availability (24 h), server load (24 h), daily traffic (14 days), top users (7 days).

**Backup and restore** — Settings → Backup. One file with users (including password hashes and expiry), quota/usage, ports, tunnel configuration and SSH key, Telegram settings, templates and history, encrypted with a passphrase you choose. Restore re-creates missing Linux accounts, re-applies the tunnel and restarts the panel. Without the passphrase the file cannot be opened.

**Telegram** — Settings → Telegram:
1. Create a bot with `@BotFather` and paste the token.
2. Send `/start` to the bot and press **Find chat id**, then Save.
3. Choose the alerts: tunnel down/up, quota 90% / full, account expiring (3 days) / expired, CPU/RAM high for 3 minutes (each alert is sent once, no spam), daily encrypted backup (needs a backup passphrase and an hour).
4. Bot commands (only from the configured chat): `/status`, `/users`, `/online`, `/backup`.

If Telegram cannot be reached from the server (it is often blocked), the panel automatically falls back to the tunnel and remembers what worked.

**HTTPS** — Settings → HTTPS shows the current certificate. To use a real certificate (for example from Let's Encrypt, if you have a domain) paste the full chain and the private key there; they are checked before being activated.

### Useful commands

```bash
# change the panel admin login from the terminal (also the way back in if you forget it)
sshplus-pass NEWUSER NEWPASSWORD

# set up / replace the tunnel from the terminal
sshplus-tunnel-setup EXIT_IP [PORT] [USER]

# service status
systemctl status sshplus-panel sshplus-dropbear sshplus-dropbear-t sshplus-tunnel badvpn badvpn-t

# logs
journalctl -u sshplus-dropbear -n 50 --no-pager
journalctl -u sshplus-tunnel -n 50 --no-pager
tail -50 /var/log/sshplus/install.log

# listening ports
ss -tlnp | grep -E 'dropbear|badvpn|sshd'

# check BBR
sysctl net.ipv4.tcp_congestion_control
```

### Files

Everything the panel owns lives in `/etc/CK.VPN` (`panel/` = code, `data/` = settings and accounts). `/opt/sshplus-panel` and `/etc/SSHPlus` below are symlinks to them. Full map of the structure and behaviour: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

| Path | Purpose |
|------|---------|
| `/opt/sshplus-panel/` | panel (`app.py`, `index.html`) |
| `/etc/SSHPlus/panel.json` | panel login and port |
| `/etc/SSHPlus/users.db` | SSH account list (`/root/users.db` is a symlink to it) |
| `/etc/SSHPlus/awg.json`, `wgu.json`, `hy2.json`, `reality.json`, `snell.json`, `mtp.json`, `bundles.json` | AmneziaWG, WireGuard, Hysteria 2, Reality, Snell, MTProto accounts and settings; CK Client links |
| `/etc/CK.VPN/telemt/` | MTProto (Telemt) config (`/etc/telemt` is a symlink to it) |
| `/etc/SSHPlus/ports.json`, `badvpn.conf` | SSH / Dropbear / tunnel-Dropbear / game-Dropbear ports, UDPGW settings |
| `/etc/SSHPlus/meta.json` | per-account data (encrypted passwords, quota, usage, subscription token) |
| `/etc/SSHPlus/secret.key` | key for the encrypted values (root only) |
| `/etc/SSHPlus/panel.crt`, `panel.key` | certificate + key (panel HTTPS **and** SSH over TLS) |
| `/etc/SSHPlus/tls.json`, `stunnel.conf`, `shells.*` | SSH-over-TLS settings, generated stunnel config, per-instance shell lists |
| `/etc/SSHPlus/tunnel.conf`, `tunnel_key`, `tunnel_known_hosts` | tunnel configuration and its SSH key |
| `/etc/SSHPlus/telegram.json`, `templates.json`, `history.json` | Telegram settings, account templates, statistics |
| `/etc/ssh/sshd_config.d/00-sshplus.conf` | OpenSSH settings managed by the panel |
| `/var/log/sshplus/install.log` | install log |

### Security notes
- The panel is served over HTTPS on port 2053 (self-signed certificate by default, so the browser warns; upload your own in Settings). The default `admin/admin` must be changed at the first login; the panel is locked until then.
- Passwords shown in the panel are encrypted at rest (Fernet) in `meta.json`. The key `/etc/SSHPlus/secret.key` lives on the same server (root only), so this protects copies of the file and backups, **not** a compromised root. The real account passwords are only hashes in `/etc/shadow`, as usual.
- Backups contain the tunnel's private key and password hashes — they are encrypted, but keep the file and the passphrase apart.
- Traffic accounting is approximate (per-process I/O counters); do not rely on it for exact billing.
- Dropbear connections are briefly dropped when ports are changed from the panel.
- Tunnel: the exit server's password typed in the Tunnel tab goes over the panel's HTTPS; with the self-signed certificate make sure you really reached your own panel (check the certificate once) or use `sshplus-tunnel-setup`. The tunnel's SSH key gives server 1 root access to the exit server, so protect server 1. The exit server's host key is trusted on first connection.
- `PermitRootLogin yes` is enabled for compatibility. Consider SSH keys for root and disabling password login for it.
- SSH over TLS: behind stunnel Dropbear sees every TLS client as `127.0.0.1`, so the per-client address is not available for TLS sessions (and TLS uses 6 Dropbear processes per account type to avoid Dropbear's 5-unauthenticated-connections-per-IP limit). Port 80 is opened for Let's Encrypt and must stay free (renewals use it). Free wildcard-DNS names (`sslip.io`, `nip.io`) share Let's Encrypt rate limits with everyone who uses them: if a request is refused, use another service or your own domain. The `ssh://` link for TLS (`?security=tls&sni=...`) is a convention, not a standard: if an app does not accept it, enter host, port and SNI by hand. A restored backup brings the certificate files but not certbot's renewal data: request the certificate again with one click.

### Troubleshooting

| Symptom | Fix |
|---|---|
| Panel install jobs fail with `dpkg was interrupted, you must manually run 'dpkg --configure -a'` | `dpkg --configure -a` then `apt-get -f install -y`, then run the install from the panel again. (The installer also does this first.) |
| `Could not get lock /var/lib/dpkg/lock` | Another apt is running (often `unattended-upgrades` on a fresh VPS). Wait a few minutes, or check `ps aux \| grep -E 'apt\|dpkg'`. |
| `curl: command not found` | `apt-get update && apt-get install -y curl` |
| AmneziaWG 3.1 asks for a newer kernel | AmneziaWG tab > **Install kernel 6.7+** (Ubuntu), then restart the server yourself, then install AmneziaWG. |
| WireGuard / AmneziaWG / Hysteria 2: ping works or the service is up but the app cannot connect | These are UDP protocols. Press 🔍 in the tab and connect from the phone: if no packet arrives, open the UDP port in the **provider's** firewall and try another port or another network (Wi-Fi / another operator). If packets arrive, check keys, obfuscation (Salamander password) and the client version. Plain WireGuard is often blocked inside Iran: use AmneziaWG. |
| Certificate request stops at « Requesting the certificate » | It now ends after 2 minutes with a reason and shows certbot's last lines live. Usually Let's Encrypt cannot reach TCP port 80 from outside (provider/cloud firewall, Cloudflare proxy on: use « DNS only »), or this server cannot reach Let's Encrypt. Log: `/var/log/letsencrypt/letsencrypt.log`. A Cloudflare **Origin Certificate** is not trusted by browsers when the proxy is off: use Let's Encrypt instead. |
| Login with the domain says « Could not reach the panel » but the IP works | The message shows the real error and whether a plain GET reaches the panel (everything cut: domain/SNI filtering, certificate, DNS) or only the login POST. Check that the panel certificate is trusted for that domain (see the row above). |
| Panel does not open | `systemctl status sshplus-panel` and `journalctl -u sshplus-panel -n 50 --no-pager` |
| Install log | `/var/log/sshplus/install.log` |

### Uninstall

Remove the tunnel in the panel first (it also takes the forwarded ports back from the exit server), then:

```bash
systemctl disable --now sshplus-panel sshplus-dropbear sshplus-dropbear-t sshplus-dropbear-s sshplus-dropbear-ts sshplus-stunnel sshplus-tunnel sshplus-tunnel-net badvpn badvpn-t
/usr/local/bin/sshplus-tunnel-net clean
/usr/local/bin/sshplus-tls-fw clean
rm -f /etc/systemd/system/sshplus-panel.service /etc/systemd/system/sshplus-dropbear.service /etc/systemd/system/sshplus-dropbear-t.service /etc/systemd/system/sshplus-dropbear-s.service /etc/systemd/system/sshplus-dropbear-ts.service /etc/systemd/system/sshplus-stunnel.service /etc/systemd/system/sshplus-tunnel.service /etc/systemd/system/sshplus-tunnel-net.service /etc/systemd/system/badvpn.service /etc/systemd/system/badvpn-t.service
systemctl daemon-reload
rm -rf /opt/sshplus-panel /etc/SSHPlus
rm -f /usr/local/bin/start-dropbear.sh /usr/local/bin/start-badvpn.sh /usr/local/bin/sshplus-shell /usr/local/bin/sshplus-shell-{t,n,tn,s,ts} /usr/local/bin/sshplus-tls-fw /usr/local/bin/sshplus-pass /usr/local/bin/sshplus-tunnel-net /usr/local/bin/start-tunnel.sh /usr/local/bin/sshplus-tunnel-setup /usr/local/bin/badvpn-udpgw
```

Accounts stay on the system; remove them with `userdel USERNAME`. Make sure you still have another way into the server (for example port 22) before deleting `/etc/ssh/sshd_config.d/00-sshplus.conf`.

On the exit server (only if you did not remove the tunnel in the panel): `systemctl disable --now sshplus-exit; rm -f /usr/local/bin/sshplus-exit.sh /etc/systemd/system/sshplus-exit.service /etc/sshplus-exit.ports /etc/ssh/sshd_config.d/01-sshplus-tunnel.conf`, then reload sshd.

### Development

Structure and behaviour map: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

`install.sh` is what users download, so it stays **one file** — but it is **generated**. Edit the real sources and rebuild:

| Path | What it is |
|------|------------|
| `panel/app.py` | panel backend (Python) |
| `panel/index.html`, `panel/ui.js` | panel UI: markup + CSS, and the JavaScript |
| `scripts/` | helper scripts installed to `/usr/local/bin` |
| `systemd/` | service units |
| `installer/install.sh.in` | installer skeleton (steps, config); each big block is a line `@@INCLUDE path@@` |
| `tests/` | unit tests (`python3 -m unittest discover -s tests -v`) |

```bash
./build.sh          # regenerate install.sh from the sources
./build.sh --check  # fail if install.sh is not up to date (run before every commit)
```

Do not edit `install.sh` by hand; the next build would overwrite it.

### Disclaimer
Use this software only on servers you own or administer, and in accordance with the laws that apply to you. It is provided as-is, without warranty.

---

<div dir="rtl">

<a name="فارسی"></a>

## فارسی

### امکانات

**هسته**
- OpenSSH مستقیم (پیش‌فرض پورت‌های ۲۲ و ۲۲۲۲). پورت SSH اختصاصی خودت که بیرون از پنل تنظیم کرده‌ای هرگز دست نمی‌خورد.
- Dropbear با حداکثر ۶ پورت قابل تنظیم.
- BadVPN UDPGW (پیش‌فرض `127.0.0.1:7300`) برای ترافیک UDP مثل بازی آنلاین، DNS و تماس از داخل تونل SSH.
- BBR که خودکار نصب می‌شود و از پنل قابل روشن/خاموش شدن است.

**پنل وب (HTTPS، پورت ۲۰۵۳)**
- ساخت، ویرایش و حذف اکانت؛ سهمیه‌ی حجم (GB)، تاریخ انقضا، محدودیت اتصال همزمان.
- **قالب** و **ساخت دسته‌ای** اکانت (۱ تا ۲۰۰ اکانت، رمز تصادفی یا مشترک، خروجی CSV).
- **صفحه‌ی اشتراک و QR** برای هر اکانت.
- **رابط انگلیسی / فارسی**: دکمه‌ی زبان (بالا سمت چپ و در صفحه‌ی ورود) کل پنل و جهت صفحه را عوض می‌کند و انتخابت به خاطر سپرده می‌شود. صفحه‌ی اشتراک هم همین دکمه را دارد (`?lang=en`).
- نمایش زنده‌ی کاربران آنلاین و مصرف CPU / RAM / شبکه، **تب آمار** (سلامت تانل، بار سرور، مصرف روزانه، پرمصرف‌ترین‌ها).
- تغییر پورت‌های SSH، Dropbear و BadVPN، روشن/خاموش کردن BBR، کپی سریع مشخصات اتصال.

**SSH روی TLS (جدید در ۱.۷)**
- **تب «TLS و دامنه»**: با یک کلید SSH داخل TLS قرار می‌گیرد (stunnel جلوی دو Dropbear محلی). پورت اکانت‌های معمولی (پیش‌فرض ۴۴۳) و اکانت‌های تانل (پیش‌فرض ۸۸۴۳) جداست.
- **نوع اتصال هر اکانت** (ساخت، ویرایش، دسته‌ای، قالب): *معمولی + TLS*، *فقط معمولی*، *فقط TLS*. این محدودیت روی هر نمونه‌ی Dropbear اعمال می‌شود؛ اکانت «فقط TLS» روی پورت‌های Dropbear معمولی و اکانت «فقط معمولی» روی پورت‌های TLS وارد نمی‌شود. اکانت «فقط TLS» روی OpenSSH (پورت ۲۲ و ...) هم وارد نمی‌شود. ورود از سرور ۲ هم با TLS کار می‌کند (پورت‌های TLS فوروارد می‌شوند).
- **اکانت Game** (نوع اتصال *Game*): نمونه‌ی جدای Dropbear با پورت جدا (تنظیمات > پورت‌ها > *Game DB*؛ پیش‌فرض یک پورت آزاد مثل ۴۴۵۵)، فقط اکانت مستقیم (از سرور ۲ خارج نمی‌شود؛ ورود از سرور ۲ کار می‌کند). اکانت Game روی پورت‌های Dropbear معمولی و TLS رد می‌شود و اکانت معمولی روی پورت Game؛ OpenSSH هر دو را می‌پذیرد. کاربر همزمان پیش‌فرض ۲. **پورت جدا فقط وقتی کمک می‌کند که کلاینت ترافیک بازی را با اتصال SSH جدا بفرستد**؛ ترافیک UDP بازی داخل UDPGW و یک جریان TCP می‌رود و افت بسته می‌تواند آن را کند کند و هیچ تنظیم سرور آن را برطرف نمی‌کند.
- **Game Profile** (تنظیمات): ‏`fq` + BBR + ‏`tcp_notsent_lowat=16384` + ‏`tcp_slow_start_after_idle=0` (و `fq` روی کارت شبکه) با بازگشت دقیق هنگام خاموش‌کردن؛ تنظیمات اختیاری OpenSSH (‏`Compression no`، ‏`UseDNS no`، ‏`IPQoS lowdelay` فقط روی پورت‌های SSH همین پنل، رمزهای سبک اختیاری) با دکمه‌ی جدا چون sshd را reload می‌کند. این‌ها سمت ارسال همین سرور را تنظیم می‌کنند و جیتر مسیر گوشی تا سرور را درست نمی‌کنند.
- **آدرس‌های مجاز پنل** (تنظیمات، اختیاری) و سخت‌سازی: timeout و سقف اندازه‌ی درخواست، پاک‌سازی نشست‌های منقضی، ‏`GatewayPorts no` روی OpenSSH. اگر قفل شدی: ‏`python3 /opt/sshplus-panel/app.py --allow-off`.
- **مانیتور شبکه** (تب تاریخچه): وضعیت سرویس‌ها، پینگ/جیتر/لاس اختیاری تا ۳ هدف با نمودار، و RTT و بازارسال هر نشست از TCP همین سرور (مشکل سرور را از مسیر موبایل کاربر جدا می‌کند).
- **محدودیت IP همزمان**: محدودیت هر اکانت بر اساس تعداد IP متفاوت شمرده می‌شود (چند اتصال از یک IP یک‌بار حساب می‌شود). وقتی از حد بگذرد IPهای جدیدتر قطع می‌شوند و IPهایی که از قبل کار می‌کردند دست‌نخورده می‌مانند؛ جدول کاربران همه‌ی IPهای متصل با تعداد اتصال هر کدام و IPهایی را که تازه قطع شده‌اند نشان می‌دهد. برای اکانتی که روی شبکه‌ی متغیر (وای‌فای/دیتا) استفاده می‌شود حد ۲ بگذار.
- **دامنه و گواهی با یک کلیک**: دامنه‌ی خودت، یا یک دامنه‌ی رایگان به انتخاب ادمین — `sslip.io` و `nip.io` (بدون ثبت‌نام)، `DuckDNS` (حساب رایگان + توکن) یا هر پسوند wildcard-DNS دیگر. پنل بررسی می‌کند نام به این سرور اشاره کند و سرور به Let's Encrypt دسترسی دارد، certbot را نصب می‌کند، گواهی Let's Encrypt (تأیید HTTP روی پورت ۸۰) می‌گیرد و خودکار تمدید می‌کند. بدون دامنه گواهی self-signed استفاده می‌شود (برنامه باید گواهی نامعتبر را بپذیرد).
- سخت‌سازی و دید بهتر: محدودیت اتصال به ازای هر IP روی پورت‌های TLS، نمایش IP واقعی کلاینت در ستون «آنلاین»، دکمه‌ی «مشخصات TLS» برای برنامه‌های بدون لینک import و سوییچ staging برای Let's Encrypt. پنج مرحله‌ی آزمون روی سرور واقعی در [docs/REAL-WORLD-CHECKLIST.md](docs/REAL-WORLD-CHECKLIST.md).
- همین گواهی و دامنه برای HTTPS خودِ پنل هم استفاده می‌شود (یک جا برای مدیریت). لینک اشتراک و صفحه‌ی اشتراک پورت‌های TLS و SNI را نشان می‌دهند.

**تانل (دو سرور)**
- تانل SSH با یک کلیک به یک سرور دوم («خروجی»).
- برای هر اکانت **In** (کاربر به کدام سرور وصل شود) و **Out** (با IP کدام سرور خارج شود) را انتخاب می‌کنی: `۱←۱`، `۱←۲`، `۲←۱`، `۲←۲`.
- UDPGW روی هر چهار ترکیب کار می‌کند؛ با قطع تانل مسیر بسته می‌شود (fail-closed)؛ اتصال مجدد خودکار است.
- تشخیص و رفع تداخل پورت روی هر دو سرور و به‌روزرسانی فایروال (ufw / firewalld) هر دو.

**کاهش تأخیر (۲.۲)**
- MTProto (Telemt) مستقیم وصل می‌شود نه از میدل‌پروکسی تلگرام، Xray بدون sniffing اجرا می‌شود، سرویس‌های پروکسی (Xray، Snell، stunnel، WireGuard، Hysteria) اولویت CPU بالاتر از پنل دارند و تنظیمات شبکهٔ مناسب (`/etc/sysctl.d/98-sshplus.conf`: BBR + `fq`، بافر بزرگ‌تر، بدون slow-start بعد از بیکاری) نصب می‌شود. این‌ها فقط سربار سمت سرور را کم می‌کنند؛ روی سرور واقعی بنچمارک نشده‌اند، پس پینگ قبل/بعد را روی سرور خودت مقایسه کن. مسیر کلاینت تا سرور را بهتر نمی‌کنند.

**امنیت و عملیات**
- HTTPS با گواهی self-signed خودکار (گواهی خودت را در تنظیمات می‌گذاری)، تغییر اجباری رمز پیش‌فرض در اولین ورود، محدودیت تلاش ورود (۵ تلاش ناموفق در ۵ دقیقه).
- رمزهایی که پنل نشان می‌دهد در حالت ذخیره رمزنگاری می‌شوند.
- بکاپ و بازیابی رمزنگاری‌شده.
- ربات تلگرام: هشدار و بکاپ روزانه.
- اجرای دوباره‌ی اسکریپت امن است: کاربران، پورت‌ها، تانل و تنظیمات حفظ می‌شوند.

### پروتکل‌ها و تب‌های بیشتر (نسخهٔ ۲)

ترتیب تب‌ها: **ساخت اکانت · SSH · Reality · AmneziaWG · WireGuard · Hysteria 2 · Snell · MTProto · TLS و دامنه · تانل · آمار · تنظیمات سرور · لینک CK Client**.

- **ساخت اکانت (تب اول):** یک یا چند پروتکل را تیک بزن (SSH، Reality، AmneziaWG، WireGuard، Hysteria 2، Snell، MTProto)؛ با یک کلیک اکانت با همان نام در همه‌شان ساخته می‌شود. ساخت دسته‌ای (SSH) زیر آن است. نوع اتصال SSH: معمولی + TLS، فقط معمولی، فقط TLS، Game و **معمولی + TLS + Game** (فقط مستقیم: یک اکانت که روی پورت‌های معمولی، TLS و Game کار می‌کند).
- **VLESS Reality (Xray):** برای هر اکانت UUID، حجم، انقضا و محدودیت IP همزمان؛ قالب لینک، Clash/Mihomo و Xray.
- **AmneziaWG نسخهٔ ۳.۱ / ۲.۰:** وایرگارد مبهم‌شده، برای هر اکانت یک کلید و آدرس؛ دانلود `.conf`، JSON و متن. نسخهٔ ۳.۱ کرنل لینوکس ۶.۷ یا بالاتر می‌خواهد: تب کرنل را نشان می‌دهد و دکمهٔ **نصب کرنل ۶.۷+** دارد (کرنل HWE اوبونتو؛ سرور را ری‌استارت نمی‌کند: خودت ری‌استارت کن، بعد AmneziaWG را نصب کن). پنل هیچ‌وقت خودش سیستم را آپدیت یا ری‌استارت نمی‌کند.
- **WireGuard (ساده):** برای هر اکانت یک کلید و آدرس (اینترفیس `ckwg0`، زیرشبکهٔ 10.78.0.0/24)، حجم، انقضا و In/Out مثل بقیه؛ دانلود `.conf`، JSON و متن، **QR کد** و لینک CK Client. از بستهٔ `wireguard-tools` سیستم نصب می‌شود. WireGuard ساده مبهم‌سازی ندارد و طبق گزارش‌های رایج (تأییدنشده) فیلترینگ آن را راحت تشخیص می‌دهد؛ برای کاربران داخل ایران AmneziaWG بهتر است.
- **Hysteria 2 (QUIC / UDP):** برای هر اکانت یک `user:password`، حجم و انقضا، In و Out = سرور ۲؛ لینک `hy2://` با **QR کد و دکمهٔ کپی**، دانلود Clash/Mihomo و متن. فایل برنامه با دکمهٔ نصب از انتشار رسمی GitHub دانلود می‌شود. گواهی خودامضا و اثرانگشتش در لینک است. برای Out = سرور ۲ یک پروسهٔ دوم Hysteria با پورت UDP جدا اجرا می‌شود (با کاربر سیستمی `sshplus-tun`، مسیر تانل، fail-closed) و پنل خودش مدیریتش می‌کند. مبهم‌سازی Salamander روشن است (رمزش در تب نمایش داده می‌شود و در لینک هست) و CK Client لینک را می‌خواند. پورت UDP به‌صورت پیش‌فرض تصادفی است و با روشن بودن سرویس هم قابل تغییر است (فوراً اعمال می‌شود).
- **دکمه‌های یکسان در همهٔ تب‌های پروتکل:** ▦ QR، 📋 کپی لینک، ⬇ دانلود، ✎ ویرایش، ✕ حذف (و 🔍 جایی که تست دارد) برای SSH، Reality، AmneziaWG، WireGuard، Hysteria 2، Snell و MTProto یک شکل و یک رفتار دارند.
- **🔍 تست اتصال (AmneziaWG، WireGuard، Hysteria 2):** چند ثانیه روی پورت UDP گوش می‌دهد و می‌گوید پکتی از کلاینت می‌رسد یا نه. *هیچ پکتی نمی‌رسد* معمولاً یعنی فایروال دیتاسنتر/پنل ارائه‌دهنده یا ISP پورت UDP را می‌بندد (پورت را در فایروال ارائه‌دهنده باز کن، پورت یا شبکهٔ دیگری امتحان کن)؛ *پکت می‌رسد ولی وصل نمی‌شود* یعنی مشکل کلید، مبهم‌سازی یا برنامهٔ کلاینت است.
- **Snell (پروتکل Surge):** هر کلید = یک پورت + PSK؛ اکانت به یک کلید وصل می‌شود. موقع ساخت اکانت Snell کلید می‌تواند **خودکار** ساخته شود. نسخه‌های v1 تا v6 (v1 تا v3 با `open-snell` متن‌باز اجرا می‌شوند).
- **MTProto (تلگرام، Telemt):** پروکسی Fake-TLS با حجم، انقضا و محدودیت IP برای هر اکانت؛ لینک `tg://`.
- **In / Out برای Snell، AmneziaWG، WireGuard و Reality** هم هست (ورود از سرور ۲ و/یا خروج از سرور ۲)، مثل اکانت‌های SSH. Hysteria 2 هم هر دو را دارد (Out با پروسهٔ دوم).
- **تب لینک CK Client:** اکانت‌ها (SSH، Reality، Snell، Hysteria 2) را تیک بزن و **یک** لینک بگیر که CK Client یکجا وارد می‌کند؛ اکانت‌های AmneziaWG و WireGuard هرکدام لینک جدا می‌گیرند (کلاینت چنین کانفیگی را فقط تک‌پروفایل می‌پذیرد؛ دکمهٔ 🔗 در تبشان همین لینک را می‌دهد). MTProto را CK Client پشتیبانی نمی‌کند. حساب‌های Hysteria 2 را هم می‌توان تیک زد. زیر لیست اکانت‌ها بخش **پورت‌های SSH داخل لینک** هست: پورت‌هایی (OpenSSH، Dropbear، Dropbear تانل، Game، TLS) را که می‌خواهی در لینک باشند تیک بزن؛ هر اکانت SSH فقط پورت‌هایی را می‌گیرد که به خودش می‌خورد و اگر هیچ‌کدام تیک نخورد، فقط اولین پورتش.
- جزئیات هر پروتکل: [`docs/`](docs/)؛ نقشهٔ ساختار و رفتار: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

### پیش‌نیازها
- اوبونتو ۲۲.۰۴ یا ۲۴.۰۴ (ترجیحاً سرور تازه) و دسترسی root.
- اینترنت (بسته‌ها و BadVPN هنگام نصب دانلود و کامپایل می‌شوند).
- برای تانل: یک سرور لینوکس دوم (دبیان/اوبونتو با systemd) که root آن **فقط یک بار** هنگام نصب با رمز وارد شود.

### نصب

```bash
bash <(curl -Ls https://raw.githubusercontent.com/Sinakhani70/sshplus-panel/main/install.sh)
```

اگر curl نصب نبود: `apt-get update && apt-get install -y curl`

دستور را **فقط روی سرور پنل** («سرور ۱») اجرا کن. سرور خروجی را خودِ پنل از طریق SSH تنظیم می‌کند؛ آنجا هرگز نصب‌کننده را اجرا نکن.

در پایان نصب باید خروجی‌ای شبیه این ببینی:

```
Panel:     active
Dropbear:  active   (tunnel instance: active)
Tunnel:    not set up (Panel -> Tunnel tab, or: sshplus-tunnel-setup EXIT_IP)
BadVPN:    active   (tunnel instance: active)
SSH:       active
BBR:       bbr / fq
Version:   2.1.0
Panel URL: https://YOUR_SERVER_IP:2053  (first login: admin / admin, you must change it)
```

### بعد از نصب
۱. آدرس `https://IP_SERVER:2053` را باز کن. گواهی پیش‌فرض self-signed است و مرورگر یک بار هشدار می‌دهد؛ ادامه بده. (آدرس قدیمی `http://` خودکار به `https://` می‌رود.)
۲. با `admin` / `admin` وارد شو. پنل رمز جدید (حداقل ۸ کاراکتر) می‌خواهد و تا آن موقع قفل می‌ماند.
۳. یک اکانت بساز. در کلاینت SSH با IP سرور و یکی از پورت‌های Dropbear یا SSH که در پنل نمایش داده می‌شود وصل شو.
۴. آدرس UDPGW را در کلاینت `127.0.0.1:7300` بگذار.
۵. تنظیمات ← **بکاپ**: یک بکاپ بگیر و پسفریز را جای امن نگه دار. اگر خواستی تلگرام را وصل کن (پایین‌تر).

نسخه‌ی نصب‌شده کنار لوگو نمایش داده می‌شود.

### آپدیت
همان دستور نصب را دوباره روی سرور ۱ اجرا کن. کاربران، پورت‌ها، تانل، رمزها و تنظیمات حفظ می‌شوند. چند ثانیه بعد از بالا آمدن پنل، سمت سرور خروجی را خودش دوباره اعمال می‌کند. بعد از آپدیت از نسخه‌های قدیمی‌تر از ۱.۵، آدرس پنل `https://` است.

### دانلود (CK Client)

| سیستم | لینک |
|---|---|
| ویندوز (نصب‌کننده) | [CK-Client-Setup.exe](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client-Setup.exe) |
| ویندوز (فایل exe بدون نصب) | [ck-client.exe](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/ck-client.exe) |
| اندروید (APK) | [CK-Client.apk](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client.apk) |
| اندروید قدیمی / CPU قدیمی (APK) | [CK-Client-old-android.apk](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client-old-android.apk) |

### کلاینت ویندوز و اندروید
برای اتصال به این پنل از برنامه‌ی **CK Client** استفاده کن: **[⬇ نصب‌کننده‌ی ویندوز](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client-Setup.exe)** · **[⬇ دانلود APK اندروید](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client.apk)** · [⬇ اندروید قدیمی / CPU قدیمی](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client-old-android.apk) · [توضیحات](https://github.com/Sinakhani70/sshplus-panel/tree/main/ck-client). **اکانت SSH:** لینک اکانت (یا لینک اشتراک) را در پنل کپی کن، برنامه را باز کن، **Import** و بعد **Connect** را بزن؛ UDPGW روی `127.0.0.1:7300` می‌ماند. **Snell** (در پنل: تنظیمات ← Snell، سرور نسخه ۴ یا ۵): «خط شبه‌Surge» که پنل نشان می‌دهد (`CK-Snell = snell, HOST, PORT, psk=..., version=5, obfs=...`) را کپی کن و همان‌طور **Import** بزن. اندروید: اجازه‌ی «نصب برنامه ناشناس» را بده و اگر Play Protect هشدار داد *Install anyway* را بزن. برنامه‌ها تازه‌اند: بخش Snell با یک پیاده‌سازی دیگر Snell سنجیده شده، هنوز با `snell-server` واقعی نه.

### تانل

کاربران به این سرور (سرور ۱) وصل می‌شوند. سرور خروجی (سرور ۲) فقط برای ترافیکی است که از آن عبور می‌دهی.

**راه‌اندازی** — پنل ← تب **تانل** ← IP، پورت SSH و رمز root سرور خروجی ← **نصب و برقراری تانل**. با یک کلیک ورود با کلید SSH نصب، سرور خروجی آماده (`PermitTunnel`، فوروارد IP، NAT، فایروال) و تانل لایه‌ی ۳ روی SSH (`ssh -w`، کارت `tun99`، شبکه‌ی `10.99.0.0/30`) برقرار می‌شود. رمز فقط یک بار استفاده می‌شود و ذخیره نمی‌شود. روش ترمینالی (چیزی داخل صفحه‌ی وب تایپ نمی‌شود): `sshplus-tunnel-setup EXIT_IP [PORT] [USER]`.

**In / Out برای هر اکانت** — موقع ساخت یا ویرایش اکانت:

| In | Out | معنی |
|----|-----|------|
| سرور ۱ | سرور ۱ | اکانت «مستقیم» معمولی |
| سرور ۱ | سرور ۲ | اکانت «تانل»: کاربر به سرور ۱ وصل می‌شود و با IP سرور ۲ خارج می‌شود |
| سرور ۲ | سرور ۱ | کاربر به IP سرور ۲ وصل می‌شود و با IP سرور ۱ خارج می‌شود |
| سرور ۲ | سرور ۲ | کاربر به IP سرور ۲ وصل می‌شود و با همان IP هم خارج می‌شود |

- اکانت‌های Out = سرور ۲ روی پورت‌های OpenSSH و پورت‌های اختصاصی **Dropbear تانل** (پیش‌فرض ۲۰۸۷ و ۲۰۹۶) کار می‌کنند؛ پورت‌های Dropbear معمولی فقط اکانت‌های Out = سرور ۱ را می‌پذیرند.
- In = سرور ۲: پورت‌های این سرور روی سرور خروجی منتشر و از داخل تانل فوروارد می‌شوند. پورت ۲۲ و هر پورتی که سرور خروجی خودش رویش گوش می‌دهد هرگز دست نمی‌خورد، پس دسترسی ادمین به هر دو سرور باز می‌ماند. ورود از سرور ۲ «منتشر» می‌شود، نه اجباری (همان اکانت می‌تواند مستقیم به سرور ۱ هم وصل شود)؛ سمت Out اجباری است.
- **Fail-closed:** اگر تانل قطع شود، هر مسیری که از آن می‌گذرد بسته می‌شود، نه اینکه با IP اشتباه خارج شود (IPv6 برای اکانت‌های تانل بسته است). تانل خودکار دوباره وصل می‌شود.
- **UDPGW** (بازی/تماس) روی همه‌ی ترکیب‌ها کار می‌کند؛ برای Out = سرور ۲ یک نمونه‌ی دوم badvpn (پورت UDPGW به‌علاوه‌ی ۱) در مسیر تانل اجرا می‌شود و اتصال به `127.0.0.1:7300` شفاف به آن هدایت می‌شود؛ پس تنظیم کلاینت عوض نمی‌شود.

**هماهنگی پورت‌ها و فایروال** — نصب‌کننده و پنل هیچ‌وقت پورتی را که برنامه‌ی دیگری (nginx، x-ui، …) رویش گوش می‌دهد انتخاب نمی‌کنند؛ پورت تنظیم‌شده‌ای که بعداً گرفته شود با پورت آزاد عوض می‌شود. روی سرور خروجی پورت مشغول با شماره‌ی دیگری منتشر می‌شود (مثلاً ۴۴۲ ← ۱۰۴۴۲) تا پورت‌های این سرور و کانفیگ کلاینت‌ها تغییر نکند. ufw / firewalld **هر دو** سرور به‌روز می‌شود. تب تانل جدول پورت‌ها و دکمه‌ی **بررسی و رفع تداخل** دارد؛ این بررسی با هر راه‌اندازی پنل، نصب تانل و تغییر پورت هم انجام می‌شود. فایروال خودِ ارائه‌دهنده‌ی VPS (security group) را باید خودت برای پورت‌های منتشرشده باز کنی.

**محدودیت‌ها** — تانل فقط IPv4 است و روی TCP/SSH اجرا می‌شود (BBR را روی هر دو سرور روشن نگه دار)؛ فعلاً یک سرور خروجی؛ کاربری که از سرور ۲ وارد می‌شود، روی سرور ۱ با آدرس سرور خروجی دیده می‌شود.

### امکانات پنل

**صفحه‌ی اشتراک و QR** — هر اکانت یک لینک مخصوص `https://HOST:2053/s/<token>` دارد (دکمه‌ی 🔗 در لیست): صفحه‌ای بدون نیاز به ورود با انقضا، مصرف، اطلاعات اتصال (مطابق In/Out و نگاشت پورت)، لینک `ssh://` و QR. توکن غلط برای هر IP محدودیت تعداد دارد. همین لینک برای **برنامه‌ها** هم کار می‌کند: مرورگر صفحه را می‌گیرد و برنامه فهرست استاندارد اشتراک را (base64 از لینک‌های `ssh://` همراه سربرگ مصرف/انقضا)؛ با `?fmt=plain|b64|html` قالب را اجباری کن (`?auth=b64` برای حالت base64 در بخش ورود). اگر برنامه گواهی self-signed را رد کرد، گواهی معتبر نصب کن یا گزینه‌ی اختیاری «لینک اشتراک روی HTTP ساده» را در تنظیمات ← HTTPS روشن کن (رمز داخل لینک است؛ فقط در صورت نیاز).

**قالب و ساخت دسته‌ای** — فرم ساخت اکانت را به‌عنوان قالب ذخیره و بعداً اعمال کن. *ساخت دسته‌ای*: پیشوند + تعداد (۱ تا ۲۰۰) + روز/حجم/همزمان/In/Out؛ رمز تصادفی (یا یک رمز مشترک)؛ نتیجه قابل کپی و دانلود CSV است؛ تداخل نام برای هر اکانت جداگانه گزارش می‌شود.

**تب آمار** — هر دقیقه وضعیت و تأخیر تانل، CPU/RAM و مصرف هر کاربر ثبت می‌شود: دسترس‌پذیری تانل (۲۴ ساعت)، بار سرور (۲۴ ساعت)، مصرف روزانه (۱۴ روز) و پرمصرف‌ترین کاربران (۷ روز).

**بکاپ و بازیابی** — تنظیمات ← بکاپ. یک فایل شامل کاربران (با hash رمز و انقضا)، حجم/مصرف، پورت‌ها، تنظیمات تانل و کلید SSH آن، تنظیمات تلگرام، قالب‌ها و تاریخچه، رمزنگاری‌شده با پسفریزی که خودت می‌گذاری. بازیابی اکانت‌های لینوکسیِ ناموجود را دوباره می‌سازد، تانل را دوباره اعمال می‌کند و پنل را ری‌استارت می‌کند. بدون پسفریز فایل باز نمی‌شود.

**تلگرام** — تنظیمات ← تلگرام:
۱. با `@BotFather` یک ربات بساز و توکن را بگذار.
۲. به ربات `/start` بده، «پیدا کردن Chat ID» را بزن و ذخیره کن.
۳. هشدارها را انتخاب کن: قطع/وصل تانل، ۹۰٪ و پر شدن حجم، نزدیک/پایان انقضا (۳ روز)، فشار CPU/RAM به مدت ۳ دقیقه (هر هشدار فقط یک بار می‌آید)، بکاپ روزانه‌ی رمزنگاری‌شده (پسفریز بکاپ و ساعت لازم است).
۴. دستورهای ربات (فقط از Chat ID تنظیم‌شده): `/status`، `/users`، `/online`، `/backup`.

اگر تلگرام از روی سرور باز نشود (معمولاً فیلتر است)، پنل خودکار از مسیر تانل می‌فرستد و مسیر موفق را به خاطر می‌سپارد.

**HTTPS** — تنظیمات ← HTTPS گواهی فعلی را نشان می‌دهد. برای گواهی معتبر (مثلاً Let's Encrypt اگر دامنه داری) زنجیره‌ی کامل و کلید خصوصی را همان‌جا بچسبان؛ قبل از فعال شدن بررسی می‌شوند.

### دستورات کاربردی

```bash
# تغییر نام کاربری و رمز ادمین پنل از ترمینال (راه برگشت اگر رمز را فراموش کردی)
sshplus-pass NEWUSER NEWPASSWORD

# نصب/تعویض تانل از ترمینال
sshplus-tunnel-setup EXIT_IP [PORT] [USER]

# وضعیت سرویس‌ها
systemctl status sshplus-panel sshplus-dropbear sshplus-dropbear-t sshplus-tunnel badvpn badvpn-t

# لاگ‌ها
journalctl -u sshplus-dropbear -n 50 --no-pager
journalctl -u sshplus-tunnel -n 50 --no-pager
tail -50 /var/log/sshplus/install.log

# پورت‌های در حال گوش دادن
ss -tlnp | grep -E 'dropbear|badvpn|sshd'

# بررسی BBR
sysctl net.ipv4.tcp_congestion_control
```

### مسیر فایل‌ها

همهٔ فایل‌های پنل زیر `/etc/CK.VPN` است (`panel/` = کد، `data/` = تنظیمات و اکانت‌ها). `/opt/sshplus-panel` و `/etc/SSHPlus` در جدول زیر symlink به آن‌ها هستند. نقشهٔ کامل: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

| مسیر | کاربرد |
|------|--------|
| `/opt/sshplus-panel/` | پنل (`app.py` و `index.html`) |
| `/etc/SSHPlus/panel.json` | ورود و پورت پنل |
| `/etc/SSHPlus/users.db` | فهرست اکانت‌های SSH (`/root/users.db` symlink به آن است) |
| `/etc/SSHPlus/awg.json` و `wgu.json` و `hy2.json` و `reality.json` و `snell.json` و `mtp.json` و `bundles.json` | اکانت‌ها و تنظیمات AmneziaWG، WireGuard، Hysteria 2، Reality، Snell، MTProto و لینک‌های CK Client |
| `/etc/CK.VPN/telemt/` | کانفیگ MTProto (Telemt)؛ `/etc/telemt` symlink به آن است |
| `/etc/SSHPlus/ports.json` و `badvpn.conf` | پورت‌های SSH / Dropbear / Dropbear تانل و تنظیمات UDPGW |
| `/etc/SSHPlus/meta.json` | اطلاعات هر اکانت (رمز رمزنگاری‌شده، حجم، مصرف، توکن اشتراک) |
| `/etc/SSHPlus/secret.key` | کلید مقادیر رمزنگاری‌شده (فقط root) |
| `/etc/SSHPlus/panel.crt` و `panel.key` | گواهی و کلید (HTTPS پنل **و** SSH روی TLS) |
| `/etc/SSHPlus/tls.json` و `stunnel.conf` و `shells.*` | تنظیمات SSH روی TLS، پیکربندی تولیدشده‌ی stunnel، فهرست shell هر نمونه |
| `/etc/SSHPlus/tunnel.conf` و `tunnel_key` و `tunnel_known_hosts` | تنظیمات تانل و کلید SSH آن |
| `/etc/SSHPlus/telegram.json` و `templates.json` و `history.json` | تنظیمات تلگرام، قالب‌ها، آمار |
| `/etc/ssh/sshd_config.d/00-sshplus.conf` | تنظیمات OpenSSH که پنل مدیریت می‌کند |
| `/var/log/sshplus/install.log` | لاگ نصب |

### نکات امنیتی
- پنل روی پورت ۲۰۵۳ با HTTPS بالا می‌آید (گواهی پیش‌فرض self-signed است و مرورگر هشدار می‌دهد؛ در تنظیمات گواهی خودت را بگذار). رمز پیش‌فرض `admin/admin` در اولین ورود باید عوض شود و تا آن موقع پنل قفل است.
- رمزهایی که پنل نمایش می‌دهد در `meta.json` رمزنگاری‌شده (Fernet) ذخیره می‌شوند. کلید `/etc/SSHPlus/secret.key` روی همین سرور است (فقط root)، پس از فایل کپی‌شده و بکاپ محافظت می‌کند، **نه** از دسترسی root. رمز واقعی اکانت‌ها مثل همیشه فقط به‌صورت hash در `/etc/shadow` است.
- بکاپ شامل کلید خصوصی تانل و hash رمزهاست؛ رمزنگاری‌شده است ولی فایل و پسفریز را جدا از هم نگه دار.
- شمارش ترافیک تقریبی است (بر پایه‌ی شمارنده‌های I/O هر پروسه) و برای صورتحساب دقیق قابل اتکا نیست.
- با تغییر پورت از پنل، اتصال‌های فعال Dropbear لحظه‌ای قطع می‌شوند.
- تانل: رمز سرور خروجی که در تب تانل وارد می‌کنی از طریق HTTPS پنل می‌رود؛ با گواهی self-signed مطمئن شو واقعاً به پنل خودت وصل شده‌ای (یک بار گواهی را بررسی کن) یا از `sshplus-tunnel-setup` استفاده کن. کلید SSH تانل به سرور ۱ دسترسی root روی سرور خروجی می‌دهد؛ پس از سرور ۱ محافظت کن. کلید هاست سرور خروجی در اولین اتصال پذیرفته می‌شود.
- برای سازگاری `PermitRootLogin yes` فعال است. بهتر است برای root از کلید SSH استفاده کنی و ورود با رمز را ببندی.
- SSH روی TLS: پشت stunnel، Dropbear هر کلاینت TLS را `127.0.0.1` می‌بیند، پس آدرس واقعی کلاینت برای نشست‌های TLS در دسترس نیست (و برای دور زدن سقف ۵ اتصال احراز‌نشده‌ی Dropbear به ازای هر IP، برای هر نوع اکانت ۶ پروسه‌ی Dropbear اجرا می‌شود). پورت ۸۰ برای Let's Encrypt باز می‌شود و باید آزاد بماند (تمدید هم از آن استفاده می‌کند). نام‌های رایگان wildcard-DNS (`sslip.io` و `nip.io`) سقف درخواست Let's Encrypt را با همه‌ی کاربران خود شریک‌اند؛ اگر رد شد سرویس دیگری یا دامنه‌ی خودت را امتحان کن. لینک `ssh://` برای TLS (`?security=tls&sni=...`) یک قرارداد است نه استاندارد؛ اگر برنامه نپذیرفت مشخصات (آدرس، پورت، SNI) را دستی وارد کن. بکاپ بازیابی‌شده فایل‌های گواهی را برمی‌گرداند ولی داده‌ی تمدید certbot را نه؛ گواهی را دوباره با یک کلیک بگیر.

### رفع خطاهای رایج

| مشکل | راه‌حل |
|---|---|
| نصب‌ها از پنل با پیام `dpkg was interrupted, you must manually run 'dpkg --configure -a'` شکست می‌خورند | `dpkg --configure -a` و بعد `apt-get -f install -y`، سپس نصب را دوباره از پنل بزن. (نصب‌کننده هم اول کار همین را اجرا می‌کند.) |
| `Could not get lock /var/lib/dpkg/lock` | apt دیگری در حال اجراست (معمولاً `unattended-upgrades` روی VPS تازه). چند دقیقه صبر کن یا با `ps aux \| grep -E 'apt\|dpkg'` ببین. |
| `curl: command not found` | `apt-get update && apt-get install -y curl` |
| AmneziaWG نسخهٔ ۳.۱ کرنل جدیدتر می‌خواهد | تب AmneziaWG > **نصب کرنل ۶.۷+** (اوبونتو)، بعد سرور را خودت ری‌استارت کن، بعد AmneziaWG را نصب کن. |
| WireGuard / AmneziaWG / Hysteria 2: پینگ هست یا سرویس روشن است ولی برنامه وصل نمی‌شود | این‌ها پروتکل UDP هستند. در تب دکمهٔ 🔍 را بزن و از گوشی وصل شو: اگر هیچ پکتی نرسید، پورت UDP را در فایروال **ارائه‌دهنده** باز کن و پورت یا شبکهٔ دیگری (وای‌فای / اپراتور دیگر) امتحان کن. اگر پکت می‌رسد، کلیدها، مبهم‌سازی (رمز Salamander) و نسخهٔ کلاینت را بررسی کن. WireGuard ساده در ایران اغلب بلاک است: AmneziaWG را استفاده کن. |
| درخواست گواهی در مرحلهٔ «Requesting the certificate» می‌ماند | حالا بعد از ۲ دقیقه با دلیل تمام می‌شود و آخرین خطوط certbot زنده دیده می‌شود. معمولاً Let's Encrypt از بیرون به پورت TCP 80 نمی‌رسد (فایروال دیتاسنتر، پروکسی Cloudflare روشن: «DNS only» کن) یا خود سرور به Let's Encrypt دسترسی ندارد. لاگ: `/var/log/letsencrypt/letsencrypt.log`. **Origin Certificate** کلودفلر وقتی پروکسی خاموش است برای مرورگر معتبر نیست: به‌جایش Let's Encrypt بگیر. |
| ورود با دامنه «اتصال به پنل برقرار نشد» می‌دهد ولی با IP کار می‌کند | پیام خطای واقعی را نشان می‌دهد و می‌گوید GET ساده به پنل می‌رسد (یعنی همه‌چیز قطع است: فیلتر دامنه/SNI، گواهی، DNS) یا فقط POST ورود قطع می‌شود. مطمئن شو گواهی پنل برای آن دامنه معتبر است (ردیف بالا). |
| پنل باز نمی‌شود | `systemctl status sshplus-panel` و `journalctl -u sshplus-panel -n 50 --no-pager` |
| لاگ نصب | `/var/log/sshplus/install.log` |

### حذف

اول تانل را در پنل حذف کن (پورت‌های فوروارد‌شده را هم از سرور خروجی برمی‌دارد)، بعد:

```bash
systemctl disable --now sshplus-panel sshplus-dropbear sshplus-dropbear-t sshplus-dropbear-s sshplus-dropbear-ts sshplus-stunnel sshplus-tunnel sshplus-tunnel-net badvpn badvpn-t
/usr/local/bin/sshplus-tunnel-net clean
/usr/local/bin/sshplus-tls-fw clean
rm -f /etc/systemd/system/sshplus-panel.service /etc/systemd/system/sshplus-dropbear.service /etc/systemd/system/sshplus-dropbear-t.service /etc/systemd/system/sshplus-dropbear-s.service /etc/systemd/system/sshplus-dropbear-ts.service /etc/systemd/system/sshplus-stunnel.service /etc/systemd/system/sshplus-tunnel.service /etc/systemd/system/sshplus-tunnel-net.service /etc/systemd/system/badvpn.service /etc/systemd/system/badvpn-t.service
systemctl daemon-reload
rm -rf /opt/sshplus-panel /etc/SSHPlus
rm -f /usr/local/bin/start-dropbear.sh /usr/local/bin/start-badvpn.sh /usr/local/bin/sshplus-shell /usr/local/bin/sshplus-shell-{t,n,tn,s,ts} /usr/local/bin/sshplus-tls-fw /usr/local/bin/sshplus-pass /usr/local/bin/sshplus-tunnel-net /usr/local/bin/start-tunnel.sh /usr/local/bin/sshplus-tunnel-setup /usr/local/bin/badvpn-udpgw
```

اکانت‌ها روی سیستم می‌مانند؛ با `userdel USERNAME` پاکشان کن. قبل از حذف `/etc/ssh/sshd_config.d/00-sshplus.conf` مطمئن شو راه دیگری برای ورود به سرور داری (مثلاً پورت ۲۲).

روی سرور خروجی (فقط اگر تانل را در پنل حذف نکردی): `systemctl disable --now sshplus-exit; rm -f /usr/local/bin/sshplus-exit.sh /etc/systemd/system/sshplus-exit.service /etc/sshplus-exit.ports /etc/ssh/sshd_config.d/01-sshplus-tunnel.conf` و بعد sshd را reload کن.

### توسعه

`install.sh` همان فایلی است که کاربران دانلود می‌کنند، پس **تک‌فایل** می‌ماند ولی **ساخته می‌شود**. فایل‌های اصلی را ویرایش کن و دوباره build بگیر:

| مسیر | چیست |
|------|------|
| `panel/app.py` | بک‌اند پنل (Python) |
| `panel/index.html` و `panel/ui.js` | رابط پنل: ساختار و CSS، و جاوااسکریپت |
| `scripts/` | اسکریپت‌های کمکی که در `/usr/local/bin` نصب می‌شوند |
| `systemd/` | فایل‌های سرویس |
| `installer/install.sh.in` | اسکلت نصب‌کننده (مراحل و تنظیمات)؛ هر بلوک بزرگ یک خط `@@INCLUDE path@@` است |
| `tests/` | تست‌های واحد (`python3 -m unittest discover -s tests -v`) |

```bash
./build.sh          # ساخت دوباره‌ی install.sh از منابع
./build.sh --check  # اگر install.sh به‌روز نباشد خطا می‌دهد (قبل از هر commit)
```

`install.sh` را دستی ویرایش نکن؛ build بعدی آن را بازنویسی می‌کند.

### سلب مسئولیت
این نرم‌افزار را فقط روی سرورهایی که مالک یا مدیر آن‌ها هستی و مطابق قوانین کشور خودت استفاده کن. نرم‌افزار «همان‌طور که هست» و بدون هیچ ضمانتی ارائه می‌شود.

</div>
