# Changelog

## v2.3.1
- لینک CK Client: AmneziaWG و WireGuard هم داخل همان لینک واحد می‌آیند (خط `awg://…` در لینک)؛ دیگر لینک جدا ساخته نمی‌شود. CK Client جدید لازم است؛ نسخه‌های قدیمی این خط‌ها را رد می‌کنند.
- جدول: دکمه‌های همه/هیچ بالای ستون‌ها حذف شد؛ فقط کنار اسم هر کاربر مانده است.

## v2.3.0
- CK Client link tab: accounts are shown in one table (one row per user, one column per protocol; « — » where the user has no account). « All / None » next to a user name switches all of that user's protocols, « All / None » above a column switches that protocol for every user.
- Panel font: Vazirmatn (SIL OFL 1.1) is embedded in the page (no CDN needed behind filtering; about 150 KB more).

## v2.2.9
- CK Client link tab: new **SSH ports in the link** choice. Tick the ports (OpenSSH, Dropbear, tunnel Dropbear, Game, TLS) that should be in the link; each SSH account gets only the ones that apply to it (several `ssh://` lines per account), and the first port as before when none is ticked or none matches.

## v2.2.8
- Login: when the request cannot reach the panel, the message now shows the real error and the address the page was opened from, and a second probe (plain GET) says whether everything on this address is cut (domain / SNI filtering, certificate, DNS) or only the login POST is.

## v2.2.7
- Domain and certificate: the request no longer hangs for minutes. Before asking certbot, the panel checks that this server can open the Let's Encrypt API (a blocked server fails at once with a clear message); certbot runs for at most 2 minutes, its last output lines are shown live under the step, and on timeout the whole process group is killed with a hint (port 80 not reachable from outside / Cloudflare proxy on / see the certbot log). Same for the manual renew button.

## v2.2.6
- Hysteria 2: **Out = server 2** is now available (per account, like the other protocols). A second Hysteria process (`sshplus-hy2t`, its own random UDP port, running as the system user `sshplus-tun`) serves the accounts that leave through server 2, so the tunnel script routes what it opens into the tunnel (table 100, fail-closed: nobody is served while the tunnel is down). The direct process keeps the other accounts. The panel starts/stops the second process and opens/closes its port by itself; links use the right port per account. Not tested on a real server: check that a tunnel account shows server 2's IP and that UDP works through your tunnel type.

## v2.2.5
- Hysteria 2: Salamander obfuscation is on (server `obfs`, `obfs=salamander&obfs-password=` in the link, Clash and text formats). Plain QUIC packets are fingerprinted and dropped by many ISPs; a test from a phone on LTE got no packet at the server on UDP 443 and 23654. An existing install gets an obfuscation password at the next background tick: take the links / QR codes again. Not confirmed to fix that report.
- CK Client link tab: Hysteria 2 accounts can be ticked together with SSH / Reality / Snell (CK Client now reads `hy2://` lines).

## v2.2.4
- WireGuard / Hysteria 2 tabs: typing a different UDP port while the service is on and pressing the button now applies the new port (it used to turn the service off). Colour escape codes in the shown service log are removed.

## v2.2.3
- WireGuard and Hysteria 2 tabs: new 🔍 connection test (like the AmneziaWG one): records the UDP packets that reach the port for 10 s while you connect, reads the peer's handshake and the service log, and says whether the packets never arrive (provider firewall / ISP / censorship), arrive without a handshake (key mismatch or blocked reply) or reach the server (Hysteria: check user, password, pin, SNI).
- Hysteria 2: account names are quoted in the generated YAML (a name such as `no` or `on` would be read as a boolean), and the default UDP port is a random free port instead of 443 (QUIC on UDP 443 is the most commonly throttled UDP traffic; unconfirmed for the reporter's ISP).

## v2.2.2
- Hysteria 2 tab: the version line showed the block-character logo `hysteria version` prints before its "Version:" line (garbled squares on phones); only the version number is shown now.
- Every protocol tab (SSH, Reality, AmneziaWG, WireGuard, Hysteria 2, Snell, MTProto) now has the same five buttons per account, in the same order: ▦ QR code, 📋 copy link, ⬇ download file, ✎ edit, ✕ delete (plus 🔍 listen test where it existed). One shared QR/link window (`POST /api/qrtext` makes the QR of any text). Link = SSH subscription link, Reality / Hysteria 2 URI, Snell Surge line, MTProto `tg://` link, CK Client link for AmneziaWG / WireGuard (their QR holds the whole config, which is what those apps scan). SSH: the old 📋 "copy account details" moved into the ▦ window and ⬇ downloads the same text.

## v2.2.1
- Lower latency: Telemt (Telegram proxy) now connects straight to the Telegram data centres (`use_middle_proxy = false`; the middle-end relays are an extra hop), and a running install is migrated once at panel start. Xray no longer sniffs the first bytes of every new connection (routing is by user only). The proxies (Xray, Snell, stunnel, Hysteria 2, Telemt) run with `Nice=-5` like Dropbear and UDPGW, and the panel with `Nice=10`, so its background loops cannot delay packets on a one-core VPS. Sysctl defaults: `tcp_notsent_lowat=131072`, `tcp_fastopen=3`, UDP buffers `rmem_max`/`wmem_max` 16 MB (applied by the installer).
- WireGuard tab: the kernel-support probe (creates and deletes a test interface) runs at most once a minute instead of on every refresh.
- Not measured on a real server: these are the causes found by reading the code.

## v2.2.0
- New **Hysteria 2** tab and protocol (QUIC over UDP): install from the official apernet/hysteria release (SHA-256 checked against its hashes.txt when readable), self-signed certificate whose SHA-256 pin is in the account link, one user:password per account, volume counted from Hysteria's own traffic API, expiry, In = server 2, `hy2://` link, Clash/Mihomo and text downloads, ▦ shows link + QR code with copy, a checkbox in the create-account tab, backup and restore. Service `sshplus-hy2`. Not supported: Out = server 2 (one process cannot route per user) and CK Client (it does not know the protocol). Not tested against a real client or server yet.
- UDP port checks are one function now (AmneziaWG, WireGuard, Hysteria 2, Snell, UDPGW and other listeners); this also fixes re-enabling WireGuard on its own saved port after turning it off.

## v2.1.0
- WireGuard tab: ▦ shows a QR code of the account config (scan it in the WireGuard app); 🔗 shows the CK Client link in a box with a copy button.
- New **WireGuard** tab and protocol (plain WireGuard for end users, next to AmneziaWG): one key and one address per account, volume / expiry / In-Out (server 2) like the other protocols, `.conf` / text / JSON downloads, CK Client link (one account per link, like AmneziaWG), a "WireGuard" checkbox in the create-account tab, backup and restore. Own interface `ckwg0`, subnet `10.78.0.0/24`, service `sshplus-wgu`; installed from the system package `wireguard-tools` (no PPA, no DKMS). It is separate from the WireGuard *tunnel* between the two servers. Plain WireGuard has no obfuscation and is reported to be easy for censorship systems to detect: AmneziaWG is the better choice for users inside Iran.
- The tunnel's peer list is now written by one function for AmneziaWG and WireGuard accounts together (two writers would erase each other's lines). UDP ports are checked across AmneziaWG, WireGuard, the tunnel's WireGuard, Snell and UDPGW in both directions.

## v2.0.0
- Create-account tab: protocol checkboxes (SSH, Reality, AmneziaWG, Snell, MTProto). One click creates the account in every ticked protocol under the same name; failures are listed per protocol.
- Snell: the key choice now defaults to "Automatic": a new key is made and linked to the account, so no key has to be created first (you can still pick a free key).
- AmneziaWG tab: new 🔗 button per account gives a CK Client link (serves the account's .conf, so CK Client imports it as one AmneziaWG profile) next to the config download.
- CK Client link tab: AmneziaWG accounts can be ticked too; each gets its own link (CK Client imports an AmneziaWG config as a single profile).
- SSH connection type: new option "Normal + TLS + Game" (direct only): one account that works on the plain ports, the TLS ports and the game Dropbear port (new login shell `sshplus-shell-a`, listed in the plain, TLS and game instances' shells files).
- Installer: the panel's files now live in /etc/CK.VPN (panel/ = code, data/ = settings, accounts, keys). /opt/sshplus-panel and /etc/SSHPlus stay as symlinks, and an older install is moved there automatically on re-run. Programs/login shells in /usr/local/bin and systemd units stay where they are.
- Installer: no automatic kernel upgrade or reboot (removed again: an interrupted upgrade left dpkg half-configured on a test server and every panel install job failed with \"dpkg was interrupted\"). Upgrade the kernel by hand when AmneziaWG 3.1 needs it (steps are in the AmneziaWG tab). The installer now repairs a half-finished dpkg first (`dpkg --configure -a`) and lets apt wait up to 5 minutes for another apt process.
- Installer self-check: before the panel is installed every program the VPN features use (iproute2, iptables, conntrack, unzip, tcpdump, wireguard-tools, python modules, ...) is looked up and whatever is missing is installed automatically; kernel needs (TUN, conntrack, WireGuard) are checked and warned about.
- Cleanup: removed the unreferenced design mockups (`ck-client/mockups`), dead code (`snell_bin_for`, `SNELL_USED`, `AWG_RULE_PRIO`) and two unused test variables; added `docs/ARCHITECTURE.md` (structure and behaviour map).
- Create-account form tidied: four numbered sections (protocols as pill toggles, account details, route and connection, quota and validity), consistent field widths.
- Telemt config now lives in /etc/CK.VPN/telemt (/etc/telemt is a symlink) and users.db in /etc/CK.VPN/data (/root/users.db is a symlink); older installs are moved automatically (installer, and the panel itself on start). Backups made before this still restore.
- Bulk account creation card uses the same three-section layout (naming, route and connection, quota and validity).
- Second cleanup pass: removed one unused JS function and 10 unused translation entries; installer `cd` calls now fail loudly. Verified: pyflakes, shellcheck (only two harmless notes left), `bash -n` on every script, UI ids/handlers, `go vet` for ck-client, 205 unit tests.
- AmneziaWG tab: new button "Install kernel 6.7+" (Ubuntu HWE kernel + headers, with `dpkg --configure -a` first). It never restarts the server: restart it yourself, then install AmneziaWG. Hidden once the running kernel is 6.7+; refused in containers and on non-Ubuntu systems.
- Includes 1.9.29 (MTProto tab) and 1.9.30 (tab order, CK Client link tab).

## v1.9.30
- Panel tabs reordered: Create account, SSH, Reality, AmneziaWG, Snell, MTProto, TLS & domain, Tunnel, Stats, Settings, CK Client. Create/bulk-create moved to their own first tab.
- New tab "CK Client link": pick SSH, Reality and Snell accounts and get one subscription link (`/s/<token>`) that CK Client imports in one go. AmneziaWG and MTProto cannot be bundled (the client takes AWG only as a single .conf).

## v1.9.29 — Telegram MTProto proxy tab (Telemt)
- New tab **✈️ MTProto**: install Telemt, enable it (free port + cover domain chosen automatically), create accounts with **volume, expiry date and simultaneous-IP limit** (new-user form: type *Telegram MTProto*, or the tab's edit dialog). Fake-TLS only; no SOCKS5 / web proxy.
- One secret per account; Telemt enforces the limits, the panel changes them live through Telemt's local control API. Link button per account, new-secret and reset-traffic options.
- Not run against a real Telemt here. No tunnel In / Out for it. Details: docs/MTPROTO.md.

## v1.9.28 — the tunnel (Out through server 2) for Snell, AmneziaWG and Reality
- **Every account type now has both choices: In and Out** (like SSH). **In = server 2**: the exit server forwards the account's port through the tunnel (Snell: TCP+UDP, Reality: TCP, AmneziaWG: UDP), the client files/links then carry the exit server's address; a ⚠ appears if server 2 could not take the port over (something there already listens). Removing the tunnel puts these accounts back on server 1.
- **Every account type now has the Out route**: when you create or edit a Snell, AmneziaWG or VLESS Reality account you choose **Out = server 1 (direct)** or **server 2 (through the tunnel)**; the same select as for SSH. The tables show an `Out↪S2` badge on tunnel accounts.
- How each one leaves: **Reality** — an Xray routing rule by account sends it to a second `freedom` outbound that carries `sockopt.mark=100` (the tunnel's policy-routing table); the unit gets `CAP_NET_ADMIN` for it. **AmneziaWG** — one `ip rule from <peer>/32 lookup 100` per tunnel peer (kept by the tunnel script from `/etc/SSHPlus/awg-tun.list`); traffic leaves through `tun99` with the existing MASQUERADE. **Snell** — the account's unit runs as the system user `sshplus-tun` (systemd drop-in) and the tunnel script marks only the connections *it opens* (conntrack NEW, mark kept on the connection); replies to its clients stay unmarked.
- **Fail-closed**: while the tunnel is not configured or its routing table is empty, tunnel Reality accounts are left out of the Xray config, tunnel AmneziaWG peers are removed from the interface, and Snell connections hit the table's `unreachable` default — none of them ever falls back to this server's own address. Creating a tunnel account without an installed tunnel is refused.
- Removing the tunnel converts these accounts to direct (like the SSH ones). Not run against a real tunnel in this build: check each protocol's exit IP once after the first account is created.

## v1.9.27 — volume counters every 5 seconds
- The volume counters of **Snell, AmneziaWG and Reality** are read every **5 s** (was 10 s; one constant, `USAGE_TICK`), and the Users tab and the three live tabs redraw every **5 s** (was 4 s; one constant, `LIVE_MS`). The SSH accounts' counters were already read every 3 s by the monitor loop and are only redrawn at the new 5 s rhythm.
- Cost per pass: Snell one `systemctl show` + one `ss`; AmneziaWG one `awg show dump`; Reality one `xray api statsquery` + one `ss` (+ a log read when a limit is set).

## v1.9.26 — live view of the connected addresses
- **Snell and Reality tables now list the connected client addresses** (not only the `n/limit` count); AmneziaWG already shows each account's endpoint and handshake age.
- **The Snell, AmneziaWG and Reality tabs refresh themselves every 4 s while they are open** (like the Users tab always did), only when the browser tab is visible. The light refresh updates tables and status and leaves the port / version / obfs / SNI fields alone, so a choice being made is not reset.

## v1.9.25 — review of the simultaneous-IP limits (SSH, Snell, Reality, AmneziaWG)
Checked together with a test that runs all of them against the same simulated connection table (one client address connected to three services at once).
### No interference found
- Every service acts only on its own port: SSH cuts Dropbear/sshd processes, Snell kills sockets of its account's port (`ss -K ... sport = :PORT`), Reality blocks `--dport <its port>` (iptables rule tagged `sshplus-rl`) — a client address that is on all three is limited per service, never across.
### Problems found and fixed
- **After a restart of the panel the cut address could be an old, working device** (Snell and Reality remember "first seen" only in memory, so every connected address looked new and the tie went to the text order of the address). The times are now kept in `/run` (`sshplus-ipseen-*.json`, gone at reboot, when every connection is new anyway) and read back at start.
- **Tie-break by text** (`198.51.100.10` < `198.51.100.9`): now numeric, IPv4 before IPv6.
- **Reality + IPv6**: an IPv6 address could be recorded as "blocked" although `iptables` (IPv4) cannot block it; Reality listens on IPv4 only, so these are skipped.
- **AmneziaWG**: the new-user form showed the "simultaneous IP" field for it although AmneziaWG has no IP limit (1 key = 1 device) and ignored the value: the field is now hidden for that type.
### Known limits (unchanged)
- Addresses behind one NAT count as one; an address that two Reality accounts used goes to the last one; Snell's `ss -K` and Reality's iptables rules were not run against the real services.

## v1.9.24 — Reality: simultaneous IP limit per account
### Added
- **"Simultaneous IPs (0 = unlimited)"** in the Reality account edit dialog (and from the new-user form): the panel reads Xray's access log (which account used which address) and the kernel's connection table (which addresses are connected) every 10 s; an account over its limit loses its **newest** extra addresses: sockets killed with `ss -K` and the address blocked for 5 minutes by an iptables rule tagged `sshplus-rl` (removed after the time, when Reality is turned off, and at panel start). The accounts table shows `connected/limit` and blocked addresses.
- Xray now writes its access log to `/var/log/sshplus-xray/access.log` (the unit got `LogsDirectory`; the file is cut at 32 MB). The first config rewrite after the update restarts Xray once.
### Limits
- Addresses behind one NAT count as one; an address used by two accounts goes to the last one; the log format and `ss -K` / iptables were not run against a real Xray (unit-tested with simulated output).

## v1.9.23 — Reality: copy the link
- A **📋 button** on every Reality account copies its `vless://` link; the link is also shown in a selectable box (clicking selects it, and the 📋 next to it copies again) for browsers that refuse clipboard access.

## v1.9.22 — VLESS Reality tab (Xray), automatic best config
### Added
- **Reality tab** (details in `docs/REALITY.md`): one-click install of the latest Xray-core from XTLS's GitHub with the SHA-256 compared against the published `.dgst`; **automatic best configuration** on enable: the first free TCP port of 443 / 8443 / 4443 / ..., the fastest camouflage site that answers **from the server itself** with TLS 1.3 + HTTP/2 (eight candidates tested in parallel, results shown, or type your own SNI), fresh X25519 keys, random short id, `xtls-rprx-vision`, fingerprint chrome.
- **Accounts** (new-user form type *VLESS Reality*): UUID each; volume, days, "no expiry", reset, new UUID; bytes from Xray's stats API every 10 s; over-limit accounts are left out of the config (Xray restarted). Downloads: `vless://` link (copied) + **QR**, Clash/Mihomo YAML, Xray client config, details. **🔍 test** that reads the account's own counter (Reality hides failures from the network).
- Backup includes the Reality state; Snell/AmneziaWG keep off the Reality port, and Reality keeps off Dropbear/TLS/Snell ports.
### Limits
- No device limit (a UUID can be shared); a change of the allowed accounts restarts Xray.
### Not verified
- Xray was not run here; the install, a real start and a real client connection are untested. Key names/formats of the checked parts come from the Xray-core source (`x25519`, `statsquery`, `rmu`); the rest of the config schema and the link/YAML formats are from memory of the stable, widely used forms.

## v1.9.21 — AmneziaWG prerequisite: kernel version and install commands in full
- The prerequisite box in the AmneziaWG tab (and `docs/AMNEZIAWG.md`) now gives the **kernel version needed (6.7+)**, how to read the current one (`uname -r`, with an example), which kernel each Ubuntu release usually offers (22.04 HWE: 6.8, 24.04: 6.8, 20.04: stays at 5.15; from memory, with the `apt-cache policy` check before installing), the ordered **install commands** (check, install kernel + headers, DKMS check that must show the module for the new kernel, reboot, post-boot check), and the warning that the panel never restarts the server.

## v1.9.20 — AmneziaWG: kernel prerequisite stated up front
- The AmneziaWG tab now opens with a highlighted **prerequisite box**: the 3.1 profile needs kernel 6.7 or newer, how to check it, the manual upgrade commands for Ubuntu 22.04 (kernel + headers, DKMS check, reboot), the warning that the restart cuts every service for 1-3 minutes and needs host-console access, and that the panel never restarts the server itself. Same text at the top of `docs/AMNEZIAWG.md`.

## v1.9.19 — AmneziaWG 3.1 tab (accounts with volume and expiry)
### Added
- **AmneziaWG tab** next to Snell (details in `docs/AMNEZIAWG.md`): one-click install from `ppa:amnezia/ppa`, enable on a random UDP port, **profile 3.1** (header protection key, `H1`-`H4` = 1-4, `S3`/`S4` from 12, `ContentPaddingAddition 32-128`) or **2.0** (random non-overlapping `H` ranges) for older clients; the 3.1 profile is refused on kernels older than 6.7.
- **Accounts** (the new-user form has the type *AmneziaWG*): one WireGuard peer each with its own key and address; volume (GB), days, "no expiry", reset usage, new key; counted from `awg show awg0 dump` every 10 s; an account over its volume or date is removed from the interface and the config file and comes back after a renewal. 1 key = 1 device.
- Downloads (`.conf`, plain details, JSON), edit dialog, delete, and a **🔍 connection test** that reads the peer's state during 10 s and names the likely cause (nothing arrived / S-H-key mismatch / no handshake / over limit).
- AmneziaWG state is in the encrypted backup; Snell keys cannot take the AmneziaWG UDP port (Snell v5 listens on UDP too) and the other way round.
### Security of the interface
- VPN clients cannot reach each other and cannot open new connections to the server itself (panel, SSH): only the internet through it.
### Not verified
- No real AmneziaWG module or `amneziawg-go` was run (building third-party code was not possible in the build sandbox); key names and formats were checked in the official `amneziawg-tools` source, the 3.1 profile values come from a third-party installer's documentation. Client apps must support the chosen profile.

## v1.9.18 — documentation: tls on v4/v5 closed as a server limitation
- Tested the idea that Surge's v5 server needs an `obfs-host` line for tls: the server starts with it, nothing changes, the reference client still cannot connect. `docs/SNELL-PROTOCOL.md` now lists the field results of every obfs/version combination; the panel keeps refusing v4/v5 + tls (use http, off, or v3 for tls).

## v1.9.17 — obfs tls is refused for Snell v4/v5
### Field result (Clash Verge Rev / mihomo, against Surge's official servers)
- v3 + tls: works. v5 + **http**: works. v4 + **tls** and v5 + **tls**: fail (no connection) even with the reference client; v4/v5 with obfs off work. So tls obfuscation does not work with Surge's v4/v5 servers in practice (empirical; I did not find it documented, and the Surge notes could not be read here).
### Changed
- Creating a v4 or v5 key with **obfs tls is refused** (API and form, with the reason); http and off are accepted, v3 keeps tls. The key form shows the warning as soon as v4/v5 + tls is chosen. Keys created earlier (e.g. test2: v5 + tls) are not touched, they keep failing until recreated with http or off.

## v1.9.16 — field result with the reference client, obfs warning
### Field result (Clash Verge Rev / mihomo, the reference client)
- Accounts test1 (v3 tls), test4 (v5 off), test5 (v4 off) and the others connected through the panel's keys and files; only test2 (**v5 + obfs tls**) did not. So the panel, the keys, the PSKs and Surge's v4.1.1 / v5.0.1 servers work, **CK Client's v4/v5 path is the one that stalls** (it did so with obfs off too, against the same servers), and v4/v5 with obfs tls fails even in mihomo (one data point: cause unknown, server or client).
### Added
- Key form: a warning when a v4/v5 key is created with obfs on (see above). v3 with obfs is the verified combination; v4/v5 should use obfs off for now.

## v1.9.15 — Snell v6 (official server 6.0.0)
### Added
- **Snell v6 is installable**: default release `v6.0.0` (official download `dl.nssurge.com/snell/snell-server-v6.0.0-linux-{amd64,aarch64,i386}`; i386 is not wired in the panel's CPU map), included in "install all versions". A key of version 6 can carry the server `mode`: `default` or `unshaped` (`unsafe-raw`, which sends plaintext, is not offered); it is written to the server config (`mode = ...`, only when not default), to the Clash YAML (`mode:`), JSON and the details file, and shown in the key list. v6 keys stay without obfs; for v6 the old `ipv6 = false` line is left out of the config (not verified whether v6 still reads it).
- Release facts used (from third-party pages quoting Surge's notes; the Surge page was not reachable here): v6.0.0 accepts **v6 clients only**, QUIC proxy mode is removed, the Surge blog still calls v6 beta. Details and sources in `docs/SNELL-PROTOCOL.md`.
### How to test v6
- Make a key `v6`, mode `default`, create an account on it, download the Clash file and open it in a **mihomo-based** client (Clash Verge Rev): mihomo implements v6, CK Client does not (it speaks v1-v5). Surge/Loon lines are not generated with a v6 mode (their syntax for it is unknown to me).

## v1.9.14 — PSK fingerprint (find stale client profiles)
### Added
- **`fp xxxxxxxx` next to every Snell account, key and in the 🔍 result**: the first 8 hex digits of sha256(PSK), the same value the CK Client prints in its log (`printf %s "$PSK" | sha256sum | cut -c1-8`). Equal fingerprints mean client and server hold the same PSK; different ones mean the client profile is stale (the key was recreated). Unit-tested against a known value.
### Field note
- In the last screenshots the client log for the failing profile showed a PSK fingerprint and a port that differ from the panel's current key (the keys had been recreated since the profile was imported). A stale profile alone explains "Decryption failed" for that profile; the earlier v4 failure on the then-current key is not explained by it. For the obfs-off v5 account the panel saw the client connect and send nothing at all: a client that waits for the server before sending its first bytes would look exactly like that (hypothesis for the client's author: Snell servers never speak first).

## v1.9.13 — CK Client sources restored, official-server log recognised
### Fixed
- **The `ck-client/` directory (Windows, Android and iOS sources of CK Client, 81 files) and its README / `.gitignore` lines had been deleted from `main` by the v1.8.9 merge (#29).** The cause was my release routine: after each squash merge the working branch was merged into `main`'s history with `-s ours`, which keeps the branch's files and silently drops whatever `main` gained from other work (here the CK Client added by #27). All of it is restored byte for byte from the commit before the deletion. From now on the branch is restarted from `main` after every merge instead. Nothing else was lost (checked: no other file was deleted by any of the merges).
### Changed
- The 🔍 connection test now recognises the official Snell v4/v5 server's `Decryption failed, from: <ip>` log line (besides open-snell's `message authentication failed`) and explains it: the connection arrived and was read but could not be decrypted — wrong PSK, or a client cipher layer that does not match the server's version.
### Field evidence (v4/v5 official server)
- The panel's own test showed the server log `Decryption failed` for every attempt of the v4 and v5 accounts (client 617-763 bytes with TLS obfs, server FIN) while the v3 account on the same client works. The PSK path in the panel is the same for all versions, so the v4/v5 failure points at the client's v4 implementation (CK Client; the older Clash too), not at the panel's keys. Not proven: the CK Client build that has Snell is not in this repository.

## v1.9.12 — Snell protocol differences (from the open source clients) applied to the panel
Sources read: open-snell (server v1-v3) and mihomo `transport/snell` (interoperates with Surge's servers); the full table is in `docs/SNELL-PROTOCOL.md`.
### Findings
- v1 = ChaCha20-Poly1305, v2/v3 = AES-128-GCM (all Argon2id-derived keys); v4 has its own record layer whose first flight carries 256-511 random padding bytes; **v5 is v4 on the wire** (mihomo maps 5 to 4); v6 has traffic shaping instead of simple-obfs, a 12-255 byte PSK and a per-user ClientID; UDP exists from v3.
### Changed
- Clash / Stash YAML now says `version: 4` for a v5 key (older cores reject 5); Surge / Loon keep 5.
- **v6 keys cannot have obfs** (form, API, server config and all downloads); the version dropdown switches the obfs select off for v6.
- The plain-details file states UDP support per version.
- The 🔍 test compares the client's generation (judged from the size of its first flight, obfs off only) with the key's version and warns on a mismatch. In the field capture (456 bytes from the client, nothing back) the client was speaking v4+.
### Not verified
- Surge's own server could not be run here; "v5 server accepts a v4 client" rests on mihomo's v5 == v4.

## v1.9.11 — Snell review: lost updates, backup, load
### Fixed
- **Lost updates**: the 10-second Snell monitor read all accounts, worked for a while and then saved the whole list, so an edit, a renewal or a delete made in that moment could be overwritten (a deleted account could come back, a renewed one run out again). The loop now only adds the counted bytes to a freshly read file under a lock, and every Snell write (accounts, keys, shared server) takes the same lock. Unit-tested with an edit and a delete landing in the middle of a pass.
- **Backup / restore ignored Snell**: `snell.json` (keys, accounts, volume used, shared-server settings) was not in the encrypted backup. It is now; after a restore the monitor rewrites each account's config and starts the services (the server binaries themselves are installed again from the Snell tab).
- **Load**: every pass and every page load ran 2-3 commands per account. A pass is now one `systemctl show` for all accounts and one `ss` for all ports; the page load uses one `ss`.

## v1.9.10 — install every Snell version side by side
### Added
- **"All (v1-v5 side by side)"** in the Snell install selector: installs v5.0.1 (the default server), v4.1.1 and open-snell v3.0.1 (it serves v1, v2 and v3) one after the other; a failing download does not stop the others and every step is listed. A row of ✅/▫️ marks shows which versions have a server binary of their own (v1-v3 share one). Every key then runs the server of its own version next to the others. v6 is left out of "all" because its release has to be typed in.
- Run for real in the build sandbox: the open-snell v3.0.1 download, unpack and install worked; the Surge download failed there only because that host is blocked in the sandbox, and the run went on as designed.

## v1.9.9 — warning when a key's Snell version has no binary of its own
### Added
- The key list shows ⚠️ when the binary of the key's version is not installed: the account then runs on the default server (v5) instead of a server of its own version (v1-v3 need the open-snell install, v4 needs the v4 install). Field report that led to it: v3 (open-snell) worked completely with Clash/CK Client, a v4 account on the official server was closed by the server ("PSK, obfs or version does not match") — the panel's PSK path is the same for both, so the v4 failure points to the version/binary pairing or the client's v4 handshake, not to the panel's configuration.

## v1.9.8 — Snell ports can no longer collide
### Fixed
- The shared Snell server, the keys and the accounts each run as their own process on their own port, so they did not interfere while running, but the port checks were one-sided: the shared server could be switched onto a port a key already uses, and the SSH/Dropbear/TLS port settings did not know the Snell ports (a stopped account that is over quota keeps its port reserved). All Snell ports (shared server while enabled, keys, accounts) are now reserved against each other, against SSH/Dropbear/game/TLS port changes and against UDPGW. Unit-tested.

## v1.9.7 — Snell v1-v3 with open-snell (tested with a real client) and PSK diagnosis
### Added
- **Snell v1, v2 and v3 now work through [open-snell](https://github.com/icpz/open-snell)** (GPLv3, downloaded from its release page at install time; default release `v3.0.1`; one `snell-server-v3` binary serves v1, v2 and v3 clients; only the amd64 asset name is known, other CPUs are refused). The account wrapper picks it for keys of version 1-3; v4/v5 keep using Surge's official server (v5.0.1 / v4.1.1).
- **The 🔍 connection test now reads the account's server log**: open-snell prints `message authentication failed` when the client's PSK (or obfs) is wrong, and the panel reports that as the verdict "PSK / obfs differs (not the version)". Surge's official server prints nothing, so for v4/v5 only the packet verdict is available.
### Verified here (real binaries)
- open-snell `v3.0.1` server + a real Snell client built from the same source: an account made by the panel code (key with tls obfs, version 2, started through `sshplus-snell-run`) carried an HTTP request (200); a client with a wrong PSK was rejected and the server logged the authentication failure.
### Not verified
- Surge's official v4/v5 server could not be downloaded in the build sandbox, so nothing about it was run here; mihomo's docs say v5 servers accept v4 clients, and the old working profile of the admin was a v3 server on the same IP. Clash/Mihomo Windows cores that only speak up to v3 are the likely reason for v4/v5 timeouts (hypothesis).

## v1.9.6 — Snell versions 1-6 and a data-loss fix
### Fixed
- **Pressing Install, Enable/Disable or "new key (PSK)" of the shared Snell server rewrote `snell.json` and deleted every Snell key and account** (since v1.9.1). The shared-server settings are now merged into the file; a regression test covers it. If accounts disappeared from the Snell tab after one of those buttons, the services `sshplus-snell@<name>` may still be running (`systemctl list-units 'sshplus-snell@*'`): recreate the account with the same name on a new key.
### Added
- **Snell versions 1 to 6** in the install selector, the key form and the download selector. One `snell-server` binary per version (`/usr/local/bin/snell-server-v<N>`); an account runs the binary of its key's version through `sshplus-snell-run` (falls back to the default binary). Releases known to the panel: **v5.0.1 and v4.1.1** (the Surge release notes list v5.0.1 as the newest). For any other version the exact release must be typed in (e.g. `v3.0.1`): I found no official notes for v1-v3, and v6 appears only as a beta in third-party docs, so no download URL is guessed for them.
### Not verified
- Whether a given release exists at `dl.nssurge.com`, and whether a v5 server accepts v1-v3 clients (mihomo's docs say v5 servers accept v4 clients).

## v1.9.5 — Snell connection test (what happens on the wire)
### Added
- **🔍 button on every Snell account**: listens for 10 s on that account's port with a packet socket (headers only, no payload is read) while you press Connect in the client, and shows per client connection: SYN seen, bytes/packets the client sent, bytes/packets the server sent back, server FIN/RST, with a plain verdict: *nothing arrived* (client did not connect or something blocks the path), *TCP but no data*, *client sent data but the server stayed silent* (PSK / obfs / protocol version mismatch is the usual reason: Snell drops silently), or *the server answered*. The verdict is an interpretation, not proof. Frame parsing and the verdict are unit-tested with built packets; not run against a real Snell client.

## v1.9.4 — Snell file formats and a client-version switch
### Added
- **Snell downloads in 7 formats** (Snell tab: choose format and version, then ⬇ on the account): Clash / Mihomo `.yaml`, Stash `.yaml` (same YAML), Surge `.conf` (also read by Shadowrocket), Loon, Surge line `.txt`, plain details `.txt` (host, port, PSK, version, obfs) and JSON.
- **"version" selector for the downloaded file** (key's version, or 3 / 4 / 5): to test a client that speaks an older Snell protocol against the same server without changing the key.
### Not verified (read this)
- The Loon line and the Shadowrocket route (it is told to read the Surge-style `.conf`) are written from memory, not from the clients' documentation. **Quantumult X is left out on purpose**: I do not know it to support Snell, and a made-up format would only fail silently. No `snell://` link either, for the same reason.
- Clash/Mihomo and Stash support for Snell v4/v5 depends on the core version.

## v1.9.3 — Snell account editor and Clash file
### Added
- **Snell account editor** (replaces the three prompts): one dialog with the key (move the account to another free key: new port and PSK, the old key returns to the pool), volume, simultaneous IPs, renewal in days, "no expiry" and "reset used traffic".
- **Download a Clash/Mihomo profile** per account ("⬇ YAML" in the Snell tab): `proxies` (type snell, server, port, psk, `obfs-opts` when obfs is on, version) + `proxy-groups` + `rules`, the same layout as the profiles people already use for Snell. The "Line" button keeps the Surge-style line.
### Not verified
- Clash/Mihomo support for Snell **v4/v5** depends on the core version (older cores speak v1-v3 only); the file carries the key's version number as is. Not tested with a real Clash core or `snell-server`. CK Client still timed out against v5.0.1 in the field (the panel and server side were checked: listening port and config are right), so that is a client-side question.

## v1.9.2 — Snell keys, and a type choice in the new-user form
### Added
- **Snell tab > Keys**: create any number of keys (each its own port, PSK, obfs and version; several at once, port optional). A key serves **one** account: Snell has no users, so the key's own process is what carries that account's volume, expiry and device limit. A key can be deleted while it is free; deleting an account returns its key to the pool.
- **New-user form**: first choose the account type **SSH or Snell**; for Snell the SSH-only fields are hidden and a list of free keys appears. The account is created on the chosen key (volume, days and IP limit from the form).
- Accounts made in v1.9.1 keep working unchanged (they own their port); an account created without a key still gets a fresh key automatically (API).
### Not verified
- Same as v1.9.0/1.9.1: not run against the real `snell-server` and a client. Several accounts cannot share one key by design (their traffic could not be told apart).

## v1.9.1 — Snell accounts (volume, expiry, device limit)
### Added
- **New-user form: connection type "Snell"** creates a Snell account with its own port (21000-21999) and its own PSK, the volume (GB), days and simultaneous-IP fields of the form apply. Snell has no accounts of its own, so each account is a separate `snell-server` process (`sshplus-snell@<name>`, unprivileged, systemd IP accounting on): the panel counts its bytes every 10 s, **stops the process when the volume is used up or the date passes**, starts it again after a renewal/reset, and keeps the newest over-limit client addresses out (`ss -K`; the panel says so when the kernel cannot kill sockets selectively). The Snell tab lists the accounts (used / volume, expiry, IPs / limit), shows each client line, and edits (volume, limit, renew, reset usage) or deletes them. The shared single-PSK server of v1.9.0 stays as it was.
### Not verified
- Not run against the real `snell-server` and a real client; unit-tested: creation/edit/delete, ports, quota and expiry logic, byte counting across process restarts, device-limit ordering. The device limit needs a kernel with socket destroy (`ss -K`); the quota counts every byte of the process (both directions, including the client's overhead).

## v1.9.0 — Snell (opt-in)
### Added
- **Snell tab**: Surge's proxy protocol as a separate service next to the SSH ones (Game Profile and game accounts stay). "Install" downloads `snell-server` from Surge's own server (it is closed source and is not shipped here), "Enable" starts it as an unprivileged systemd service on a TCP port (>= 1024, default 20443, obfs off/http/tls, v5 or v4) and opens the port in ufw/firewalld (TCP+UDP; the provider's own firewall is up to the admin). The panel shows a ready-to-paste Surge-style client line and can make a new PSK. Nothing is installed or opened until the buttons are pressed; SSH, Dropbear and UDPGW are untouched.
### Limits (read this)
- One shared PSK for everybody: no per-user account, quota, expiry or device limit like the SSH accounts have. Clients: Surge, Shadowrocket, Stash, Loon; the Amnezia app and HTTP-Injector-style apps cannot use it.
- Not tested against the real `snell-server` (the build sandbox cannot reach Surge's download server): the download URL pattern (`dl.nssurge.com/snell/snell-server-<v5.0.1|v4.1.1>-linux-<amd64|aarch64>.zip`), the release numbers, the config keys (`listen`, `psk`, `ipv6`, `obfs`), the `-c` flag and the client line come from community install scripts, not from Surge's documentation. Config/PSK/port rules are unit-tested. If the download or start fails the panel shows the exact error; whether Snell relays UDP (games) depends on the version and the client and is not verified.

## v1.8.10 — Connection limit: a reconnect is no longer cut
### Fixed
- Since v1.8.1 an account over its device limit lost the **newest** IP. When a phone switches Wi-Fi <-> mobile data (or its IP changes) the old connection is dead but still open for a while, so the client's fresh reconnect was the one cut, again and again, and the client showed connection errors. Now a device whose connections have been silent for more than 45 s (`lastrcv` from `ss -ti`; Dropbear keepalive is 30 s) is cut first; if every device is alive the older device still stays and the newer one goes. Unit-tested (dead old connection, both alive, both silent).

## v1.8.9 — UDP capture without conntrack
### Added
- **"Record 8 s of UDP traffic"** (Network monitor): the live UDP flow table of v1.8.8 needs the kernel's connection tracking, which many servers do not load (no NAT, so `/proc/net/nf_conntrack` does not exist) and the table then stayed empty. The new button records the UDP packets that cross the server for 8 seconds with a plain packet socket (no extra package, headers only, never the content) and counts, per far end, packets out and packets back, so "the game server does not answer" is a visible `0 back`; DNS is counted separately (DNS with no answer is called out). When the connection-tracking table is missing the page now says so and points to the button. Checked in the lab with the real badvpn-udpgw: an answering destination (6 out / 6 back) and a silent one (4 out / 0 back) are told apart; frame parsing is unit-tested for Ethernet and tunnel-style (raw IP) interfaces, fragments, TCP and forwarded packets.

## v1.8.8 — Live UDP flows (why does the game show no ping?)
### Added
- **Network monitor: "Outgoing UDP flows (UDPGW, live)".** Reads the kernel's connection table (`/proc/net/nf_conntrack`) and lists the UDP flows that leave this server (DNS, NTP and local/multicast traffic are left out) with, for each, whether the far end **answers** or the flow is `[UNREPLIED]`; refreshed every 3 s while the History tab is open. While a game is started it shows whether the game sends UDP through UDPGW at all, and whether the game servers reply: *no flows* = nothing reaches UDPGW (UDPGW off in the client, or the game measures ping with ICMP, which cannot pass through SSH or UDPGW); *flows without reply* = packets leave and nothing comes back (blocked UDP port, wrong exit, game server refusing). Checked in the lab with the real badvpn-udpgw: an answering and a silent destination are told apart.

## v1.8.7 — UDPGW: games could not enter the lobby
### Fixed
- **A UDP datagram larger than the UDPGW "UDP MTU" (default 1200) reset the whole UDPGW session**, not only that packet: every UDP flow of the client died with it. Games send datagrams up to about 1472 bytes, so matchmaking (TCP/HTTPS) worked and the game then failed to enter the lobby (UDP). Measured in the lab with the real badvpn-udpgw: with 1200, a 1220-byte datagram gives "connection reset"; with 1500, sizes up to 1500 are answered (also with 4096 and 9000). The default is now **1500** (new installs and the start script), the panel accepts 576 to 9000 (it was limited to 1500), and the installer raises an existing configuration that still has exactly the old default of 1200 (other values are left alone). The Server settings page explains the setting. After updating, the UDPGW services restart with the new value.

## v1.8.6 — Transfer test page
### Added
- **`/net` — a transfer test that runs in the browser.** It downloads random data of growing size (2 KB to 256 KB) from the same address, each on a new connection, and shows the largest transfer that arrived complete and where the first one is cut. Opened on the address that fails (e.g. a domain name) and on the one that works (the IP) it measures a network path that cuts connections, which the panel itself cannot see. Public (no login, still subject to the optional IP allowlist), rate limited to 120 requests per minute and address, the page is under 6 KB and the data is random so a middlebox cannot compress it away.

## v1.8.5 — The panel page survives a network that cuts long transfers
### Fixed
- **"Uncaught ReferenceError: login is not defined" on one address only.** The page (137 KB) shows its markup first and its script after the first 46 KB. On a network path that cuts the connection to a given address after a few KB (seen with a domain name while the IP worked), the layout and the login box appeared but the script never arrived, so *Login* did nothing and the console only said `login is not defined`. Two changes: the page is now sent **gzip-compressed (137 KB to 40 KB)** when the browser accepts it (content is byte-identical after decoding), and a tiny stub at the very start of the page makes *Login* say "the page was only partly loaded (the connection to this address was cut): try the IP address or another network" instead of failing silently. Checked in a real browser with the page cut after 40 KB and after 70 KB.

## v1.8.4 — Login box shows what is happening
### Fixed
- If the login request got **no answer at all** (a network path that swallows the request, seen with a domain name while the IP worked), the page just sat there: the pop-up message could not appear because nothing ever failed. The login button now shows "…" and is disabled while waiting, a request without an answer ends after 15 s, and every outcome (wrong password, cannot reach the panel, no answer in 15 s, invalid/HTML answer, locked for 5 minutes, address not allowed) is written **inside the login box**, not only in a pop-up that a browser or extension can suppress. Checked in a real browser for all five failure types.

## v1.8.3 — Login page: no more silent failures
### Fixed
- **The login page could stay on screen doing nothing, with no message.** Three failures were swallowed silently (reproduced in a real browser): the browser refusing `localStorage` (private mode, site data blocked for that address, some in-app browsers) broke the script at start-up and again right after a successful login; a cut connection or reset on the login request; and a non-JSON answer (an HTML page from a proxy, firewall, Cloudflare or an ISP). Each address (the IP and a domain name) is a separate browser origin with its own storage, so a problem could show up with one and not the other. The token is now kept in memory when storage is blocked (the session works, it just is not remembered), and every failure shows what happened: cannot reach the panel (network / filtering / DNS), HTTP status and "a proxy or firewall is probably in the way", or "your address is not in the allowed list". The server side was checked with a domain name (SNI + Host header): login works exactly as with the IP.

## v1.8.2 — Certificate flow fixes
### Fixed
- **Renewing or re-issuing the certificate from the panel restarted the panel in the middle of the job.** certbot's deploy hook called `systemctl restart sshplus-panel`, so the running renew job died with it: the page lost its connection, the session token was gone (signed out), the job state vanished and success was never shown, although the certificate had been renewed. The hook now only asks the running panel to reload its certificate (flag file `/etc/SSHPlus/cert.reload`, picked up within 3 s, the HTTPS context is swapped in place); nothing is restarted. Checked in the lab with a certbot stand-in that runs the deploy hook like the real one: the job finishes with all 3 steps, the token stays valid and the new certificate is served.
- **A leftover `-staging` certificate could overwrite the real one.** After trying the staging CA and then switching it off, both certbot lineages existed; at the next automatic renewal of the staging lineage the hook installed the untrusted staging certificate over the production one (clients saw certificate errors every ~60 days). The panel now records which lineage is installed and only that one may replace the certificate (also used by the "Renew certificate" button, which no longer depends on the staging checkbox being unchanged).
- Before asking Let's Encrypt, the panel checks the domain's **AAAA (IPv6) record**: Let's Encrypt tries IPv6 first, so an AAAA record that is not this server made the request fail with an unclear certbot error; it now stops with a clear message.
- An e-mail address can no longer start with `-` (it would have been read as a certbot option).

## v1.8.1 — Connection limit fixed: extra IPs are cut, working ones stay
### Fixed
- **A connection over the limit disrupted the user's working connections.** The monitor cut the *oldest* sessions when an account had more sessions than its limit, so one extra connection killed the connection that was in use (and clients that reconnect kept cycling). Now the limit counts **concurrent IPs** (devices): several connections from the same IP count once, the IPs that were connected first keep working untouched, and every session of the newer IPs is cut. Order is by process start time, not pid. Sessions whose client address is unknown (entry via server 2 shows the tunnel peer, OpenSSH sessions without a visible peer) still count one by one.
- **Connected IPs are shown for every session** (Dropbear, TLS, OpenSSH) from the kernel's socket table (`ss -tnp`) with the auth log as a fallback, so they appear immediately; the Users table shows `devices / limit`, the connection count, each IP with its number of connections and, in red, the IPs that were just cut (kept for 5 minutes). New Dropbear sessions are attributed to their account within 3 s instead of up to 15 s.
- The field is now labelled "Concurrent IPs". Dropbear cannot refuse a login at authentication time, so an extra IP may connect for up to ~3 s (the monitor interval) before it is cut. A user who switches network (Wi-Fi to mobile data) keeps the old connection until it times out and may be turned away meanwhile: give such accounts a limit of 2.

## v1.8.0 — Gaming: stable ping, game accounts, network monitor, hardening
### Added
- **Game Profile** (Settings): one switch applies `net.core.default_qdisc=fq`, `tcp_congestion_control=bbr`, `tcp_notsent_lowat=16384`, `tcp_slow_start_after_idle=0` and replaces the root qdisc of the WAN interface with `fq` (the sysctl only affects qdiscs created later). The previous runtime values are saved and restored exactly when it is switched off. Keys the kernel does not have and a missing BBR/`fq` are reported, never claimed; the BBR toggle is locked while the profile is on. The live state (current value vs. target, qdisc) is shown. Saved in `/etc/sysctl.d/99-sshplus-game.conf` (and `tcp_bbr` is loaded at boot).
- **OpenSSH tuning** (separate, explicit button; reloads sshd once): `Compression no`, `UseDNS no` (both can only be global in sshd, so they also apply to other SSH ports such as a main one), `IPQoS lowdelay` limited to the panel's own SSH ports with `Match LocalPort` (verified: a different port keeps its defaults), and optionally only the light ciphers `chacha20-poly1305` + `aes128-gcm` (global, may break old clients). Dropbear has no such settings (it has no `aes128-gcm` and no runtime cipher option).
- UDPGW settings: **send buffer** (`--client-socket-sndbuf`, 0..16 MB, 0 = system default) next to MTU / max clients / max connections per client.
- **Game accounts** (new connection type *Game*): own Dropbear instance (`sshplus-dropbear-g`, ports.json `gdb`, up to 2 ports, default one free port) with its own `/etc/shells` file, direct accounts only. Wired into every place that knows the account shells/ports: shell matrix and restore, installer (`ALLSH`, shells file, unit, firewall), session detection (journal unit list, so quota and kick work on the game port), watchdog and status, port conflict checks (Dropbear, tunnel, TLS, UDPGW), entry through server 2, subscription links (game port only), templates and bulk creation. The UI blocks "game + exit server 2", suggests a concurrent-user limit of 2 and explains that a separate port helps only if the client uses a separate SSH connection for game traffic.
- **Network monitor** (History tab): status of OpenSSH, Dropbear, game Dropbear and UDPGW plus online users; optional ping from this server to up to 3 targets (10 packets per minute; mean RTT, jitter = mean absolute difference of consecutive replies, loss, max) with 12 h charts; and a table of connected sessions with RTT and retransmits taken from this server's own TCP stack (`ss -ti`), which includes the client's mobile network, so it tells "the server" apart from "the path to the client". Targets are validated (IP or host name, never an option), history is bounded (720 samples per target); monitoring is off until switched on. All panel services already restart automatically (`Restart=always`); `ssh.service` is not touched.
### Security
- **Panel: stalled or oversized requests.** A client that completed the TLS handshake and then stalled was never timed out (a held thread each). Every connection now has a 30 s idle timeout; a negative or non-numeric `Content-Length` is refused (400), bodies above 1 MB (32 MB for `/api/restore`) are refused (413) before anything is read. Checked: the 40 s stall test now ends after 30 s.
- **Optional panel IP allowlist** (Settings): addresses or ranges (IPv4/IPv6); empty = everybody. A list that excludes your own address is refused, users' subscription links (`/s/…`) stay reachable, and `python3 /opt/sshplus-panel/app.py --allow-off` clears it from the server.
- Expired sessions and old failed-login records are pruned every minute; changing the panel password signs out every other session.
- OpenSSH (ports 22/2222): `GatewayPorts no` and `AllowAgentForwarding no` (an account could open a public listener with `-R 0.0.0.0:port`; Dropbear never allowed it). VPN apps only need local forwarding.
- sshd is only reloaded when its configuration really changed (installer, "save ports", and the exit-server script), because it also serves ports the panel does not manage. `Port` lines in `00-sshplus.conf` that the panel does not manage (e.g. a main SSH port such as 9011) are kept when ports are saved. The installer now reloads instead of restarting sshd.
- Input patterns use `\Z` (a trailing newline was accepted by `$`).

## v1.7.1 — WireGuard tunnel type, HTTPS-through-tunnel fix, exit-server update
### Added
- **"Update exit server" button** (Tunnel tab): rewrites the exit server's script and rules with the panel's current version without removing the tunnel (the exit side was only written at setup, so exit-side fixes needed a re-install). Keeps the current routing mode.
- **Tunnel type: WireGuard (fast, UDP) or SSH (compatible).** The `ssh -w` tunnel carries TCP inside a TCP connection, which becomes very slow on long or lossy routes. The new WireGuard type uses the same device name and addresses (`tun99`, `10.99.0.1/.2`), so routing, UDPGW, reverse entry and the kill-switch are unchanged; MTU 1380; keys in `/etc/SSHPlus/wg_private|wg_public` (included in backups); the exit server gets `sshplus-exit-wg` (kernel WireGuard, `wireguard-go` fallback; UDP port 51820+ opened in ufw/firewalld). A handshake watchdog restarts a dead link and setup says clearly when UDP seems blocked. Choose the type in the Tunnel tab; switching back to SSH is one click. UDP between the two servers must be allowed.
- Better tunnel diagnostics: ICMP-then-TCP health probe (many exit servers drop ping), `/dev/net/tun` pre-check, clear `SSHPLUS-TUNNEL` messages and hints for the usual failures, no restart loop when `tunnel.conf` is missing.
### Fixed
- **UDPGW of tunnel accounts could lose datagrams.** The kernel keeps the source address chosen before the tunnel's policy re-route, so a tunnel UDP flow whose 5-tuple equalled a live *direct* flow (same source port to the same destination, e.g. DNS) matched the direct flow's conntrack entry, skipped the MASQUERADE and left the tunnel with this server's own source address (found in the lab: 1–2 % of 300 parallel datagrams). The tunnel UDPGW now has its own conntrack zone (`raw` table, `CT --zone-orig 100`, set together with the routing mark so both follow every restart of the UDPGW or the tunnel Dropbear units); on kernels without `xt_CT` nothing changes. Checked: 0 of 900 datagrams affected after direct runs, with the old rules 4–6 of 300.
- The unit test for the exit-server DNAT scope now runs the real exit script with stubbed `iptables` (it fails against the old unguarded rule); the version is bumped so a re-install is visible in the panel footer.
- Exit server: the "enter via exit server" DNAT rules matched every TCP packet to the forwarded port, so tunnel users' own outgoing HTTPS (:443, the SSH-TLS port) was redirected to the panel server and failed with "wrong version number" (internet test warning, broken HTTPS through the tunnel). The rules now match only connections addressed to the exit server itself (`! -i tun99`, `--dst-type LOCAL`).

## v1.7.0 — SSH over TLS, domain + free certificate, connection type per account
- **New "TLS & Domain" tab.** One switch turns on SSH inside TLS: `stunnel` listens on the public TLS ports and forwards (round-robin) to two groups of Dropbear processes bound to `127.0.0.1` (one group for direct accounts, one for tunnel accounts, so tunnel accounts still leave through the exit server). Each group is 6 processes: Dropbear accepts only 5 unauthenticated connections per source IP, and behind stunnel every TLS client has the source `127.0.0.1`, so a single process would have let any 5 half-open connections block all TLS logins (measured: 5 of 25 simultaneous logins got through; with 6 processes 40 of 40). Ports are configurable (defaults 443 for normal accounts, 8843 for tunnel accounts) and are checked against every other port the panel knows (Dropbear, tunnel Dropbear, sshd, panel, UDPGW, port 80) and against other programs; the firewall (ufw/firewalld) is opened. stunnel is installed on demand if the installer could not.
- **Connection type per account** (create, edit, bulk creation, templates): *Normal + TLS*, *Normal only*, *TLS only*. It is stored in the account's login shell and enforced by each Dropbear instance's own `/etc/shells` (four instances: plain/TLS x direct/tunnel), so a TLS-only account is refused on the plain Dropbear ports and a normal-only account on the TLS ports. Existing accounts keep their old shells = *Normal + TLS*. A *TLS only* account is also refused on the OpenSSH ports (the panel keeps a `DenyUsers` file for sshd in sync: `/etc/ssh/sshd_config.d/02-sshplus-deny.conf`); *Normal only* accounts can use OpenSSH. **Entry via the second server works with TLS too**: the TLS ports are published on the exit server like the Dropbear ports (mapped if busy there), so all four In/Out combinations work over TLS.
- **Domain and certificate, one place.** The old HTTPS certificate box in Settings moved into the new tab and is shared: the same certificate and domain serve the panel's HTTPS and SSH over TLS. Decision: merged (one domain, one renewal) rather than two separate certificates; Settings keeps the plain-HTTP subscription switch and a pointer to the tab.
- **Free domain and Let's Encrypt in one click.** Choose: your own domain, or a free one — `sslip.io`, `nip.io` (no sign-up; the name is built from the server IP), `DuckDNS` (free account: sub-domain + token; the panel points it to the server), or any other wildcard-DNS suffix you type. The panel checks that the name resolves to this server's public IP, installs `certbot`, requests the certificate over HTTP-01 (port 80, opened in the firewall), installs it for the panel and the TLS front and sets a renewal hook; progress is shown step by step with clear errors (DNS not ready, port 80 busy, rate-limited provider). **Renew certificate** button (immediate renewal; the certbot timer renews automatically anyway) and "Back to self-signed" are one click each; a running transfer is not interrupted by a renewal.
- **Links and subscription page** list the TLS ports; the TLS host is the domain when there is one: `ssh://user:pass@domain:443?security=tls&sni=domain#CK.VPN-user-TLS-443` (`allowInsecure=1` is added while the certificate is self-signed). This URI form is a convention, not a standard, and has **not** been tried in Rocket Tunnel / Nova Tunnel — the page also shows host, ports and SNI for manual entry.
- **Per-IP connection limit on the TLS ports** (TLS tab, default 100, 0 = off): an iptables `connlimit` chain of its own (`SSHPLUS_TLSLIM`, created and removed by `sshplus-tls-fw` with the stunnel unit; nothing else is touched). stunnel sees the real client address, so one host can no longer hold the TLS front with half-open connections. Changing the limit does not drop running sessions.
- **Client address per session**: the *Online* column shows the real addresses of connected accounts (plain Dropbear from its log; TLS from stunnel's log, matched by the local source port). The stunnel log is capped at 8 MB.
- **TLS details button (🔗 dialog)** copies host, TLS port, SNI, user, password, "allow untrusted certificate" and an OpenSSH `ProxyCommand` one-liner — for apps that have no import link (no share-link format for these apps is documented anywhere we could find).
- **Let's Encrypt staging switch** (TLS tab): try the whole flow against the test CA without using the rate limit (the certificate is marked *staging*, not trusted). New `docs/REAL-WORLD-CHECKLIST.md` lists the five steps to run once on a real server.
- The panel page is now sent with `Cache-Control: no-cache`, so after an update the browser revalidates it and shows the new tabs (TLS & Domain, connection type) without a hard refresh.
- When the tunnel is up but the internet test through it fails, the warning now says where it stops: a direct-IP request through the tunnel (separates DNS from routing), the route used from the tunnel address, and the exit server's `ip_forward`, NAT and FORWARD rules.
- **Tunnel health no longer depends on ICMP.** Some exit servers drop ping (e.g. `-A INPUT -p icmp --icmp-type 8 -j DROP`), and the panel judged the tunnel by ping only, so a working tunnel was reported as "did not come up". The panel now tries ping and then a TCP connect to the exit server's SSH port through the tunnel (cached for 10 s). Used by the setup wait, the Tunnel tab status, the test button, the statistics history and the alerts. Checked in the lab with ICMP echo dropped on the exit server: setup succeeds, status is up, history records the round trip.
- When the SSH link is up but nothing passes through it, the failure message now includes both ends: this server's `tun99` address, the ping result, and the exit server's `tun99` address, `ufw` status and first INPUT rules (the usual cause is a firewall rule on the exit server).
- **Tunnel setup errors are now explained.** "Tunnel did not come up" used to show only systemd's start/stop lines. The panel now shows the real messages (ssh errors, `SSHPLUS-TUNNEL:` lines), a hint for the usual causes (no `/dev/net/tun` on a container VPS, exit server refusing tunnels, host key / key rejected, unreachable), and the virtualisation type. Both servers are checked for `/dev/net/tun` up front (and `modprobe tun` / `mknod` are tried).
- A tunnel that is not configured (or whose setup failed and was rolled back) no longer sits in a restart loop printing "tunnel.conf missing" every 3 seconds: the unit now has `ConditionPathExists=/etc/SSHPlus/tunnel.conf`, and the start script says clearly whether the file is missing or unreadable.
- Static analysis (bandit, no high findings): the Telegram backup used a predictable `/tmp` file name; it now uses a private 0700 directory and `O_EXCL`. The remaining medium notes are by design (panel/UDPGW bind option, executable certbot hook).
- UDPGW (badvpn) works on every path — checked with the real `badvpn-udpgw` and a client speaking its protocol: In 1/2 x Out 1/2 x plain Dropbear / TLS / OpenSSH, exit IP correct for TCP and UDP in all of them, 1100-byte datagrams, 50 flows on one connection, 300 parallel datagrams, fail-closed (no TCP/UDP leak) when the tunnel is down, recovery after a tunnel flap and after restarting any involved service (routing marks are re-applied).
- Fixes found while testing and reviewing: switching TLS on reported success before all Dropbear back ends were listening (the first logins right after could fail) — it now waits for every back end; a trailing newline slipped through the new domain/e-mail/token patterns (now anchored); a `"` in a password could break the subscription page's copy button (now HTML-escaped); setting a domain without a real certificate no longer marks the certificate as trusted; port 80 is reserved; the tab bar wraps on phones and Settings cards no longer force a minimum width.
- Notes: behind stunnel, Dropbear sees TLS clients as `127.0.0.1` (so the per-IP unauthenticated limit and client addresses in its log do not apply per client). Port 80 stays open and must stay free for renewals. Free wildcard-DNS names share Let's Encrypt rate limits with all their users. A restored backup does not carry certbot's renewal data (request the certificate again).
- How it was checked: unit tests (45); a lab with real Dropbear, stunnel, the real `badvpn-udpgw` and `openssl s_client` as the client, run on a fresh install and again after an in-place upgrade (matrix of 24 In/Out x port-type routes, 0 failures); a second, harsher pass (54 checks): connection limit and traffic quota enforced for TLS sessions (same accounting as plain), expiry, a 95 s idle session, watchdog restarts of stunnel / the Dropbear processes, port-conflict refusals, 200 simultaneous TLS handshakes and 25-40 simultaneous logins, 100 MB transfers intact (TLS costs about 3-4% speed), certificate renewal during a transfer, panel restart during a transfer, backup -> damage -> restore. Earlier checks: login matrix for all connection types on plain and TLS ports (incl. tunnel accounts), data through a TLS forward, tunnel accounts via TLS exit through the second server and are cut (no leak) when the tunnel is down, routing marks and UDPGW redirect cover the new tunnel instance, enable/disable/port validation, the certificate flow with a stand-in `certbot` and stand-in DuckDNS / IP services (own domain, sslip, nip with a missing DNS name, DuckDNS wrong/right token, custom suffix, rate-limit and failure messages, renewal hook, back to self-signed), the full UI in a browser in Persian and English (no untranslated text) and at phone width; a security review of the new code. **Not covered:** real Let's Encrypt, real DuckDNS, real systemd, any specific client app.

## v1.6.0 — English language
- **The "FA / EN" button used to only flip the page direction** (everything stayed Persian and the layout broke). It is now a real language switch: the whole panel — labels, buttons, tables, notes, dialogs (`alert`/`confirm`/`prompt`), the tunnel installation steps sent by the server, charts — is translated, the page switches to LTR and back to RTL, and the choice is remembered in the browser (also on the login screen).
- **Subscription page** (`/s/<token>`) is bilingual: `?lang=en` / `?lang=fa`, a language link on the page, and it follows the panel's choice.
- Texts that were outdated were corrected in Persian too: the tunnel form no longer says the panel is "plain HTTP" (it is HTTPS since 1.5) and the "tunnel is up" message refers to In/Out instead of the old account type.
- Small layout fix: long badges (port lists) wrap inside their card.
- **Subscription link now works for apps** (was: "invalid link" in tunnel apps). The link used to return only an HTML page. Now `/s/<token>` is content-negotiated: a browser (`Accept: text/html`) still gets the page, anything else (tunnel apps, curl) gets the standard subscription list — base64 of one `ssh://user:pass@host:port#remark` line per port — with the usual `Subscription-Userinfo` (used / total / expire) and `Profile-Title` headers. You can force a format: `?fmt=plain|b64|html` and `?auth=b64` (base64 userinfo variant).
- **Subscription dialog (🔗)**: separate copy buttons for the subscription link, the plain-text list, a single `ssh://` link and the base64-login variant, plus a selectable text box and a hint. Copying is now reliable: Clipboard API → `execCommand("copy")` fallback → selectable prompt (the Clipboard API is unavailable in some browsers/contexts, e.g. with an untrusted certificate). The same applies to the other copy buttons and the subscription page.
- **Optional plain-HTTP subscription URL** (Settings → HTTPS, off by default): some apps reject a self-signed certificate. When enabled, only `GET /s/<token>` is answered over plain HTTP; every other plain-HTTP request is still redirected to HTTPS. The account password is inside the link, so only turn it on if you need it (a real certificate is the better fix).
- Notes: Telegram messages and server error messages stay in English; the panel default language is still Persian.
- Repository layout (developers only, no change for users): the panel backend, UI, scripts and units now live in real files (`panel/`, `scripts/`, `systemd/`, `installer/install.sh.in`) and `install.sh` is generated from them with `./build.sh`; the generated file is byte-identical to the previous one. Unit tests added (`tests/`).
- How it was checked: the whole panel was walked in English (all tabs, modals, bulk/template flows, the one-click tunnel setup, the settings actions that raise dialogs) with an automatic scan for any Persian text left — none besides the bilingual language-button label — then switched back to Persian and checked again.

## v1.5.1 — Documentation
- README rewritten for v1.5 with proper Markdown structure (English + Persian): features, install/update, the HTTPS first login, the tunnel with In/Out and port coordination, backup, Telegram, subscription page, statistics, files, security notes and uninstall (including the exit server).
- The installer's final line now prints `https://` and tells you the default password must be changed at the first login.

## v1.5.0 — Security, backups, Telegram, bulk accounts, subscription links, statistics

### 1. HTTPS and forced password change
- The panel is served over **HTTPS on the same port 2053** (self-signed certificate created automatically, TLS 1.2+). Plain `http://` requests are redirected to `https://`, so old bookmarks keep working. You can upload your own certificate + key in Settings (it is checked before it is activated).
- With the default `admin/admin` the whole API is locked until a new password (8+ characters, not "admin") is set in a forced dialog.

### 2. Encrypted backup and restore (Settings)
- One file with users (incl. password hashes and expiry), quota/usage, ports, tunnel configuration and SSH key, Telegram settings, templates and history, encrypted with a passphrase you choose (PBKDF2 + Fernet). Wrong passphrase or a damaged file is refused. Restore re-creates missing Linux accounts, restores everything, re-applies routing/tunnel and restarts the panel.

### 3. Passwords encrypted at rest
- Passwords the panel displays are stored encrypted (Fernet) with a key in a separate root-only file; existing plaintext entries are migrated automatically on start. The Telegram token and backup passphrase are encrypted too.

### 4. Telegram
- Settings: bot token, chat id (with a "find chat id" helper), alert switches, daily backup hour. Alerts: tunnel down/up, quota 90% / full, account expiring (3 days) / expired, CPU/RAM high for 3 minutes (no repeated spam). Daily encrypted backup to the chat. Bot commands (only from the configured chat): `/status /users /online /backup`.
- Telegram is often blocked: the panel tries the direct path first and automatically falls back to the tunnel (and remembers what worked).

### 5. Templates and bulk creation
- Save the create form as a template and apply it later. "Bulk creation": prefix + count (1–200) + template-like fields + In/Out; random passwords (or one shared password); result can be copied or downloaded as CSV; name collisions are reported per account.

### 6. Subscription link and QR
- Every account has a secret link (`/s/<token>`) — a public, login-free page with expiry, usage, connection info (host/ports follow the account's In/Out and port mapping), an `ssh://` link and a QR code. Wrong tokens are rate-limited per IP. The 🔗 button shows the QR and copies the link.

### 7. Statistics tab
- Every minute the panel records tunnel state + latency, CPU/RAM and per-user traffic. The tab draws tunnel availability/latency (24 h), server load (24 h), daily traffic (14 days) and the top users (7 days).

### Notes
- New packages are installed by `install.sh`: `python3-cryptography`, `python3-qrcode`, `openssl`. If they are missing the panel still runs (without encryption/backup/QR) and says so in Settings.
- The encryption key lives on the same server: it protects copies of the files and the backups, not a compromised root.
- With the self-signed certificate the browser warns once; the subscription link opens with the same warning unless you install a real certificate.
- Tested in the two-server lab (HTTPS, forced change, encryption + migration, backup/restore incl. wrong passphrase and a deleted user, Telegram against a stand-in Bot API incl. the tunnel fallback with the direct path blocked, alerts without repetition, templates/bulk, subscription page + rate limit, history with real traffic, full UI in a browser). Not covered: the real Telegram servers, Let's Encrypt, real `badvpn-udpgw`, real systemd, IPv6.

## v1.4.0 — Port coordination and firewalls on both servers

### What the check found (and fixed)
- The installer picked Dropbear ports without looking at what else listens on the server, so a port held by another program (nginx, x-ui, ...) left Dropbear unable to bind it.
- On the exit server a busy port was only skipped, never resolved.
- Only ufw on this server was updated; the exit server's firewall and firewalld were ignored.

### New
- **Conflicts on this server**: installer and panel never choose ports held by other programs; a configured Dropbear/tunnel-Dropbear port that another program holds is replaced by the next free port (Dropbear restarted, firewall opened). Manual port changes containing such a port are refused.
- **Conflicts on the exit server**: a port busy there is published under another number (`p+10000`, else the next free one) — the panel-server port and client configs stay unchanged. Ports 22 and every other listener on the exit server are never taken over. The mapping is stored, shown in the Tunnel tab, used by the copy button and the port list of "In = server 2" accounts.
- **Firewalls of both servers**: ufw (active) and firewalld (running) are updated for this server's ports and for the ports published on the exit server; `install.sh` does the same for firewalld.
- **Tunnel tab**: "Port coordination" card with the port table (server-1 port, type, exit-server port, status) and a "Check & fix conflicts + update firewalls" button. The same check runs automatically on panel start, tunnel install and every port change.

### Notes
- Closing old ports is not done automatically (rules are only added) so nothing you opened yourself is removed.
- With the cloud provider's own firewall / security group (outside the server) you still have to open the published ports yourself.
- firewalld handling is best-effort and was not run for real (the lab used stand-in ufw/firewall-cmd that log the calls).

### How it was tested
Lab with deliberate conflicts: another program on this server's port 8443 before install (skipped), programs on the exit server's 442, 2087 and the exit sshd's 2222 (published as 10442, 12087, 12222), then new conflicts after install (a program taking a configured port on this server → replaced by 8086 and Dropbear listens there; a new program on the exit server → remapped). Clients entering through the remapped ports reach the right accounts with the right exit IP, the exit server's own programs keep answering, and the stand-in firewall logs show the right ports opened on both servers. UI checked in a real browser.

## v1.3.1 — UI polish
- The panel version is shown next to the logo (header and login box), so you can see which version is installed. It is taken from the installer's `VERSION`, so the two can never disagree.
- The "How it works" / bidirectional texts in the Tunnel tab were rewritten for In/Out and no longer scramble in right-to-left layout (`In`/`Out` and the 1→2 style combinations are isolated; no more `=` / `:` that flipped).
- Note: if the Tunnel tab still says "UDPGW still leaves from this server", that server runs an old version — run the install command again.

## v1.3.0 — Bidirectional by default, In/Out per account, CK.VPN UI

### New
- **Bidirectional by default**: setting up the tunnel automatically publishes this server's ports (normal Dropbear, tunnel Dropbear, 2nd OpenSSH port) on the exit server. No routing mode to configure; the "Routing" card of v1.2.0 is gone from the Tunnel tab (it is replaced by a read-only summary of the forwarded ports). Existing installs are migrated automatically when the panel starts.
- **In / Out per account**: when creating or editing an account the admin chooses **In** (server 1 = this server, server 2 = exit server) and **Out** (whose IP the user leaves with). All four combinations work (1→1, 1→2, 2→1, 2→2). A live hint shows the real IPs, the port list follows the choice, the user table has an "In → Out" column, and the copy button gives the right host/ports. Changing In/Out cuts the user's live sessions.
- **UDPGW works on every combination**; for Out = server 2 it goes through the tunnel (as in v1.2.0). Verified for TCP and UDP on all four.
- **CK.VPN branding**: new name and logo in the login box, header, page title and favicon.

### Notes
- Entry via server 2 is "published", not enforced: the same account can also connect straight to server 1's ports (Dropbear cannot filter by source). The Out side is enforced.
- Users entering through server 2 are seen by this server with the exit server's address, and the exit server's firewall must allow the forwarded ports.
- Port 22 and ports the exit server already listens on are never forwarded (admin access stays open).

### How it was tested
Two-server lab: TCP and UDPGW checked on all four In/Out combinations (including the 2→2 hairpin and OpenSSH vs Dropbear ports); the wrong Dropbear instance is still refused; UI checked in a real browser (branding, In/Out selects, hint, ports per choice, table, copy text, no JS errors). Not covered: the real `badvpn-udpgw` binary (stand-in used), real systemd, the IPv6 branch.

## v1.2.0 — Routing and UDPGW in the tunnel

### New
- **Routing** card in the Tunnel tab: choose which IP users connect to and which IP they leave with.
  1. enter with this server's IP, leave with the exit server's IP (Tunnel accounts, as before);
  2. **enter with the exit server's IP, leave with this server's IP**: the exit server forwards this server's Dropbear ports (and the 2nd OpenSSH port) through the tunnel; the accounts are the normal Direct accounts of this panel, so quota, expiry and concurrent-login limits keep working;
  3. both.
  Admin access stays open: port 22 and every port the exit server already listens on are never taken over (they are reported as skipped), the panel is untouched. The forwards follow port changes in Settings automatically, survive an exit-server reboot, and are removed when the tunnel is removed. The "copy" button of a Direct account also shows the exit-server entry address when mode 2/3 is on.
  In mode 2 (only) creating new Tunnel accounts is disabled.
- **UDPGW (BadVPN) for games/calls now goes through the tunnel for Tunnel accounts.** A second badvpn instance (UDP port + 1) runs in the tunnel routing path; connections of Tunnel accounts to `127.0.0.1:7300` are transparently redirected to it (per-user for OpenSSH, per-cgroup for tunnel Dropbear), so clients keep the same UDPGW setting. Fail-closed like everything else: tunnel down = no UDP either. Direct accounts keep using the normal instance.
- Dashboard shows a warning if the tunnel UDPGW instance is stopped; the monitor restarts it.
- Copy button no longer throws when the browser refuses clipboard access (falls back to a prompt).

### Notes
- In mode 2 the real client IP is not visible on this server (it sees the exit server). Open the forwarded ports in the exit server's firewall / security group.
- BadVPN's port+1 is reserved for the tunnel instance; the panel refuses ports that would collide.

### How it was tested
Same two-server lab as v1.1: UDP path checked with a stand-in UDPGW that sends a real UDP datagram to an "internet" echo server (direct accounts leave with this server's IP, Tunnel accounts on OpenSSH and on tunnel Dropbear with the exit server's IP, tunnel down = blocked); mode 2/3: clients entering through the exit server's IP leave with this server's IP, ports busy on the exit server are skipped, admin SSH to the exit server stays reachable, port change re-applies, exit-server reboot restores the rules, tunnel down = refused, mode switch and tunnel removal clean up. The real `badvpn-udpgw` binary was not run in the lab (only the stand-in), and the IPv6 branch is still untested.

## v1.1.1
- Base install: `apt-get update` first, then `curl`, then all other packages.
- Tunnel setup: `apt-get update` now always runs first on both servers (this one and the exit server) before any package is installed.

## v1.1.0 — Tunnel

### New
- **Tunnel tab** in the panel: enter the exit server's IP, SSH port and root password and press one button. The installer logs in once with the password, installs a dedicated SSH key, prepares the exit server (`PermitTunnel`, IP forwarding, NAT, MSS clamp — persistent across reboots) and brings up an SSH layer-3 tunnel (`ssh -w`, `tun99`, `10.99.0.0/30`). Progress is shown step by step; on failure everything is rolled back. The password is never stored.
- **Account type** when creating/editing a user: **Direct** (exits with this server's IP) or **Tunnel** (exits with the exit server's IP). Type can be switched later; live sessions are cut so they reconnect on the right path.
- **Tunnel Dropbear instance** with its own ports (default 2087, 2096; editable in Settings). Tunnel accounts work on OpenSSH ports and tunnel-Dropbear ports; the normal Dropbear ports only accept Direct accounts (and vice versa).
- **Fail-closed routing**: tunnel accounts are routed through a dedicated routing table that always ends in `unreachable`. If the tunnel is down they have no connectivity instead of leaking out through this server (IPv6 is blocked for them as well).
- Auto-reconnect (systemd `Restart=always` + SSH keepalive), tunnel health monitored by the panel, status shown on the dashboard.
- `sshplus-tunnel-setup EXIT_IP [PORT] [USER]` — terminal version of the one-click setup (password typed in the terminal, not sent to the panel over HTTP).
- Removing the tunnel converts all tunnel accounts to Direct, so nobody is locked out.
- `install.sh` now prints its version and is safe to re-run over v1.0 (users, ports, tunnel are kept).

### Notes / limits
- UDPGW (BadVPN) traffic still leaves from this server, not through the tunnel.
- The tunnel is IPv4-only and runs over TCP (SSH): keep BBR enabled on both servers.
- One exit server at a time. Exit server: Linux + systemd, root SSH login with password for the one-time setup.
- Requires cgroup v2 (Ubuntu 22.04 / 24.04).

### How it was tested
Two-server lab with network namespaces (panel server, exit server, "internet" host that echoes the client IP): one-click setup through the panel API and the CLI; Direct vs Tunnel accounts on OpenSSH and on both Dropbear instances (exit IP matches the account type); wrong-instance logins rejected; tunnel down / half-broken / killed → tunnel accounts blocked, never leaked, auto-reconnect; Dropbear restart rebuilds the cgroup rule; type switch, user delete, port change, tunnel removal, and re-running the installer over an existing install; UI checked in a real browser with no JS errors. The IPv6 branch could not be run (no IPv6 in the lab) and was only checked with a mock.

## v1.0.0
Initial release: OpenSSH + Dropbear (6 ports) + BadVPN UDPGW + BBR with a web panel.
