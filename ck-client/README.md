# CK Client

Native Windows x64 desktop app (no browser, no web UI) for the SSH Plus panel: **SSH tunnel + BadVPN UDPGW**. Dark theme with the CK.VPN panel colours and logo, system-tray icon.

- **VPN mode** – creates a virtual adapter (Wintun), routes all TCP/UDP traffic through the SSH server. UDP (games, calls, DNS) goes through UDPGW.
- **Proxy mode** – local SOCKS5 on `127.0.0.1:<port>` (TCP + UDP ASSOCIATE via UDPGW) and sets the Windows system proxy.
- SSH over plain TCP or **TLS with custom SNI**, password or private-key login.
- Live **ping** on the main card (TCP connect time to a target of your choice through the tunnel, default 1.1.1.1:443; set the profile's ping target to `off` to time the SSH server only). Green < 120 ms, yellow < 300 ms, red above.
- Auto-reconnect with keep-alive; VPN routes stay in place while reconnecting (no leak to the open internet).
- Server host key pinned on first connect (trust-on-first-use); a changed key is refused.

## Install
Run `CK-Client-Setup.exe`: choose the language, **pick any install folder** (default `C:\Program Files\CK Client`), optionally add a desktop shortcut. Uninstall from Windows Settings → Apps (it never deletes anything but its own files).

Portable use also works: just run `ck-client.exe`.

## Use
1. VPN mode needs `wintun.dll`: the app downloads the official build (SHA-256 checked) on first connect; if that fails, get the amd64 DLL from <https://www.wintun.net> and put it next to `ck-client.exe`.
2. Run `ck-client.exe` (Windows asks for Administrator – needed to create the adapter and routes).
3. **Fastest:** in the CK.VPN panel copy an account's link (🔗 / *SSH link*, a list of links, or the *subscription link* `https://HOST:2053/s/<token>`), then press **Import** in CK Client – the profile (server, port, user, password, TLS/SNI) is created automatically. Importing the same account again just updates its password.
   **QR code:** the **QR** button imports an account from a QR code. Android: the camera opens and reads it. Windows: show the code on screen (panel, chat, image viewer) and CK Client captures all monitors and looks for it, or pick a saved PNG/JPEG image. A QR code carries the same text as the link (`ssh://`, `vless://`, a Snell line). Windows has no live camera scan.
   Or add a profile by hand: server, SSH port, user/password, keep **UDPGW** on with `127.0.0.1:7300` (the panel default), press Connect.

Closing the window while connected hides it to the tray (right-click the tray icon → Exit to quit); exiting restores routes/proxy settings.

## Build (any OS with Go)
```
./build.sh        # tests + cross-compile -> dist/ck-client.exe (dist/ is not in git: the downloads are on the release, built by the Action)
```

## Android
A native Android app (APK for Android 5.0+, arm64 / armv7 / x86_64) is in [`android/`](android/README.md); download: [CK-Client.apk](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client.apk). Older phone or CPU (x86 32-bit, ARMv5/v6)? Use [CK-Client-old-android.apk](https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client-old-android.apk) instead (see "Older phones" below).

## iOS
A first iOS implementation (SwiftUI + Network Extension on the shared Go core `ckcore/`) is in [`ios/`](ios/README.md); it needs a Mac, Xcode and a paid Apple Developer account, and has not been run on a device yet.

**Select** (Profiles page, Windows and Android) switches the list to check boxes: tick profiles one by one, or use *Select all* / *Deselect all*, and delete the ticked ones together after one question (the connected profile always stays).

**Ping all** (Profiles page, Windows and Android) measures every profile without connecting it and shows the answer on its row, then lists which ones answer: SSH, Snell and VLESS by TCP connect time to the server; WireGuard / AmneziaWG by a real handshake on a private user-space tunnel (it does not touch the device's network, but the server sees this device for a moment, and one key serves one device); Hysteria 2 by a QUIC session with a request through the server (so a wrong password shows too). The connected profile is skipped on Android; on Windows disconnect first (otherwise the probes would go through the tunnel). A ping is not a speed test, and a TCP answer does not prove that the account works.

## Snell (Windows and Android)
Besides SSH + UDPGW the apps connect to **Snell** servers: choose *Protocol: Snell* in a profile, or import.

**Import** accepts (clipboard / pasted text, and **File...** on Windows, **File** on Android, or open a `.yaml` with CK Client on Android):
* the Surge-style line of the CK.VPN panel: `CK-Snell = snell, HOST, PORT, psk=..., version=5, obfs=tls` (one line per account; paste several at once),
* a **Clash/mihomo `.yaml`** with `type: snell` proxies (`server`, `port`, `psk`, `version`, `obfs-opts: {mode, host}`; other proxy types are ignored; a missing `version` means 1, like Surge and mihomo),
* ssh:// links, as before.

**Versions 1 to 5** are implemented in `snell/` (Go):

| Version | Encryption / framing | UDP |
|---|---|---|
| 1 | ChaCha20-Poly1305 chunks, Argon2id key | no (DNS goes over TCP) |
| 2 | AES-128-GCM chunks, "connect v2" command | no (DNS goes over TCP) |
| 3 | AES-128-GCM chunks | yes (UDP over TCP) |
| 4, 5 | padded record layer; **v5 servers accept the v4 protocol** | yes |

Version 6 is **not** supported yet (a new protocol with modes and traffic profiles). `obfs=http|tls` works with every version. The CK.VPN panel offers v5 (default) and v4, obfs off/http/tls, one PSK/port per account; a panel account that expired or used up its volume is stopped by the panel, and the app says so ("connection refused - the Snell service is not running ...").

* Every TCP flow and every UDP flow opens its own connection to the server. Ping = time to connect to the ping target through the server.
* **Verified:** unit tests for every version, the engine end to end for v1-v5, YAML/line import, and interoperability with an independent Snell implementation (mihomo) **in both directions for v1, v2, v3 and v4** (TCP and UDP). **Not verified:** a real `snell-server` binary (Surge's download is not reachable from the build environment), `obfs` against a real server (it is the common simple-obfs code), and whether a server relays UDP. If the app says the server "did not accept the connection", check address, port, PSK, obfs and version.
* **Diagnosing "Decryption failed" on the server** (the server could not decrypt the first bytes): the app logs `PSK fingerprint xxxxxxxx` (first 8 hex digits of sha256 of the PSK; the PSK itself is never logged). On the server compare it with the PSK of the process that owns the port, without printing it: `grep -m1 '^psk' /etc/SSHPlus/snell/<account>.conf | sed 's/^psk *= *//' | tr -d '\n' | sha256sum | cut -c1-8` (shared server: `/etc/SSHPlus/snell-server.conf`; unit `sshplus-snell@<account>` / `sshplus-snell`). Different digits = the profile carries another PSK than the server on that port.
* `snell/flight_test.go` decodes the client's first bytes with an independent decoder and checks the v4/v5 framing rules; `snell/interop/` (separate module, mihomo is GPL) runs the client against mihomo's client/server over `net.Pipe` for v1-v5.
* iOS: the shared core already speaks Snell v1-v5; the Swift UI has no Snell fields yet.

## Notes / limits
- Profiles (including passwords) are stored in `%APPDATA%\CKClient\profiles.json`, readable by your Windows user only by file permissions – not encrypted.
- Windows may still send DNS queries to other adapters in parallel (smart multi-homed resolution); if DNS leaks matter, disable it in group policy or use proxy mode with DoH.
- Only IPv4 server routing is set up around the SSH host; IPv6 traffic is sent into the tunnel and falls back to IPv4 if the server has no IPv6.
- Verified on Linux (unit + in-process SSH end-to-end tests for SSH, SOCKS5 and UDPGW framing). The Windows-specific parts (window, Wintun adapter, routes, tray) are compiled but **must be tried on a real Windows machine**.

## License

CK Client is licensed under the **GNU GPL v3** (see [LICENSE](LICENSE)). Snell v4/v5 uses the record layer of the [mihomo](https://github.com/MetaCubeX/mihomo) core (GPL-3.0), embedded as a library, so the combined work is GPL-3.0. QR scanning uses [ZXing](https://github.com/zxing/zxing) (Android, Apache-2.0) and [gozxing](https://github.com/makiuchi-d/gozxing) (Windows, Apache-2.0). The rest of the repository (the panel) is a separate project.

## AmneziaWG (2.0 and 3.1)

The panel's **AmneziaWG** tab hands out a `.conf` file per account. CK Client imports it like a link (**Profiles → File...**, or copy the file's text and use **Import**) and runs it with the `amneziawg-go` engine:

| Profile | Recognised by | Keys passed to the engine |
|---|---|---|
| 1.x | no S3/S4, single H1-H4 | `Jc Jmin Jmax S1 S2 H1-H4` |
| 2.0 | `S3`/`S4` or ranges in `H1-H4` | + `S3 S4`, `H1-H4` ranges, `I1-I5` |
| 3.1 | `HeaderProtectionKey` / `ContentPaddingAddition` | + `header_protection_key`, `content_padding_addition` |

Windows: VPN mode (own adapter and routes, server pinned to the real gateway, DNS forced through the tunnel). Android: the same engine behind the VPN service. On Android the dashboard tests (IP information, website tests, unlock, ping) run through a small user-space stack of the engine on the tunnel address (source ports 61000-65000; the engine process itself is outside the VPN). `RandomTrailers`, `DisableCookies`, `J1-J3` and `Itime` are ignored (the engine does not implement them; the panel never writes them).

Verified: two real engines over loopback UDP (our parser on the client side) complete a handshake and carry TCP with 1.x, 2.0 and 3.1 parameters; the Android packet path is tested with a user-space server. **Not verified:** a real panel server (kernel module `amneziawg`), the Windows adapter/routes, and the Android VPN interface.

## VLESS

Paste a `vless://` share link (3x-ui, Xray, v2rayN format) with **Import** (clipboard) - one per line or a base64 list. CK Client runs it on the mihomo outbound, so all common variants work: **TCP, TLS, REALITY, XTLS Vision (`flow=xtls-rprx-vision`), WebSocket, HTTPUpgrade, gRPC, HTTP/2, XHTTP**, UDP with XUDP, VLESS encryption. Unsupported: `type=kcp/quic`, TCP with `headerType=http` (the link is refused with a message).

Windows: VPN or proxy mode like the other types. Android: the same engine behind the VPN service. Ping = TCP connect time to the server.

Verified: link parsing for every transport (mihomo accepts each resulting node) and the client against a wire-format VLESS server over plain TCP and TLS, in the engine as well. **Not verified:** REALITY, Vision, WebSocket, gRPC, H2 and XHTTP against a real Xray server, and the Windows/Android runtime. The binaries grow by about 15 MB per platform because of the mihomo outbound code.

## WireGuard

A plain WireGuard `.conf` (from `wg-quick`, a router, a provider, wg-easy ...) imports exactly like an AmneziaWG file (**Profiles → File...**, or copy the text and **Import**, or the **QR** button for the QR code of a config). A file without obfuscation keys (`Jc`, `S1`, `H1` ...) is shown as **WireGuard**, with them as **AmneziaWG**; the same `amneziawg-go` engine runs both, and without those keys it speaks standard WireGuard. One `[Peer]` per file; `PostUp`/`PreUp` and similar scripts are ignored. Windows: VPN mode with its own adapter; Android: behind the VPN service.

Verified: the client against the genuine WireGuard engine (`golang.zx2c4.com/wireguard`) over loopback: handshake and TCP through the tunnel. **Not verified:** a real server on the internet, IPv6-only endpoints.

## Hysteria 2

The CK.VPN panel's **Hysteria 2** tab hands out a `hy2://` link per account (also as a QR code); CK Client imports it like any other. Paste a `hysteria2://` (or `hy2://`) link with **Import** (clipboard) or scan its QR code:

    hysteria2://PASSWORD@host:port/?sni=example.com&insecure=0&obfs=salamander&obfs-password=...&pinSHA256=AA:BB:..&mport=20000-30000#name

Supported: password (`user:password` stays one string), `sni`, `insecure=1`, `obfs=salamander` / `gecko` with `obfs-password`, certificate pinning (`pinSHA256`), port hopping (`mport` or a port list in the address), `alpn`. It runs on the mihomo outbound (QUIC over UDP): TCP and UDP traffic go through the server, in VPN and proxy mode on Windows and behind the VPN service on Android. The server's **UDP** port must be open and the network must allow QUIC. Ping = time of a TCP connect through the server to a public address (Hysteria 2 has no TCP port to ping). Changing a Hysteria2 account = delete it and import the new link.

Verified: link parsing, and the client against mihomo's own Hysteria 2 server (sing-quic) over loopback: TCP through the tunnel with and without Salamander, the panel's link form (`hy2://user:password@host:443/?sni=..&insecure=1&pinSHA256=..`) with the right pin accepted and a wrong pin refused, a wrong password is refused at connect with a clear message, the engine end to end. **Not verified:** UDP flows, port hopping, `gecko`, bandwidth (`up`/`down`) settings, and a real Hysteria 2 server (`apernet/hysteria`) on the internet.

## Best connect (Home)

The **Best connect** button on the Home tab pings every profile first (same probes as "Ping all"), then connects to the one with the lowest ping. It needs the VPN to be disconnected, because the probes must not go through the tunnel. If no profile answers, nothing is connected and the list of results is shown.

## Older phones (`CK-Client-old-android.apk`)

Download: https://github.com/Sinakhani70/sshplus-panel/releases/download/ck-client-latest/CK-Client-old-android.apk


Same app, but it also carries the engine for two old CPU families: 32-bit Intel (x86) and ARMv5/v6 (armeabi), on top of the usual arm64, ARMv7 and x86_64. It is bigger (about 53 MB). Use it only if the normal `CK-Client.apk` says "not compatible" / "app not installed" on your device.

Limit that no APK can remove: the minimum is **Android 5.0 (API 21)**. The engine runs as a child process of the app, and only Android 5.0+ lets the VPN leave the app's own connections out of the tunnel (`addDisallowedApplication`); without it the engine's own traffic would loop back into the VPN. Android 4.x would need a different design. Not tested on a real old device.

## The panel's single link (v2.3.x)

One CK Client link / subscription from the panel can hold every protocol of an account set: `ssh://`, `vless://`, `hy2://`, Snell lines and, since panel v2.3.1, AmneziaWG / WireGuard accounts as `awg://BASE64URL(.conf)` lines. Windows and Android both import all of them in one go (the Android engine did not read `awg://` lines before; they were skipped silently). A link that holds only one AmneziaWG / WireGuard account is the plain `.conf` text and imports as before.
