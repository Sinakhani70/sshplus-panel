# AmneziaWG 3.1 in the panel

Obfuscated WireGuard over UDP, own interface `awg0`, subnet `10.77.0.0/24`. Opt-in: nothing is installed or opened until the buttons in the **AmneziaWG** tab are pressed.

## ⚠️ Prerequisite (important): kernel 6.7 or newer for the 3.1 profile
**Kernel version needed: 6.7 or newer.** Check the current one with `uname -r` (for example `5.15.0-204-generic` is kernel 5.15: not enough). The panel refuses the 3.1 profile on an older kernel.

Versions you get from Ubuntu (from memory, not verified: look at `apt-cache policy linux-generic-hwe-22.04` before installing): 22.04 with the HWE package usually gets 6.8; 24.04's default kernel is 6.8 and needs no upgrade; 20.04 has nothing above 5.15 (use the 2.0 profile).

If the kernel is older, either upgrade it **by hand and restart the server yourself, knowingly** (the panel never restarts the server), or use the 2.0 profile, which runs on the module that is already installed. A restart cuts SSH, Dropbear, Snell and the panel for 1-3 minutes: have your host's console at hand first (the old kernel stays in GRUB as a way back).

Kernel install commands for Ubuntu 22.04, in order:
```bash
uname -r; lsb_release -rs; apt-cache policy linux-generic-hwe-22.04 | head -3
apt-get update && apt-get install -y linux-generic-hwe-22.04 linux-headers-generic-hwe-22.04
NEW=$(ls /boot/vmlinuz-* | sed 's#/boot/vmlinuz-##' | sort -V | tail -1); echo "newest kernel: $NEW"; dkms autoinstall -k "$NEW"; dkms status | grep -i amnezia   # must show the module for $NEW; if not, do not restart
reboot
uname -r; modinfo amneziawg | head -3        # after the restart: 6.7 or newer, and the module is found
```
Then: AmneziaWG tab, profile 3.1, Enable. These commands were not run by me.

## What the panel does
- **Install**: `ppa:amnezia/ppa`, packages `amneziawg-dkms` + `amneziawg-tools` (`amneziawg` + tools if the first name does not exist), kernel headers for DKMS; every step is listed.
- **Enable**: picks a free random UDP port (10000-59999, never 51820/51821), writes `/etc/SSHPlus/awg0.conf`, starts `sshplus-awg` (a small script: `ip link add awg0 type amneziawg`, `awg setconf`, NAT, MTU 1280). Clients cannot reach each other or open new connections to the server itself.
- **Accounts** (one WireGuard peer each, made from the new-user form: type *AmneziaWG*): volume (GB), days, "no expiry", reset usage, new key. Bytes come from `awg show awg0 dump` every 10 s; an account over its volume or date is **removed from the interface** (and left out of the config file) and put back after a renewal. One key = one device: a second device needs a second account.
- **Downloads**: `.conf` (import in the AmneziaWG app), plain details, JSON.
- **🔍 connection test**: listens 10 s on the UDP port and reads the peer's state; it says *nothing arrived* (address/port/firewall), *packets arrive but the endpoint never changed* (S1-S4 / H1-H4 / HeaderProtectionKey differ), *endpoint changed but no handshake* (I1 / obfuscation / wrong key), *handshake fresh*, or *account over its limit*. The rules are the ones in the installer documentation below.

## Profiles
| | 3.1 (default) | 2.0 |
|---|---|---|
| Kernel / module | module of the third line, kernel >= 6.7 | any module that runs 2.0 |
| `HeaderProtectionKey` | yes, one random key per server, identical in every client | no |
| `ContentPaddingAddition` | `32-128` (one-sided) | no |
| `H1`-`H4` | `1`,`2`,`3`,`4` | random non-overlapping ranges within 5..2147483647 |
| `S3` / `S4` | from 12 / from 12 (never 16) | from 8 / from 4 (never 16) |
| `Jc` / `Jmin` / `Jmax` / `S1` / `S2` | 3-6 / 40-89 / Jmin+50..+250 / 15-150 / 15-150 (`S1+56 != S2`, `S3 != S2+28`) | same |
| `I1` | optional (tags `<b 0xHEX>` `<r N>` `<rc N>` `<rd N>` `<t>`), none by default | same |

`RandomTrailers` and `DisableCookies` (3.1) are never written: the first is two-sided and cuts off clients that lack it, the second drops flood protection.
Changing the profile or the parameters makes **every account import its config again** (a client with an old header key shows no error, it just never connects).
`Jc` is capped at 122 (amneziawg-go clients crash above that with one `I1`).

## Sources
- Key names and formats: `amnezia-vpn/amneziawg-tools` (`src/config.c`, `wg-quick/linux.bash`): `Jc Jmin Jmax S1-S4 H1-H4` (u32 ranges) `I1-I5` `HeaderProtectionKey` `ContentPaddingAddition` (u16 range) `RandomTrailers` `DisableCookies`; link type `amneziawg`; `awg show <if> dump|transfer|latest-handshakes`.
- Profile values, constraints, kernel rule and the diagnostics: the (third-party) `bivlked/amneziawg-installer` documentation (README / ADVANCED, protocol generations 2.0 and 3.1, release `v3.1.20260812`).

## Not verified
- Not run against a real AmneziaWG module or `amneziawg-go`: the build/run of third-party code was not possible in the build sandbox. Config generation, validation, accounting, enforcement and the verdict rules are unit-tested with simulated `awg` output; the install steps, `awg setconf` with these exact files and a real handshake have to be checked on the server.
- Client apps: the documentation says Android needs WG Tunnel or AmneziaWG, iPhone/Mac/Windows AmneziaWG, all with 3.1 support; the app version you have may only know 2.0 (then use the 2.0 profile).
- The Amnezia `vpn://` share link and QR codes are not generated (their format was not checked).

## Out route (tunnel)

An account can leave through server 2 instead of this server (create/edit form: **Out**). It needs the Tunnel tab to be set up first; while the tunnel is down these accounts do not connect (they never fall back to a direct exit), and removing the tunnel turns them into direct accounts. See the changelog of v1.9.28 for how AmneziaWG does it.
