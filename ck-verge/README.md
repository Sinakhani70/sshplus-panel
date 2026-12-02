# CK Client on Clash Verge Rev

Clash Verge Rev (Tauri + mihomo, GPL-3.0) with CK.VPN's SSH accounts added. The upstream source is **not** copied here: `UPSTREAM_COMMIT` pins the version and `patches/` holds the CK changes, so the repository stays small and upstream can be updated by changing one line.

| Patch | What |
|---|---|
| `0001-ck-panel-links-via-ckssh` | pasting a panel subscription link (`https://HOST:PORT/s/<token>`) or `ssh://` links into *Profiles → Import* goes through the local `ckssh` sidecar |
| `0002-ck-branding-updater` | CK colours, texts; the updater no longer points at stock Clash Verge releases and update artifacts (need a signing key) are off |
| `0004-ck-client-name` | the app is called **CK Client** (window title, tray tooltip, installer); `assets/icons/` replaces the logo |
| `0003-ck-ssh-sidecar-installer` | the NSIS installer registers `ckssh.exe` to start with Windows (and removes it on uninstall) |

## How SSH works without touching mihomo

mihomo has no SSH outbound. `ckssh` (Go, `ck-client/cmd/ckssh`, reuses the tested SSH + UDPGW code of CK Client) listens on `127.0.0.1:19761`, turns the subscription into a Clash profile and serves every SSH account as a local SOCKS5 proxy (TCP + UDP over UDPGW). Snell accounts stay native `type: snell` nodes, so Verge's mihomo does Snell v1-v6 itself. The generated profile starts with `PROCESS-NAME,ckssh -> DIRECT` and `DIRECT` rules for the servers so the tunnel is not captured by TUN (a loop).

## Build

GitHub: *Actions → CK Client (Clash Verge based) → Run workflow* (artifact: the NSIS installer).
Locally (Windows): `ck-verge/build.sh`.

Status: the sidecar and the profile generator are unit-tested; the patched Verge build is verified only by that workflow. Not verified by me: running the installer, TUN mode with the SSH node, auto-start of the sidecar.
