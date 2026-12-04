# Telegram MTProto proxy (Telemt)

Panel tab **✈️ MTProto**. MTProto only, with **Fake-TLS** (`ee…` links): no SOCKS5, no web proxy.

- Engine: [Telemt](https://github.com/telemt/telemt) (Rust). One process, one TCP port, **one secret per account**.
- **Volume, expiry and the simultaneous-IP limit are enforced by Telemt itself** (`user_data_quota`, `user_expirations`, `user_max_unique_ips`); the panel writes them into `/etc/telemt/telemt.toml` and changes them live through Telemt's control API on `127.0.0.1:9091` (the other accounts are not dropped).
- Steps: **Install Telemt** → **Enable (automatic)** (free port: 443, 8443, …; cover domain from the same site test Reality uses, or type one) → create accounts in the Users tab (type *Telegram MTProto*) → **Link** → open it in Telegram.
- The download comes from the project's GitHub releases; the project publishes no checksum, so the panel cannot verify it (it says so in the install log).
- Used traffic is what Telemt reports; the quota survives restarts through Telemt's own state file.

Not done: no In / Out (tunnel) choice for MTProto, no QR code. Not run against a real Telemt in this build: check one link in Telegram after the first account is created.
