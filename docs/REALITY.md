# VLESS + Reality (Xray) in the panel

Opt-in tab **Reality**: one Xray process (`sshplus-xray`, runs as `nobody`), one VLESS client (UUID) per account. Nothing is installed or opened until the buttons are pressed.

## What the panel does
- **Install**: downloads the latest `XTLS/Xray-core` release (`Xray-linux-64.zip` or `Xray-linux-arm64-v8a.zip`) from GitHub, **compares its SHA-256 with the published `.dgst`** (a mismatch aborts; an unreadable `.dgst` is reported as "NOT verified"), installs `/usr/local/bin/xray`.
- **Enable (automatic best config)**:
  - *port*: the first free TCP port of 443, 8443, 4443, 2083, 2087, 2096, 9443, 10443 (not used by a listener, Dropbear, the TLS tab, Snell or the panel);
  - *camouflage site (SNI / dest)*: the panel tests eight popular sites **from the server** with TLS 1.3 forced and HTTP/2 wanted, in parallel, and takes the one with the lowest handshake time (the results are shown); you can type your own SNI instead;
  - *keys*: a fresh X25519 pair (base64url, as Xray expects), a random short id, `flow xtls-rprx-vision`, client fingerprint `chrome` (changeable).
- **Accounts** (new-user form, type *VLESS Reality*): UUID each; volume (GB), days, "no expiry", reset usage, new UUID. Bytes come from Xray's stats API (`xray api statsquery -pattern user>>> -reset`) every 10 s; an account over its volume or date is **left out of the server config** (Xray is restarted, all users reconnect within about a second) and comes back after a renewal.
- **Downloads**: `vless://` link (also copied; QR button), Clash/Mihomo YAML, Xray client config, plain details.
- **🔍 connection test**: listens 10 s on the port; because Reality answers every connection with the camouflage site's TLS (so the network never shows a failed login), the verdict is taken from the account's own counter: *counted* (all parameters right), *nothing arrived* (address / port / firewall), *connections arrived but nothing counted* (UUID, public key, short id or SNI differ), or *account over its limit*.

## Simultaneous IP limit (per account, in the edit dialog and the new-user form)
- `0` = unlimited. Xray has no per-account connection limit, so the panel builds one: the access log (`/var/log/sshplus-xray/access.log`, lines `... from IP:port accepted ... email: name`) says which account a client address used last, the kernel's connection table (`ss`) says which addresses are connected right now. Every 10 s an account with more connected addresses than its limit loses its **newest** extra addresses (the first ones seen keep working): their sockets are killed (`ss -K`, needs a kernel with socket destroy) and the address is blocked for 5 minutes with an iptables rule tagged `sshplus-rl` (removed again after the time, when Reality is switched off, and at panel start).
- Limits of the idea: addresses behind one NAT count as one; an address that two accounts use is attributed to the last one; a client whose log line scrolled out of the last 512 KB is not attributed (then nothing is blocked). The log is cut at 32 MB.
- The first config rewrite after the update restarts Xray once (it now writes the access log).

## Limits (honest)
- A VLESS UUID can be shared; the IP limit above is the only brake (or delete the account / make a new UUID).
- A change of the allowed account set restarts Xray: connected users reconnect.
- TCP only (Reality over TCP with Vision); no UDP-specific tuning.
- The camouflage site must be reachable from the server **and** from the clients' country: the panel can only test from the server.

## Sources
- Config keys (`realitySettings`: `dest`, `serverNames`, `privateKey`, `shortIds`; client `flow xtls-rprx-vision`; stats `statsUserUplink/Downlink`, `api` + `dokodemo-door`): Xray documentation, from memory of the stable schema.
- Checked in the Xray-core source (`main/commands/all`): `xray x25519` prints `PrivateKey:` / `Password (PublicKey):` in current versions (older: `Private key:` / `Public key:`; the panel makes keys itself with python3-cryptography and only parses the command as a fallback, both formats), keys are base64url without padding; `xray api statsquery [--server=] [-pattern] [-reset]`; `xray api rmu`. REALITY works with RAW (tcp), XHTTP and gRPC.
- Link format `vless://UUID@host:port?encryption=none&flow=xtls-rprx-vision&security=reality&sni=&fp=&pbk=&sid=&type=tcp#name` and the Clash `reality-opts` fields: widely used client formats, from memory.

## Not verified
- The access-log line format used by the IP limit is from memory of Xray's output (`from ... accepted ... email: ...`), and `ss -K` / the iptables rules were not run against a real Xray: the logic is unit-tested with simulated log text and command output.
- Xray itself was not run here (running third-party binaries was not possible in the build sandbox): config generation, key creation, site choice, links, accounting and enforcement are unit-tested with simulated command output. The install, the real start, `statsquery` against a running Xray and a real client connection have to be checked on the server.
- Client apps (v2rayNG, Streisand, Hiddify, Shadowrocket, Clash Verge Rev ...) were not tested; the link and YAML follow their common formats.

## Out route (tunnel)

An account can leave through server 2 instead of this server (create/edit form: **Out**). It needs the Tunnel tab to be set up first; while the tunnel is down these accounts do not connect (they never fall back to a direct exit), and removing the tunnel turns them into direct accounts. See the changelog of v1.9.28 for how Reality does it.
