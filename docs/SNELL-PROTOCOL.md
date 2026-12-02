# Snell versions: what differs, and what the panel does about it

Surge's own `snell-server` is closed source, so this comes from the two open source implementations that interoperate with it:
**open-snell** (`icpz/open-snell`, server for v1-v3) and **mihomo** (`MetaCubeX/mihomo`, `transport/snell/*.go`, `adapter/outbound/snell.go`).
Everything below that is not in those sources is marked *not verified*.

| | v1 | v2 | v3 | v4 | v5 | v6 |
|---|---|---|---|---|---|---|
| Record layer | AEAD, ChaCha20-Poly1305 | AEAD, AES-128-GCM | AEAD, AES-128-GCM | own record layer (7-byte header, frames of 1460, **256-511 random padding bytes in the first flight**) | **same as v4** (mihomo maps 5 to 4; v5's QUIC mode is not implemented there) | own record layer, PSK-derived traffic shaping, modes `default` / `unshaped` / `unsafe-raw` |
| Key derivation | Argon2id(psk, salt, t=3, m=8 KiB, p=1) -> key | same | same | same KDF (AES-128 key) | same | in `v6.go` (not read in detail) |
| UDP | no | no | yes | yes | yes | yes |
| Connection reuse | - | always (command `ConnectV2`) | optional | optional `reuse` | optional | optional |
| simple-obfs (tls / http) | yes | yes | yes | yes | yes | **no** (mihomo refuses "version 6 + obfs") |
| PSK rule | any | any | any | any | any | 12..255 bytes |
| Per-user identity | - | - | - | - | - | **ClientID** in the request header (<= 255 bytes) |
| Server available to the panel | open-snell v3.0.1 | open-snell v3.0.1 | open-snell v3.0.1 | Surge v4.1.1 | Surge v5.0.1 | Surge v6.0.0 (official download, amd64 / i386 / aarch64) |

## What the panel does with it
- **Clash / Stash YAML writes `version: 4` for a v5 key** (same wire protocol; mihomo accepts 5 but older cores reject it). Surge / Loon lines keep `version=5`.
- **v6 never gets obfs**: the key form refuses it, server configs and every download file leave it out.
- **Plain-details file** says whether UDP works (v3+), and that v5 is written as 4 for Clash-style cores.
- **Connection test (🔍)** reads the client's generation from the size of what it sent (obfs off only): a v4+ client opens with 256-511 padding bytes, a v1-v3 request is far smaller. If that disagrees with the key's version the panel says so. It is a heuristic from the open source clients, not a fact about Surge's own client.
- **v1-v3 are served by open-snell**, v4/v5 by Surge's server; the account wrapper starts the binary of the key's version.

## v6 (Surge server 6.0.0, from the release notes as quoted by third-party pages; the Surge page itself could not be fetched here)
- Download: `https://dl.nssurge.com/snell/snell-server-v6.0.0-linux-{amd64,i386,aarch64}.zip`. The Surge blog still calls v6 beta; other pages call 6.0.0 the release. Closed source.
- **Accepts v6 clients only** (5.x also accepted v4 clients). QUIC proxy mode is removed; new IPv4/IPv6 controls (`dns-ip-preference`, several listen addresses).
- Server key `mode`: `default` (traffic shaping + AES), `unshaped` (AES only), `unsafe-raw` (no encryption; not offered by the panel). Server and client mode must match; mihomo's client has a `mode` field for it.
- The panel writes `mode = ...` only when it is not `default`, and leaves the old `ipv6 = false` line out for v6 (not verified whether v6 still reads it).

## Field results (Surge's official servers v4.1.1 / v5.0.1, reference client mihomo, panel keys)
| combination | result |
|---|---|
| v3 (open-snell) + tls | works |
| v4 / v5, obfs off | works |
| v5 + http | works |
| v4 + tls, v5 + tls | **fails** (server logs `Decryption failed`, closes) |
| v5 + tls with an extra `obfs-host` line in the server config | fails too (the server starts with the line and it changes nothing) |
So obfs tls is refused for v4/v5 keys by the panel. Why Surge's server rejects it is unknown (no documentation was readable here).

## Not verified
- Surge's official server could not be run in the build sandbox, so none of the v4/v5 behaviour was tested against it; v5.0.1 should accept a v4 client if mihomo's "v5 == v4" is right.
- Whether Surge's official v6 server exists as a download, and its configuration keys (ClientID / per-user mode, `mode`).

## Out route (tunnel)

An account can leave through server 2 instead of this server (create/edit form: **Out**). It needs the Tunnel tab to be set up first; while the tunnel is down these accounts do not connect (they never fall back to a direct exit), and removing the tunnel turns them into direct accounts. See the changelog of v1.9.28 for how Snell does it.
