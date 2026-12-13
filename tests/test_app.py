"""Unit tests for the pure helpers of panel/app.py (no root, no services needed).

run:  python3 -m unittest discover -s tests -v
"""
import base64
import importlib.util
import json
import os
import re
import shutil
from unittest import mock
import subprocess
import tempfile
import time
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
spec = importlib.util.spec_from_file_location("panel_app", os.path.join(ROOT, "panel", "app.py"))
app = importlib.util.module_from_spec(spec)
spec.loader.exec_module(app)


class PortMapping(unittest.TestCase):
    def test_free_ports_keep_their_number(self):
        self.assertEqual(app.rev_map_calc([442, 444], set()), {442: 442, 444: 444})

    def test_busy_port_is_moved_not_dropped(self):
        m = app.rev_map_calc([442, 444], {442})
        self.assertEqual(m[444], 444)
        self.assertNotEqual(m[442], 442)
        self.assertEqual(m[442], 10442)               # p + 10000 first

    def test_port_22_of_the_exit_server_is_never_used(self):
        self.assertNotIn(22, app.rev_map_calc([22, 2222], set()).values())

    def test_mapped_ports_never_collide(self):
        m = app.rev_map_calc([442, 10442, 444], {442, 10442})
        self.assertEqual(len(set(m.values())), len(m))
        self.assertTrue(set(m.values()).isdisjoint({442, 10442}))

    def test_unknown_listeners_are_tolerated(self):
        self.assertEqual(app.rev_map_calc([8443], None), {8443: 8443})


class SubscriptionLinks(unittest.TestCase):
    X = {"u": "shop1", "pw": "p@ss word", "host": "203.0.113.5", "db": [442, 444], "ssh": [22, 442]}

    def test_one_link_per_port_without_duplicates(self):
        links = app.ssh_uris(self.X)
        self.assertEqual(len(links), 3)                         # 442, 444, 22  (442 only once)
        self.assertTrue(all(l.startswith("ssh://shop1:") for l in links))

    def test_password_is_url_encoded(self):
        self.assertIn("p%40ss%20word", app.ssh_uris(self.X)[0])

    def test_remark_names_the_port(self):
        self.assertTrue(app.ssh_uris(self.X)[0].endswith("#CK.VPN-shop1-442"))

    def test_base64_userinfo_variant(self):
        import base64
        from urllib.parse import unquote, urlsplit
        u = urlsplit(app.ssh_uris(self.X, True)[0])
        self.assertEqual(base64.b64decode(unquote(u.username)).decode(), "shop1:p@ss word")


class Validation(unittest.TestCase):
    def test_tunnel_params_accepts_a_normal_request(self):
        p, err = app.tunnel_params({"host": "10.0.0.2", "port": 22, "user": "root", "pw": "x"})
        self.assertIsNone(err)
        self.assertEqual(p, ("10.0.0.2", 22, "root", "x"))

    def test_tunnel_params_rejects_option_injection_and_junk(self):
        for bad in ({"host": "-oProxyCommand=x"}, {"host": "a b"}, {"host": "ok", "port": 99999}, {"host": "ok", "user": "Root!"}, {"host": "ok", "pw": ""}):
            d = {"host": "10.0.0.2", "port": 22, "user": "root", "pw": "x"}
            d.update(bad)
            self.assertIsNotNone(app.tunnel_params(d)[1], bad)

    def test_account_names(self):
        for good in ("user1", "_x", "a-b_c"):
            self.assertTrue(app.NAME_RE.match(good), good)
        for bad in ("1user", "a b", "x" * 40, "a;b", "<img src=x>"):
            self.assertFalse(app.NAME_RE.match(bad), bad)

    def test_to_port(self):
        self.assertEqual(app.to_port("443"), 443)
        self.assertEqual(app.to_port("0"), 0)
        self.assertEqual(app.to_port("70000"), 0)
        self.assertEqual(app.to_port("abc"), 0)


class Formatting(unittest.TestCase):
    def test_fmt_bytes(self):
        self.assertEqual(app.fmt_bytes(0), "0 B")
        self.assertEqual(app.fmt_bytes(1536), "1.5 KB")
        self.assertEqual(app.fmt_bytes(5 * 1024 ** 3), "5.0 GB")

    def test_traffic_text(self):
        self.assertEqual(app.fmt_traffic(0), "0 MB")
        self.assertEqual(app.fmt_traffic(1073741824 * 2), "2.0 GB")
        self.assertEqual(app.fmt_traffic(5 * 1048576), "5.0 MB")


@unittest.skipUnless(app.HAVE_FERNET, "python3-cryptography not installed")
class Secrets(unittest.TestCase):
    def setUp(self):
        self._old = app.SECRETK
        self._tmp = tempfile.mkdtemp()
        app.SECRETK = os.path.join(self._tmp, "secret.key")
        app._FER[0] = None

    def tearDown(self):
        app.SECRETK = self._old
        app._FER[0] = None

    def test_encrypt_roundtrip_and_not_plaintext(self):
        e = app.enc("SecretPw1")
        self.assertTrue(e.startswith("enc:"))
        self.assertNotIn("SecretPw1", e)
        self.assertEqual(app.dec(e), "SecretPw1")

    def test_plaintext_is_passed_through(self):
        self.assertEqual(app.dec("old-plain"), "old-plain")

    def test_garbage_does_not_crash(self):
        self.assertEqual(app.dec("enc:not-a-token"), "")

    def test_key_file_is_private(self):
        app.enc("x")
        self.assertEqual(oct(os.stat(app.SECRETK).st_mode & 0o777), "0o600")

    def test_backup_rejects_foreign_data_and_wrong_passphrase(self):
        code, _ = app.restore_backup(b"not a backup at all", "abcdef")
        self.assertEqual(code, 400)
        salt = b"s" * 16
        fake = app.BK_MAGIC + salt + app.Fernet(app.bk_key("right-pass", salt)).encrypt(b"{}")
        code, r = app.restore_backup(fake, "wrong-pass")
        self.assertEqual((code, r["ok"]), (400, 0))


class ShellMatrix(unittest.TestCase):
    """account = type (direct/tunnel) x connection (both/normal/tls): the login shell encodes it"""
    def test_roundtrip_and_distinct(self):
        seen = set()
        for tm in ("direct", "tunnel"):
            for cx in ("both", "normal", "tls"):
                sh = app.shell_for(tm, cx)
                self.assertEqual(app.SHELL_OF[sh], (tm, cx))
                seen.add(sh)
        self.assertEqual(len(seen), 6)

    def test_old_accounts_keep_working_on_both(self):
        self.assertEqual(app.SHELL_OF[app.SHELL], ("direct", "both"))           # shells written by v1.2 - v1.6
        self.assertEqual(app.SHELL_OF[app.SHELL_T], ("tunnel", "both"))

    def test_junk_falls_back_to_direct_both(self):
        self.assertEqual(app.shell_for("x", "y"), app.SHELL)

    def test_is_tun(self):
        self.assertTrue(all(app.is_tun(app.shell_for("tunnel", c)) for c in ("both", "normal", "tls")))
        self.assertFalse(any(app.is_tun(app.shell_for("direct", c)) for c in ("both", "normal", "tls")))
        self.assertFalse(app.is_tun("/bin/bash"))

    def test_each_instance_serves_only_its_shells(self):
        d = tempfile.mkdtemp(); old = (app.SHELLS_DIR, app.ETC_SHELLS)
        try:
            app.SHELLS_DIR = d; app.ETC_SHELLS = os.path.join(d, "shells")
            open(app.ETC_SHELLS, "w").write("/bin/sh\n/bin/bash\n" + "\n".join(app.SHELLS.values()) + "\n")
            app.tls_shell_files()
            got = {k: set(open(os.path.join(d, "shells." + k)).read().split()) for k in ("direct", "tunnel", "tlsd", "tlst", "game")}
        finally:
            app.SHELLS_DIR, app.ETC_SHELLS = old
        W = app.shell_for
        self.assertEqual(got["direct"] & set(app.SHELLS.values()), {W("direct", "both"), W("direct", "normal"), W("direct", "all")})
        self.assertEqual(got["tunnel"] & set(app.SHELLS.values()), {W("tunnel", "both"), W("tunnel", "normal")})
        self.assertEqual(got["tlsd"] & set(app.SHELLS.values()), {W("direct", "both"), W("direct", "tls"), W("direct", "all")})
        self.assertEqual(got["game"] & set(app.SHELLS.values()), {W("direct", "game"), W("direct", "all")})        # the "normal + TLS + game" account reaches the game port too
        self.assertEqual(got["tlst"] & set(app.SHELLS.values()), {W("tunnel", "both"), W("tunnel", "tls")})
        self.assertTrue(all("/bin/sh" in v for v in got.values()))


class TlsLinks(unittest.TestCase):
    X = {"u": "u1", "pw": "p w", "host": "1.2.3.4", "db": [442], "ssh": [22], "cx": "both",
         "tls": {"host": "vpn.example.com", "ports": [443], "sni": "vpn.example.com", "insecure": False}}

    def test_plain_and_tls_links_for_both(self):
        links = app.ssh_uris(self.X)
        self.assertEqual(len(links), 3)
        self.assertIn("ssh://u1:p%20w@1.2.3.4:442#CK.VPN-u1-442", links)
        self.assertIn("ssh://u1:p%20w@vpn.example.com:443?security=tls&sni=vpn.example.com#CK.VPN-u1-TLS-443", links)

    def test_self_signed_asks_for_allow_insecure(self):
        x = dict(self.X, tls={"host": "1.2.3.4", "ports": [443, 2096], "sni": "", "insecure": True})
        tls = [l for l in app.ssh_uris(x) if "security=tls" in l]
        self.assertEqual(len(tls), 2)
        self.assertTrue(all("allowInsecure=1" in l and "sni=" not in l for l in tls))
        x["tls"]["sni"] = "d.example.com"                                    # a domain but still a self-signed certificate
        self.assertTrue(all("sni=d.example.com" in l and "allowInsecure=1" in l for l in [l for l in app.ssh_uris(x) if "security=tls" in l]))

    def test_tls_only_account_gets_no_plain_link(self):
        x = dict(self.X, cx="tls", db=[], ssh=[])
        links = app.ssh_uris(x)
        self.assertEqual(len(links), 1); self.assertIn("security=tls", links[0])
        self.assertIn("security=tls", app.ssh_uri(x))                 # QR / single link follows

    def test_no_tls_key_means_old_behaviour(self):
        x = {k: v for k, v in self.X.items() if k != "tls"}
        self.assertEqual(len(app.ssh_uris(x)), 2)
        self.assertNotIn("security=tls", app.ssh_uri(x))

    def test_base64_userinfo_variant_also_for_tls(self):
        import base64
        from urllib.parse import unquote, urlsplit
        l = [l for l in app.ssh_uris(self.X, True) if "security=tls" in l][0]
        self.assertEqual(base64.b64decode(unquote(urlsplit(l).username)).decode(), "u1:p w")


class TlsConfig(unittest.TestCase):
    def setUp(self):
        self.t = tempfile.mkdtemp()
        self.old = {k: getattr(app, k) for k in ("TLSC", "STUN_CONF", "CERT", "CKEY", "PORTS", "CFG", "BV", "listen_ports", "sshd_ports", "cmd", "have", "cert_meta", "ufw_open", "ensure_cert", "tls_shell_files", "_run")}
        app.TLSC = self.t + "/tls.json"; app.STUN_CONF = self.t + "/stunnel.conf"; app.CERT = self.t + "/c.crt"; app.CKEY = self.t + "/c.key"
        app.PORTS = self.t + "/ports.json"; app.CFG = self.t + "/panel.json"; app.BV = self.t + "/bv.conf"
        with open(app.PORTS, "w") as f: json.dump({"ssh": 22, "ssh2": 2222, "db": [442, 444], "tdb": [2087]}, f)
        app.listen_ports = lambda: {}; app.sshd_ports = lambda: {22, 2222}; app.cmd = lambda *a, **k: (0, "", "")
        app.have = lambda n: True; app.ufw_open = lambda p: "none"; app.ensure_cert = lambda: True; app.tls_shell_files = lambda: None
        app._run = lambda *a, **k: (0, "", "")

    def tearDown(self):
        for k, v in self.old.items(): setattr(app, k, v)

    def test_defaults_are_off(self):
        c = app.tls_cfg()
        self.assertFalse(c["on"]); self.assertEqual((c["ports"], c["tports"], c["mode"]), ([443], [8843], "self"))

    def test_ports_cannot_collide_with_other_listeners(self):
        for bad in (442, 2087, 2222, 22, 80, 2053, 7300, 7301):                    # dropbear, tunnel dropbear, sshd, panel, udpgw
            c, r = app.tls_apply({"on": False, "ports": [bad], "tports": [8843]})
            self.assertEqual(c, 400, bad)
        app.listen_ports = lambda: {8080: {"nginx"}}
        self.assertEqual(app.tls_apply({"on": False, "ports": [8080], "tports": [8843]})[0], 400)       # held by another program
        app.listen_ports = lambda: {8443: {"stunnel"}}
        self.assertEqual(app.tls_apply({"on": False, "ports": [8443], "tports": [8843]})[0], 200)       # our own front may keep its port

    def test_normal_and_tunnel_ports_are_distinct(self):
        c, r = app.tls_apply({"on": False, "ports": [443, 8843], "tports": [8843, 9444]})
        self.assertEqual(c, 200)
        cfg = app.tls_cfg(); self.assertEqual((cfg["ports"], cfg["tports"]), ([443, 8843], [9444]))
        self.assertEqual(r["dropped"], ["8843"])

    def test_both_kinds_need_a_port(self):
        self.assertEqual(app.tls_apply({"on": False, "ports": [], "tports": [8843]})[0], 400)
        self.assertEqual(app.tls_apply({"on": False, "ports": [443], "tports": []})[0], 400)

    def test_domain_is_validated(self):
        self.assertEqual(app.tls_apply({"on": False, "domain": "bad domain;rm"})[0], 400)
        app.cert_meta = lambda: {"self": True}                                   # a domain alone does not make the certificate trusted
        self.assertEqual(app.tls_apply({"on": False, "domain": "VPN.Example.com"})[0], 200)
        self.assertEqual((app.tls_cfg()["domain"], app.tls_cfg()["mode"]), ("vpn.example.com", "self"))
        app.cert_meta = lambda: {"self": False}
        app.tls_apply({"on": False, "domain": "vpn.example.com"}); self.assertEqual(app.tls_cfg()["mode"], "own")
        app.tls_apply({"on": False, "domain": ""}); self.assertEqual(app.tls_cfg()["mode"], "self")

    def test_stunnel_config(self):
        app.stunnel_write(app.tls_cfg())
        with open(app.STUN_CONF) as f: t = f.read()
        n = app.TLS_BACKENDS
        d = "".join("connect = 127.0.0.1:%d\n" % (40100 + i) for i in range(n)); tt = "".join("connect = 127.0.0.1:%d\n" % (40120 + i) for i in range(n))
        self.assertIn("[tls-d-443]\naccept = 0.0.0.0:443\n" + d + "failover = rr", t)        # round-robin over several Dropbear processes
        self.assertIn("[tls-t-8843]\naccept = 0.0.0.0:8843\n" + tt + "failover = rr", t)
        self.assertIn("cert = " + app.CERT, t); self.assertIn("sslVersionMin = TLSv1.2", t)
        self.assertEqual(oct(os.stat(app.STUN_CONF).st_mode & 0o777), "0o600")

    def test_backend_ports_move_if_something_else_listens(self):
        app.listen_ports = lambda: {40103: {"python3"}}                           # inside the first block
        bd, bt = app.tls_backends(app.tls_cfg())
        self.assertNotEqual(bd, 40100)
        self.assertTrue(set(range(bd, bd + app.TLS_BACKENDS)).isdisjoint(range(bt, bt + app.TLS_BACKENDS)))
        app.listen_ports = lambda: {40103: {"dropbear"}}                          # our own instance: keep
        self.assertEqual(app.tls_backends(app.tls_cfg()), (40100, 40120))

    def test_other_features_keep_away_from_tls_ports(self):
        self.assertEqual(app.tls_taken(), {443, 8843} | set(range(40100, 40106)) | set(range(40120, 40126)))


class FreeDomains(unittest.TestCase):
    def test_names_built_from_the_ip(self):
        self.assertEqual(app.free_name("sslip", "1.2.3.4", {}), "1-2-3-4.sslip.io")
        self.assertEqual(app.free_name("nip", "10.0.0.9", {}), "10-0-0-9.nip.io")
        self.assertEqual(app.free_name("custom", "1.2.3.4", {"suffix": "wild.test"}), "1-2-3-4.wild.test")
        self.assertEqual(app.free_name("duckdns", "1.2.3.4", {"duckname": "abc"}), "abc.duckdns.org")
        self.assertEqual(app.free_name("nope", "1.2.3.4", {}), "")

    def test_domain_syntax(self):
        for good in ("vpn.example.com", "1-2-3-4.sslip.io", "a.b.co"):
            self.assertTrue(app.DOM_RE.match(good), good)
        for bad in ("localhost", "a b.com", "x.com;ls", "-a.com", "a..com", "x" * 70 + ".com", "$(id).com", "a.com\n"):    # "\n": `$` would let it through
            self.assertFalse(app.DOM_RE.match(bad), bad)
        self.assertFalse(app.MAIL_RE.match("a@b.co\n"))
        self.assertFalse(app.DUCKTOK_RE.match("aaaaaaaa\n"))

    def test_issue_request_validation(self):
        old = (app.TLSC, app.TJ["run"]); app.TLSC = tempfile.mkdtemp() + "/t.json"
        try:
            for body in ({"mode": "x"}, {"mode": "own", "domain": "no domain"}, {"mode": "own", "domain": "a.example.com", "email": "bad mail"},
                         {"mode": "free", "prov": "zzz"}, {"mode": "free", "prov": "custom", "suffix": "bad suffix"},
                         {"mode": "free", "prov": "duckdns", "duckname": "x", "duck": "not-a-token"}, {"mode": "free", "prov": "duckdns", "duckname": "A B", "duck": "aaaaaaaa-1111"}):
                self.assertEqual(app.tls_issue_start(body)[0], 400, body)
            self.assertFalse(app.TJ["run"])                                   # nothing was started
        finally:
            app.TLSC, app.TJ["run"] = old

    def test_duckdns_update_answers(self):
        import threading
        from http.server import BaseHTTPRequestHandler, HTTPServer
        seen = []
        class H(BaseHTTPRequestHandler):
            def log_message(s, *a): pass
            def do_GET(s):
                seen.append(s.path); b = b"OK" if "token=good-token-1" in s.path else b"KO"
                s.send_response(200); s.send_header("Content-Length", str(len(b))); s.end_headers(); s.wfile.write(b)
        srv = HTTPServer(("127.0.0.1", 0), H); threading.Thread(target=srv.serve_forever, daemon=True).start()
        old = app.DUCK_URL; app.DUCK_URL = "http://127.0.0.1:%d/update" % srv.server_address[1]
        try:
            self.assertTrue(app.duck_update("myname", "good-token-1", "1.2.3.4")[0])
            self.assertFalse(app.duck_update("myname", "bad-token-22", "1.2.3.4")[0])
            self.assertIn("domains=myname&token=good-token-1&ip=1.2.3.4", seen[0])
        finally:
            app.DUCK_URL = old; srv.shutdown()

    def test_wait_dns_stops_when_the_name_resolves(self):
        old = app.dns_ips
        try:
            app.dns_ips = lambda h: ["1.2.3.4"]; self.assertEqual(app.wait_dns("x.example.com", "1.2.3.4", 5), ["1.2.3.4"])
            app.dns_ips = lambda h: []; self.assertEqual(app.wait_dns("x.example.com", "1.2.3.4", 0), [])
        finally:
            app.dns_ips = old


class TlsExtras(unittest.TestCase):
    def setUp(self):
        self.t = tempfile.mkdtemp()
        self.old = {k: getattr(app, k) for k in ("TLSC", "STUNLOG", "PORTS", "CFG", "cmd", "have", "ufw_open", "ensure_cert", "tls_shell_files", "listen_ports", "sshd_ports", "STUN_CONF", "TLSFW")}
        app.TLSC = self.t + "/tls.json"; app.STUNLOG = self.t + "/stunnel.log"; app.PORTS = self.t + "/ports.json"; app.CFG = self.t + "/panel.json"; app.STUN_CONF = self.t + "/st.conf"; app.TLSFW = self.t + "/nofw"
        with open(app.PORTS, "w") as f: json.dump({"ssh": 22, "ssh2": 2222, "db": [442], "tdb": [2087]}, f)
        app.cmd = lambda *a, **k: (0, "", ""); app.have = lambda n: True; app.ufw_open = lambda p: "none"; app.ensure_cert = lambda: True
        app.tls_shell_files = lambda: None; app.listen_ports = lambda: {}; app.sshd_ports = lambda: {22}

    def tearDown(self):
        for k, v in self.old.items(): setattr(app, k, v)
        app._CIP["t"] = 0.0

    def test_per_ip_limit_is_validated_and_stored(self):
        self.assertEqual(app.tls_cfg()["perip"], 100)
        self.assertEqual(app.tls_apply({"on": False, "perip": 0})[0], 200); self.assertEqual(app.tls_cfg()["perip"], 0)
        self.assertEqual(app.tls_apply({"on": False, "perip": "25"})[0], 200); self.assertEqual(app.tls_cfg()["perip"], 25)
        for bad in ("abc", -1, 10001, "1.5"): self.assertEqual(app.tls_apply({"on": False, "perip": bad})[0], 400, bad)
        self.assertEqual(app.tls_cfg()["perip"], 25)                                    # refused values change nothing

    def test_limit_change_does_not_restart_the_front(self):
        calls = []
        app.listen_ports = lambda: {p: {"stunnel" if p in (443, 8843) else "dropbear"} for p in list(range(40000, 40300)) + [443, 8843]}   # our own programs are listening
        app.cmd = lambda c, *a, **k: (calls.append(list(c)) or (0, "active", ""))
        app.tls_apply({"on": True, "ports": [443], "tports": [8843]})
        self.assertTrue(any(c[:2] == ["systemctl", "restart"] for c in calls))          # switching on starts it
        calls.clear()
        app.tls_apply({"perip": 7})
        self.assertFalse(any(c[:2] == ["systemctl", "restart"] for c in calls), calls)   # sessions keep running

    def test_client_addresses_come_from_the_stunnel_log(self):
        with open(app.STUNLOG, "w") as f:
            f.write("""2026.11.19 09:47:23 LOG5[3]: Service [tls-d-443] accepted connection from 203.0.113.7:51000
2026.11.19 09:47:23 LOG5[4]: Service [tls-d-443] accepted connection from 2001:db8::5:52000
2026.11.19 09:47:23 LOG5[3]: s_connect: connected 127.0.0.1:40102
2026.11.19 09:47:23 LOG5[3]: Service [tls-d-443] connected remote server from 127.0.0.1:44346
2026.11.19 09:47:24 LOG5[4]: Service [tls-d-443] connected remote server from 127.0.0.1:44350
2026.11.19 09:47:25 LOG5[9]: Service [tls-d-443] connected remote server from 127.0.0.1:44360
""")
        self.assertEqual(app.tls_client_ips(), {44346: "203.0.113.7", 44350: "2001:db8::5"})   # [9] has no matching accept line: ignored

    def test_missing_or_garbled_log_is_harmless(self):
        self.assertEqual(app.tls_client_ips(), {}); app._CIP["t"] = 0.0
        with open(app.STUNLOG, "wb") as f: f.write(b"\xff\xfe not a log \x00")
        self.assertEqual(app.tls_client_ips(), {})

    def test_log_is_trimmed_when_big(self):
        with open(app.STUNLOG, "wb") as f: f.truncate(9 * 1048576)
        app.stunnel_log_trim(); self.assertEqual(os.path.getsize(app.STUNLOG), 0)

    def test_manual_details_for_apps(self):
        x = {"u": "u1", "pw": "pw", "tls": {"host": "vpn.example.com", "ports": [443, 2096], "sni": "vpn.example.com", "insecure": False}}
        t = app.tls_manual_text(x)
        self.assertIn("TLS port(s): 443, 2096", t); self.assertIn("SNI: vpn.example.com", t); self.assertIn("Allow untrusted certificate: no", t)
        self.assertIn('ProxyCommand="openssl s_client -quiet -connect vpn.example.com:443 -servername vpn.example.com"', t)
        x["tls"].update({"sni": "", "insecure": True, "host": "1.2.3.4"})
        t = app.tls_manual_text(x); self.assertIn("yes (self-signed)", t); self.assertNotIn("-servername", t)
        self.assertEqual(app.tls_manual_text({"u": "u1", "pw": "pw", "tls": None}), "")


class SecurityHardening(unittest.TestCase):
    def test_anchors_refuse_trailing_newline(self):
        for rx, ok in ((app.NAME_RE, "alice"), (app.HOST_RE, "1.2.3.4"), (app.TUSER_RE, "root"), (app.IP_RE, "10.0.0.1")):
            self.assertTrue(rx.match(ok)); self.assertIsNone(rx.match(ok + "\n"))
        self.assertIsNone(app.sub_find("a" * 24 + "\n"))

    def test_request_length_is_checked_before_reading(self):
        self.assertEqual(app.req_len("12", "/api/login"), (12, 0))
        self.assertEqual(app.req_len(None, "/api/login"), (0, 0))
        self.assertEqual(app.req_len("-1", "/api/login"), (0, 400))
        self.assertEqual(app.req_len("abc", "/api/login"), (0, 400))
        self.assertEqual(app.req_len(str(2 << 20), "/api/login"), (0, 413))
        self.assertEqual(app.req_len(str(2 << 20), "/api/restore"), (2 << 20, 0))
        self.assertEqual(app.req_len(str(64 << 20), "/api/restore"), (0, 413))

    def test_allowlist(self):
        self.assertTrue(app.ip_allowed("8.8.8.8", []))
        al = app.allow_parse(["203.0.113.7", " 10.0.0.0/8 ", "203.0.113.7", "", "2001:db8::/32"])
        self.assertEqual(al, ["203.0.113.7/32", "10.0.0.0/8", "2001:db8::/32"])
        self.assertTrue(app.ip_allowed("10.1.2.3", al)); self.assertTrue(app.ip_allowed("203.0.113.7", al))
        self.assertFalse(app.ip_allowed("203.0.113.8", al)); self.assertFalse(app.ip_allowed("not-an-ip", al))
        self.assertTrue(app.ip_allowed("::ffff:10.1.2.3", al))                         # IPv4 seen through a dual-stack socket
        with self.assertRaises(ValueError): app.allow_parse(["1.2.3.4; rm -rf /"])
        with self.assertRaises(ValueError): app.allow_parse(["10.0.0.%d" % i for i in range(60)])

    def test_allowlist_cannot_lock_out_the_caller(self):
        with tempfile.TemporaryDirectory() as d:
            old = app.CFG; app.CFG = os.path.join(d, "panel.json")
            try:
                c, r = app.allow_save({"list": "203.0.113.9"}, "198.51.100.1"); self.assertEqual(c, 400); self.assertFalse(os.path.exists(app.CFG))
                c, r = app.allow_save({"list": "203.0.113.9, 198.51.100.0/24"}, "198.51.100.1"); self.assertEqual(c, 200)
                self.assertEqual(json.load(open(app.CFG))["allow"], ["203.0.113.9/32", "198.51.100.0/24"])
                c, r = app.allow_save({"list": []}, "198.51.100.1"); self.assertEqual((c, json.load(open(app.CFG))["allow"]), (200, []))
            finally: app.CFG = old

    def test_prune_auth(self):
        app.TOK.clear(); app.FAIL.clear(); now = time.time()
        app.TOK.update({"old": now - 5, "new": now + 500}); app.FAIL.update({"1.1.1.1": [now - 400], "2.2.2.2": [now - 10]})
        app.prune_auth()
        self.assertEqual(list(app.TOK), ["new"]); self.assertEqual(list(app.FAIL), ["2.2.2.2"])
        app.TOK.clear(); app.FAIL.clear()


class CertificateFlow(unittest.TestCase):
    def setUp(self):
        self.d = tempfile.TemporaryDirectory(); d = self.d.name
        self.keep = {n: getattr(app, n) for n in ("CERT", "CKEY", "TLSC", "CERT_RELOAD", "cmd", "tls_reload")}
        app.CERT, app.CKEY, app.TLSC, app.CERT_RELOAD = (os.path.join(d, n) for n in ("panel.crt", "panel.key", "tls.json", "cert.reload"))
        app.cmd = lambda c, *a, **k: (0, "", ""); app.tls_reload = lambda: None
        self.live = os.path.join(d, "live"); os.makedirs(self.live)
        for name in ("lab.example", "lab.example-staging"):
            ld = os.path.join(self.live, name); os.makedirs(ld)
            subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", "/CN=" + name, "-keyout", ld + "/privkey.pem", "-out", ld + "/fullchain.pem"], capture_output=True)
    def tearDown(self):
        for n, v in self.keep.items(): setattr(app, n, v)
        self.d.cleanup()
    def installed(self): return open(app.CERT).read()
    def test_only_the_installed_lineage_may_replace_the_certificate(self):
        json.dump({"domain": "lab.example", "mode": "own", "staging": False, "lineage": "lab.example"}, open(app.TLSC, "w"))
        prod = os.path.join(self.live, "lab.example"); stg = os.path.join(self.live, "lab.example-staging")
        self.assertEqual(app.cli_cert_renewed(stg), 0); self.assertFalse(os.path.exists(app.CERT))        # a leftover staging lineage is ignored
        self.assertEqual(app.cli_cert_renewed(prod), 0); self.assertEqual(self.installed(), open(prod + "/fullchain.pem").read().strip() + "\n")
        self.assertTrue(os.path.exists(app.CERT_RELOAD))                                                  # asks the panel to reload, never restarts it
        self.assertEqual(app.cli_cert_renewed("/etc/letsencrypt/live/other.example"), 0)
    def test_staging_certificate_is_kept_up_to_date_when_it_is_the_installed_one(self):
        json.dump({"domain": "lab.example", "mode": "own", "staging": True, "lineage": "lab.example-staging"}, open(app.TLSC, "w"))
        self.assertEqual(app.tls_lineage(app.tls_cfg()), "lab.example-staging")
        self.assertEqual(app.cli_cert_renewed(os.path.join(self.live, "lab.example")), 0); self.assertFalse(os.path.exists(app.CERT))
        self.assertEqual(app.cli_cert_renewed(os.path.join(self.live, "lab.example-staging")), 0); self.assertTrue(os.path.exists(app.CERT))
    def test_lineage_falls_back_to_the_flag_for_older_installs_and_is_ignored_when_foreign(self):
        json.dump({"domain": "a.example", "staging": True}, open(app.TLSC, "w")); self.assertEqual(app.tls_lineage(app.tls_cfg()), "a.example-staging")
        json.dump({"domain": "a.example", "staging": False, "lineage": "evil.example"}, open(app.TLSC, "w")); self.assertEqual(app.tls_lineage(app.tls_cfg()), "a.example")
        json.dump({}, open(app.TLSC, "w")); self.assertEqual(app.tls_lineage(app.tls_cfg()), "")
    def test_reload_flag_is_consumed(self):
        open(app.CERT_RELOAD, "w").close(); app.cert_reload_check(); self.assertFalse(os.path.exists(app.CERT_RELOAD))
    def test_email_cannot_look_like_an_option_and_aaaa_check(self):
        self.assertIsNone(app.MAIL_RE.match("-x@example.com")); self.assertIsNone(app.MAIL_RE.match("--staging@example.com")); self.assertTrue(app.MAIL_RE.match("me@example.com"))
        self.assertTrue(app.aaaa_mismatch(["2001:db8::1"], {"2001:db8::2"})); self.assertFalse(app.aaaa_mismatch(["2001:db8::1"], {"2001:db8::1"}))
        self.assertFalse(app.aaaa_mismatch([], {"2001:db8::2"}))


class UdpCapture(unittest.TestCase):
    @staticmethod
    def frame(src, dst, sp, dp, payload=b"x" * 20, eth=True, proto=17, flags=0, ttl=64):
        import struct, socket as so
        udp = struct.pack(">HHHH", sp, dp, 8 + len(payload), 0) + payload
        ip = struct.pack(">BBHHHBBH4s4s", 0x45, 0, 20 + len(udp), 1, flags, ttl, proto, 0, so.inet_aton(src), so.inet_aton(dst)) + udp
        return (b"\0" * 12 + b"\x08\x00" + ip) if eth else ip
    L = {"10.0.0.1"}
    def test_directions_and_sizes(self):
        f = self.frame("10.0.0.1", "9.9.9.9", 40000, 7000, b"y" * 100)
        self.assertEqual(app.parse_udp_frame(f, 1, 0x0800, 4, self.L), ("out", "9.9.9.9", 7000, 40000, 100))
        g = self.frame("9.9.9.9", "10.0.0.1", 7000, 40000, b"z" * 30)
        self.assertEqual(app.parse_udp_frame(g, 1, 0x0800, 0, self.L), ("in", "9.9.9.9", 7000, 40000, 30))
    def test_raw_ip_interfaces_and_noise_are_handled(self):
        f = self.frame("10.0.0.1", "9.9.9.9", 1, 2, eth=False)
        self.assertEqual(app.parse_udp_frame(f, 65534, 0x0800, 4, self.L)[:2], ("out", "9.9.9.9"))        # tun-like: starts with the IP header
        self.assertIsNone(app.parse_udp_frame(self.frame("10.0.0.1", "9.9.9.9", 1, 2, proto=6), 1, 0x0800, 4, self.L))   # TCP
        self.assertIsNone(app.parse_udp_frame(self.frame("10.0.0.1", "9.9.9.9", 1, 2, flags=0x00b9), 1, 0x0800, 4, self.L))  # fragment
        self.assertIsNone(app.parse_udp_frame(self.frame("9.9.9.9", "10.0.0.1", 1, 2), 1, 0x0800, 4, self.L))   # not our own packet
        self.assertIsNone(app.parse_udp_frame(self.frame("1.1.1.1", "2.2.2.2", 1, 2), 1, 0x0800, 0, self.L))    # forwarded, neither end is us
        self.assertIsNone(app.parse_udp_frame(b"\x00" * 5, 1, 0x0800, 4, self.L)); self.assertIsNone(app.parse_udp_frame(b"", 65534, 0x0800, 4, self.L))
        self.assertIsNone(app.parse_udp_frame(self.frame("10.0.0.1", "9.9.9.9", 1, 2), 1, 0x86dd, 4, self.L))   # IPv6 ethertype


class UdpFlows(unittest.TestCase):
    CT = """ipv4     2 udp      17 28 src=10.60.0.1 dst=203.0.113.9 sport=43222 dport=9998 src=203.0.113.9 dst=10.60.0.1 sport=9998 dport=43222 mark=0 zone=0 use=2
ipv4     2 udp      17 25 src=10.60.0.1 dst=198.51.100.7 sport=38108 dport=27015 [UNREPLIED] src=198.51.100.7 dst=10.60.0.1 sport=27015 dport=38108 mark=0 zone=0 use=2
ipv4     2 udp      17 29 src=10.60.0.1 dst=8.8.8.8 sport=1111 dport=53 src=8.8.8.8 dst=10.60.0.1 sport=53 dport=1111 mark=0 zone=0 use=2
ipv4     2 udp      17 27 src=192.168.5.5 dst=203.0.113.9 sport=1 dport=9999 src=203.0.113.9 dst=192.168.5.5 sport=9999 dport=1 mark=0 zone=0 use=2
ipv4     2 tcp      6 431999 ESTABLISHED src=10.60.0.1 dst=1.2.3.4 sport=5 dport=443 src=1.2.3.4 dst=10.60.0.1 sport=443 dport=5 [ASSURED] mark=0 zone=0 use=2
ipv4     2 udp      17 20 src=10.60.0.1 dst=10.60.0.1 sport=7 dport=8 src=10.60.0.1 dst=10.60.0.1 sport=8 dport=7 mark=0 zone=0 use=2
"""
    def test_replied_and_unreplied_flows(self):
        r = app.udp_flows(self.CT, {"10.60.0.1", "127.0.0.1"})
        self.assertEqual(r["n"], 2); self.assertEqual(r["unreplied"], 1)          # DNS, TCP, a foreign source and a flow to ourselves are not game traffic
        self.assertEqual([(x["dst"], x["port"], x["replied"]) for x in r["rows"]], [("203.0.113.9", 9998, True), ("198.51.100.7", 27015, False)])
        self.assertEqual(app.udp_flows("", {"10.60.0.1"})["n"], 0)

    def test_limit_and_order(self):
        many = "".join("ipv4 2 udp 17 %d src=10.0.0.1 dst=9.9.9.%d sport=1 dport=%d src=9.9.9.%d dst=10.0.0.1 sport=%d dport=1\n" % (i, i % 250, 1000 + i, i % 250, 1000 + i) for i in range(1, 100))
        r = app.udp_flows(many, {"10.0.0.1"}, limit=5)
        self.assertEqual((r["n"], len(r["rows"])), (99, 5)); self.assertEqual(r["rows"][0]["ttl"], 99)


class UdpgwMtu(unittest.TestCase):
    def test_default_mtu_is_1500_and_the_range_is_wide(self):
        with tempfile.TemporaryDirectory() as d:
            keep = {n: getattr(app, n) for n in ("BV", "PORTS", "cmd", "sshd_ports", "tls_taken", "rjson")}
            app.BV = os.path.join(d, "badvpn.conf"); app.PORTS = os.path.join(d, "ports.json")
            app.cmd = lambda c, *a, **k: (0, "", ""); app.sshd_ports = lambda: {22}; app.tls_taken = lambda: set()
            try:
                def mtu(body):
                    c, r = app.save_bv(dict({"p": 7300}, **body)); self.assertEqual(c, 200, r)
                    return int(dict(l.split("=") for l in open(app.BV).read().split())["UDP_MTU"])
                self.assertEqual(mtu({}), 1500)                    # games send datagrams up to ~1472 bytes: a smaller limit resets the whole UDPGW session
                self.assertEqual(mtu({"m": 1200}), 1200); self.assertEqual(mtu({"m": 9000}), 9000)
                self.assertEqual(mtu({"m": 100}), 576); self.assertEqual(mtu({"m": 99999}), 9000)
            finally:
                for n, v in keep.items(): setattr(app, n, v)


class TransferTest(unittest.TestCase):
    def test_blob_size_is_clamped_and_rate_limited(self):
        app.NETRL.clear()
        self.assertEqual(len(app.net_blob("1.2.3.4", {"n": ["4096"]})), 4096)
        self.assertEqual(len(app.net_blob("1.2.3.4", {"n": ["99999999"]})), 262144)
        self.assertEqual(len(app.net_blob("1.2.3.4", {"n": ["0"]})), 1)
        self.assertEqual(len(app.net_blob("1.2.3.4", {"n": ["abc"]})), 1024)
        self.assertEqual(len(app.net_blob("1.2.3.4", {})), 1024)
        for _ in range(120): app.net_blob("5.6.7.8", {"n": ["1"]})
        self.assertIsNone(app.net_blob("5.6.7.8", {"n": ["1"]})); self.assertIsNotNone(app.net_blob("9.9.9.9", {"n": ["1"]}))
        self.assertNotEqual(app.net_blob("1.1.1.1", {"n": ["64"]}), app.net_blob("1.1.1.1", {"n": ["64"]}))   # random: a compressing middlebox cannot shrink it
        app.NETRL.clear()
        self.assertLess(len(app.NET_PAGE), 6000)                                                         # the test page itself must be tiny


class ConnectionLimit(unittest.TestCase):
    def test_extra_devices_are_cut_oldest_stay(self):
        sip = {10: "1.1.1.1", 11: "1.1.1.1", 12: "1.1.1.1", 20: "2.2.2.2", 30: "3.3.3.3", 31: "3.3.3.3"}
        start = {10: 100, 11: 105, 12: 110, 20: 200, 30: 300, 31: 301}
        vic, dips = app.limit_victims(list(sip), 2, sip, start)
        self.assertEqual(sorted(vic), [30, 31]); self.assertEqual(dips, ["3.3.3.3"])        # the working devices are untouched, the newest IP goes
        self.assertEqual(app.limit_victims(list(sip), 3, sip, start), ([], []))
        self.assertEqual(app.limit_victims(list(sip), 1, sip, start)[1], ["2.2.2.2", "3.3.3.3"])
        self.assertEqual(len(app.limit_groups(list(sip), sip)), 3)                          # three devices, six connections

    def test_pid_numbers_do_not_decide_who_is_oldest(self):
        sip = {5: "9.9.9.9", 900: "8.8.8.8"}                                               # a low pid can belong to the newer session (pid wrap)
        vic, dips = app.limit_victims([5, 900], 1, sip, {5: 500, 900: 50})
        self.assertEqual((vic, dips), ([5], ["9.9.9.9"]))

    def test_unknown_addresses_count_one_by_one(self):
        sip = {1: "", 2: "", 3: "4.4.4.4"}
        self.assertEqual(len(app.limit_groups([1, 2, 3], sip)), 3)
        vic, dips = app.limit_victims([1, 2, 3], 2, sip, {1: 10, 2: 20, 3: 30})
        self.assertEqual((vic, dips), ([3], ["4.4.4.4"]))
        vic, dips = app.limit_victims([1, 2], 1, {1: "", 2: ""}, {1: 10, 2: 20}); self.assertEqual((vic, dips), ([2], []))

    def test_dead_old_connection_goes_before_the_fresh_reconnect(self):
        # the phone moved from Wi-Fi to mobile data: the old connection is silent but still open, the new one is the same person
        sip = {1: "1.1.1.1", 2: "2.2.2.2"}; start = {1: 10, 2: 500}
        self.assertEqual(app.limit_victims([1, 2], 1, sip, start), ([2], ["2.2.2.2"]))                    # without idle data: newest goes
        vic, dips = app.limit_victims([1, 2], 1, sip, start, {1: 120000, 2: 300})
        self.assertEqual((vic, dips), ([1], ["1.1.1.1"]))
        self.assertEqual(app.limit_victims([1, 2], 1, sip, start, {1: 20000, 2: 300})[0], [2])             # both alive: the older device stays
        self.assertEqual(app.limit_victims([1, 2], 1, sip, start, {1: 90000, 2: 90000})[0], [2])           # both silent: back to age order

    def test_ss_idle_parse(self):
        out = ('0 0 10.0.0.1:442 203.0.113.7:50111 users:(("dropbear",pid=1871,fd=3))\n'
               '\t cubic rtt:40/5 lastsnd:100 lastrcv:61000 lastack:100\n'
               '0 0 10.0.0.1:442 198.51.100.2:4000 users:(("dropbear",pid=1900,fd=3))\n'
               '\t cubic rtt:40/5 lastsnd:100 lastrcv:250 lastack:100\n')
        keep = app.cmd
        try:
            app.cmd = lambda c, *a, **k: (0, out, ""); m = app.ss_idle()
        finally: app.cmd = keep
        self.assertEqual(m, {1871: 61000, 1900: 250})

    def test_limit_is_never_below_one(self):
        self.assertEqual(app.limit_victims([1, 2], 0, {1: "a", 2: "b"}, {1: 1, 2: 2}), ([2], ["b"]))

    def test_pid_start_and_ss_parse(self):
        self.assertLess(app.pid_start(os.getpid()), 1 << 60); self.assertEqual(app.pid_start(2 ** 30), 1 << 62)
        out = ('0 0 10.0.0.1:442 203.0.113.7:50111 users:(("dropbear",pid=1871,fd=3))\n'
               '0 0 10.0.0.1:22 [::ffff:198.51.100.2]:4000 users:(("sshd",pid=300,fd=4),("sshd",pid=250,fd=4))\n')
        keep = app.cmd
        try:
            app.cmd = lambda c, *a, **k: (0, out, ""); m = app.ss_peers()
        finally: app.cmd = keep
        self.assertEqual(m[1871], ("203.0.113.7", 50111)); self.assertEqual(m[300], ("198.51.100.2", 4000)); self.assertEqual(m[250], m[300])

    def test_dropped_ips_are_pruned_and_listed(self):
        app.DROP.clear(); now = time.time(); app.DROP["bob"] = {"1.2.3.4": now - 1000, "5.6.7.8": now - 10}
        app.prune_auth(); self.assertEqual(app.DROP, {"bob": {"5.6.7.8": app.DROP["bob"]["5.6.7.8"]}}); app.DROP.clear()


class NetMonitor(unittest.TestCase):
    PING = """PING 1.1.1.1 (1.1.1.1) 56(84) bytes of data.
64 bytes from 1.1.1.1: icmp_seq=1 ttl=57 time=50.0 ms
64 bytes from 1.1.1.1: icmp_seq=2 ttl=57 time=60.0 ms
64 bytes from 1.1.1.1: icmp_seq=4 ttl=57 time=55.0 ms

--- 1.1.1.1 ping statistics ---
4 packets transmitted, 3 received, 25% packet loss, time 601ms
"""
    def test_sample_math(self):
        t, avg, jit, loss, mx = app.nm_sample(self.PING)
        self.assertEqual((avg, loss, mx), (55.0, 25.0, 60.0))
        self.assertEqual(jit, 7.5)                                   # mean(|60-50|, |55-60|) = 7.5: consecutive replies, not the standard deviation
        self.assertEqual(app.nm_sample("ping: connect: Network is unreachable")[1:], [-1, 0, 100.0, -1])
        self.assertEqual(app.nm_sample("4 packets transmitted, 0 received, 100% packet loss")[3], 100.0)

    def test_targets_are_validated(self):
        for ok in ("1.1.1.1", "8.8.8.8", "2606:4700:4700::1111", "example.com", " Example.COM "): self.assertTrue(app.nm_target(ok), ok)
        for bad in ("-c1", "--help", "a;b.com", "x y.com", "localhost", "1.1.1.1\n-f", "", "a" * 120 + ".com"): self.assertEqual(app.nm_target(bad), "", bad)
        with tempfile.TemporaryDirectory() as d:
            old = app.NETMON_CF; app.NETMON_CF = os.path.join(d, "nm.json")
            try:
                self.assertEqual(app.netmon_save({"on": True, "targets": "1.1.1.1, 8.8.8.8"})[0], 200)
                self.assertEqual(app.netmon_cfg(), {"on": True, "targets": ["1.1.1.1", "8.8.8.8"]})
                self.assertEqual(app.netmon_save({"targets": ["1.1.1.1", "9.9.9.9", "8.8.4.4", "4.4.4.4"]})[0], 400)
                self.assertEqual(app.netmon_save({"targets": ["-c1"]})[0], 400)
                self.assertEqual(app.netmon_cfg()["targets"], ["1.1.1.1", "8.8.8.8"])      # a refused save changes nothing
            finally: app.NETMON_CF = old

    def test_session_stats_parser(self):
        out = ("0      0      10.0.0.1:442      203.0.113.7:50111\n\t cubic rtt:180.5/60 cwnd:10 retrans:0/3 unacked:2\n"
               "0      0      10.0.0.1:442      198.51.100.9:40000\n\t cubic rtt:35/4 cwnd:10\n"
               "0      0      127.0.0.1:40100      127.0.0.1:60000\n\t cubic rtt:0.1/0.05\n"
               "0      0      10.0.0.1:9999      203.0.113.8:1\n\t cubic rtt:500/1\n")
        keep = {n: getattr(app, n) for n in ("cmd", "sshd_ports", "rjson", "tls_cfg", "IPS")}
        try:
            app.cmd = lambda c, *a, **k: (0, out, ""); app.sshd_ports = lambda: {22}
            app.rjson = lambda p, d=None: {"db": [442]} if p == app.PORTS else (d if d is not None else {})
            app.tls_cfg = lambda: {"on": False, "ports": [], "tports": []}; app.IPS = {"alice": ["203.0.113.7"]}
            r = app.net_sessions()
        finally:
            for n, v in keep.items(): setattr(app, n, v)
        self.assertEqual(r["n"], 2)                                   # port 9999 is not ours, 127.0.0.1 (TLS back end) is skipped
        self.assertEqual([x["peer"] for x in r["rows"]], ["203.0.113.7", "198.51.100.9"])   # worst RTT first
        self.assertEqual((r["rows"][0]["user"], r["rows"][0]["retrans"], r["with_retrans"], r["median"]), ("alice", 3, 1, 180.5))


class GameAccounts(unittest.TestCase):
    def test_shell_matrix_has_a_direct_only_game_shell(self):
        g = app.shell_for("direct", "game")
        self.assertTrue(g.endswith("-g")); self.assertEqual(app.SHELL_OF[g], ("direct", "game"))
        self.assertEqual(app.shell_for("tunnel", "game"), g)                    # never a tunnel shell
        self.assertFalse(app.is_tun(g))
        self.assertEqual(len(set(app.SHELLS.values())), len(app.SHELLS))        # every combination has its own shell

    def test_game_accounts_are_direct_only_and_need_a_port(self):
        with tempfile.TemporaryDirectory() as d:
            old = app.PORTS; app.PORTS = os.path.join(d, "ports.json")
            try:
                json.dump({"db": [442], "tdb": [2087], "gdb": [4455]}, open(app.PORTS, "w"))
                c, r = app.user_save({"u": "gx1", "pw": "abc12345", "tm": "tunnel", "cx": "game"})
                self.assertEqual(c, 400); self.assertIn("direct-only", r["msg"])
                json.dump({"db": [442], "tdb": [2087]}, open(app.PORTS, "w"))
                c, r = app.user_save({"u": "gx2", "pw": "abc12345", "tm": "direct", "cx": "game"})
                self.assertEqual(c, 400); self.assertIn("game Dropbear port", r["msg"])
                self.assertEqual(app.game_ports(), [])
                json.dump({"gdb": [4455, 4466, 4477, "x", 0]}, open(app.PORTS, "w")); self.assertEqual(app.game_ports(), [4455, 4466])
            finally: app.PORTS = old

    def test_game_ports_are_part_of_the_reverse_entry_list(self):
        with tempfile.TemporaryDirectory() as d:
            old = app.PORTS; app.PORTS = os.path.join(d, "ports.json")
            try:
                json.dump({"db": [442], "tdb": [2087], "gdb": [4455], "ssh2": 2222}, open(app.PORTS, "w"))
                self.assertIn(4455, app.rev_ports())
            finally: app.PORTS = old


class GameProfile(unittest.TestCase):
    def setUp(self):
        self.d = tempfile.TemporaryDirectory(); d = self.d.name
        self.keep = {n: getattr(app, n) for n in ("GAMEF", "GAME_SYSF", "BBRF", "cmd", "sysctl_get", "wan_dev", "root_qdisc", "bbr_state", "PORTS")}
        app.GAMEF = os.path.join(d, "game.json"); app.GAME_SYSF = os.path.join(d, "sys.conf"); app.BBRF = os.path.join(d, "bbr.conf"); app.PORTS = os.path.join(d, "ports.json")
        self.k = {"net.core.default_qdisc": "fq_codel", "net.ipv4.tcp_congestion_control": "cubic", "net.ipv4.tcp_notsent_lowat": "4294967295", "net.ipv4.tcp_slow_start_after_idle": "1"}
        self.q = ["fq_codel"]; self.calls = []
        def cmd(c, *a, **kw):
            self.calls.append(c)
            if c[0] == "sysctl" and c[1] == "-w": k, v = c[2].split("="); self.k[k] = v
            if c[:3] == ["tc", "qdisc", "replace"]: self.q[0] = c[-1]
            if c[:3] == ["tc", "qdisc", "del"]: self.q[0] = "fq_codel"
            return 0, "", ""
        app.cmd = cmd; app.sysctl_get = lambda k: self.k.get(k, ""); app.wan_dev = lambda: "eth0"; app.root_qdisc = lambda dev: self.q[0]
        app.bbr_state = lambda: {"avail": True, "on": False, "cc": self.k["net.ipv4.tcp_congestion_control"], "qdisc": ""}
    def tearDown(self):
        for n, v in self.keep.items(): setattr(app, n, v)
        self.d.cleanup()
    def test_enable_applies_and_disable_restores_the_previous_values(self):
        before = dict(self.k)
        c, r = app.game_apply(True); self.assertEqual(c, 200)
        self.assertEqual((self.k["net.core.default_qdisc"], self.k["net.ipv4.tcp_congestion_control"], self.k["net.ipv4.tcp_notsent_lowat"], self.k["net.ipv4.tcp_slow_start_after_idle"]), ("fq", "bbr", "16384", "0"))
        self.assertEqual(self.q[0], "fq"); self.assertIn("tcp_notsent_lowat = 16384", open(app.GAME_SYSF).read())
        app.game_apply(True)                                                              # a second "on" must not overwrite the saved originals
        c, r = app.game_apply(False)
        self.assertEqual(self.k, before); self.assertEqual(self.q[0], "fq_codel"); self.assertFalse(os.path.exists(app.GAME_SYSF))
        self.assertFalse(json.load(open(app.GAMEF))["on"])
    def test_missing_keys_and_no_bbr_are_reported_not_invented(self):
        del self.k["net.ipv4.tcp_notsent_lowat"]
        app.bbr_state = lambda: {"avail": False, "on": False, "cc": "cubic", "qdisc": ""}
        c, r = app.game_apply(True)
        self.assertEqual(self.k["net.ipv4.tcp_congestion_control"], "cubic")
        self.assertTrue(any("tcp_notsent_lowat" in n for n in r["notes"])); self.assertTrue(any("BBR" in n for n in r["notes"]))
        self.assertNotIn("tcp_notsent_lowat", open(app.GAME_SYSF).read())
    def test_sshd_text_scopes_ipqos_to_the_panel_ports(self):
        open(app.PORTS, "w").write(json.dumps({"ssh": 22, "ssh2": 2222}))
        t = app.game_sshd_text(False)
        self.assertIn("Match LocalPort 22\n  IPQoS lowdelay", t); self.assertIn("Match LocalPort 2222\n  IPQoS lowdelay", t)
        self.assertIsNone(re.search(r"(?m)^Ciphers ", t)); self.assertNotIn("9011", t)
        self.assertIsNotNone(re.search(r"(?m)^Ciphers chacha20-poly1305@openssh.com,aes128-gcm@openssh.com$", app.game_sshd_text(True)))
        self.assertTrue(t.rstrip().endswith("IPQoS lowdelay"))                            # Match blocks last: nothing after them is swallowed


class ExitUpdate(unittest.TestCase):
    def test_needs_a_tunnel_and_keeps_route_mode(self):
        src = open(os.path.join(os.path.dirname(__file__), "..", "panel", "app.py"), encoding="utf-8").read()
        self.assertIn('"/api/tunnel/exit-update"', src)
        self.assertIn('tunnel_route_apply("forward" if c.get("ROUTE")=="forward" else "both")', src)


class ExitRevScope(unittest.TestCase):
    def test_reverse_dnat_only_for_traffic_to_this_server(self):
        # runs the real exit script (iptables/ss/sysctl stubbed): a DNAT on bare --dport would hijack tunnel users' own outgoing
        # https (:443, the SSH-TLS port) and break the internet through the tunnel
        import subprocess
        m = re.search(r"cat > /usr/local/bin/sshplus-exit.sh <<'XEOF'\n(.*?)\nXEOF", app.REMOTE_SCRIPT, re.S)
        self.assertTrue(m)
        with tempfile.TemporaryDirectory() as d:
            for n, body in (("iptables", 'echo "$@" >> %s/log; case " $* " in *" -C "*) exit 1;; esac' % d), ("ss", "exit 0"), ("sysctl", "exit 0")):
                f = os.path.join(d, n); open(f, "w").write("#!/bin/sh\n" + body + "\n"); os.chmod(f, 0o755)
            ports = os.path.join(d, "ports"); open(ports, "w").write("443,8443:18443\n")
            script = os.path.join(d, "exit.sh"); open(script, "w").write(m.group(1).replace("/etc/sshplus-exit.ports", ports))
            r = subprocess.run(["bash", script], env={"PATH": d + ":/usr/bin:/bin"}, capture_output=True, text=True)
            self.assertIn("REV_OK:443:443 8443:18443", r.stdout)
            dnat = [l for l in open(os.path.join(d, "log")).read().splitlines() if "DNAT" in l]
            self.assertEqual(len(dnat), 2)
            for l in dnat:
                self.assertIn("! -i tun99", l); self.assertIn("--dst-type LOCAL", l)


class TunnelDiag(unittest.TestCase):
    def test_systemd_chatter_is_dropped_and_the_real_error_is_kept(self):
        j = """SSHPLUS-TUNNEL: starting ssh -w to root@155.103.69.51:22
Tunnel device open failed.
Could not request tunnel forwarding.
SSHPLUS-TUNNEL: ssh exited before the tunnel device came up (see the ssh message just above)
sshplus-tunnel.service: Main process exited, code=exited, status=1/FAILURE
sshplus-tunnel.service: Failed with result 'exit-code'.
Stopped sshplus-tunnel.service - SSH Plus Tunnel (link to the exit server).
Started sshplus-tunnel.service - SSH Plus Tunnel (link to the exit server)."""
        txt, hint = app.tun_diag(j)
        self.assertIn("Tunnel device open failed.", txt); self.assertIn("Could not request tunnel forwarding.", txt)
        self.assertNotIn("Started", txt); self.assertNotIn("Failed with result", txt)
        self.assertTrue(hint)                                                   # a hint for the usual cause

    def test_known_causes_get_a_hint(self):
        for line, word in (("SSHPLUS-TUNNEL: this server cannot open /dev/net/tun (No such device)", "TUN"),
                           ("Host key verification failed.", "host key"), ("root@1.2.3.4: Permission denied (publickey).", "key"),
                           ("ssh: connect to host 1.2.3.4 port 22: Connection timed out", "reach")):
            h = app.tun_diag(line)[1]; self.assertTrue(h and word.lower() in h.lower(), (line, h))

    def test_only_noise_gives_empty_text(self):
        self.assertEqual(app.tun_diag("Started sshplus-tunnel.service - x\nsshplus-tunnel.service: Failed with result 'exit-code'.")[0], "")


class TunnelProbe(unittest.TestCase):
    def setUp(self):
        import socket, threading
        self.old = (app.cmd, app.TUN_LOCAL, app.TUN_REMOTE, app.tconf, dict(app._TP))
        self.srv = socket.socket(); self.srv.bind(("127.0.0.1", 0)); self.srv.listen(5); self.port = self.srv.getsockname()[1]
        def accept_loop():
            try:
                for _ in range(5): self.srv.accept()
            except OSError: pass                                                      # closed by tearDown
        threading.Thread(target=accept_loop, daemon=True).start()
        app.TUN_LOCAL = "127.0.0.1"; app.TUN_REMOTE = "127.0.0.1"; app.tconf = lambda: {"TUN_PORT": str(self.port)}; app._TP["t"] = 0.0

    def tearDown(self):
        app.cmd, app.TUN_LOCAL, app.TUN_REMOTE, app.tconf = self.old[:4]; app._TP.update(self.old[4]); self.srv.close()

    def test_icmp_is_used_when_it_works(self):
        app.cmd = lambda c, *a, **k: (0, "64 bytes from x: time=1.5 ms", "")
        self.assertEqual(app.tun_probe(True), (True, 1.5))

    def test_blocked_ping_falls_back_to_tcp(self):
        app.cmd = lambda c, *a, **k: (1, "", "")                                   # the exit server drops ICMP echo
        ok, ms = app.tun_probe(True); self.assertTrue(ok); self.assertGreaterEqual(ms, 0)

    def test_down_when_neither_works(self):
        app.cmd = lambda c, *a, **k: (1, "", ""); app.tconf = lambda: {"TUN_PORT": "1"}
        self.assertEqual(app.tun_probe(True), (False, 0.0))

    def test_result_is_cached_for_a_few_seconds(self):
        n = []
        app.cmd = lambda c, *a, **k: (n.append(1) or (0, "time=2 ms", ""))
        app.tun_probe(True); app.tun_probe(); app.tun_probe(); self.assertEqual(len(n), 1)


class WireGuardMode(unittest.TestCase):
    def setUp(self):
        self.old = {k: getattr(app, k) for k in ("cmd", "_run", "WGPRIV", "WGPUB", "TCONF", "shutil")}
        self.t = tempfile.mkdtemp(); app.WGPRIV = self.t + "/priv"; app.WGPUB = self.t + "/pub"; app.TCONF = self.t + "/tunnel.conf"

    def tearDown(self):
        for k, v in self.old.items(): setattr(app, k, v)

    def test_key_pair_is_created_once_and_private(self):
        calls = []
        def run(c, inp=None, **k):
            calls.append(c[1]); return (0, "PRIVKEY" if c[1] == "genkey" else "PUBKEY", "")
        app._run = run
        self.assertEqual(app.wg_keys(), ("PUBKEY", ""))
        self.assertEqual(oct(os.stat(app.WGPRIV).st_mode & 0o777), "0o600")
        self.assertEqual(app.wg_keys(), ("PUBKEY", "")); self.assertEqual(calls, ["genkey", "pubkey"])        # second call reuses the files

    def test_key_errors_are_reported(self):
        app._run = lambda c, inp=None, **k: (1, "", "wg: not found")
        self.assertEqual(app.wg_keys()[0], ""); self.assertIn("not found", app.wg_keys()[1])

    def test_handshake_parsing(self):
        for out, want in (("PEERKEY\t0", False), ("PEERKEY\t1795169243", True), ("", False)):
            app.cmd = lambda c, *a, **k: (0, out, ""); self.assertEqual(app.wg_handshake(), want, out)
        app.cmd = lambda c, *a, **k: (1, "", "No such device"); self.assertFalse(app.wg_handshake())

    def test_local_support_kernel_go_or_none(self):
        app.cmd = lambda c, *a, **k: (0, "", ""); self.assertEqual(app.wg_local_support(), "kernel")      # `ip link add ... type wireguard` works
        app.cmd = lambda c, *a, **k: (1, "", "Operation not supported")
        class SH:
            @staticmethod
            def which(n, path=None): return "/usr/bin/wireguard-go" if n == "wireguard-go" else None
        app.shutil = SH; self.assertIn(app.wg_local_support(), ("go", ""))                                  # go only if /dev/net/tun exists
        class NO:
            @staticmethod
            def which(n, path=None): return None
        app.shutil = NO; self.assertEqual(app.wg_local_support(), "")

    def test_status_reports_the_mode_and_old_installs_are_ssh(self):
        self.assertEqual(app.tunnel_status(False)["mode"], "ssh")
        app.tconf_write({"TUN_HOST": "1.2.3.4", "TUN_MODE": "wg"}); self.assertEqual(app.tunnel_status(False)["mode"], "wg")

    def test_setup_start_passes_a_valid_mode(self):
        import threading
        got = []
        class T:
            def __init__(s, target=None, args=(), daemon=None): got.append(args)
            def start(s): pass
        old = threading.Thread; threading.Thread = T
        try:
            for m, want in (("wg", "wg"), ("WG", "wg"), ("ssh", "ssh"), ("junk", "ssh"), (None, "ssh")):
                app.TS["run"] = False; got.clear()
                body = {"host": "1.2.3.4", "port": 22, "user": "root", "pw": "x"}
                if m is not None: body["mode"] = m
                self.assertEqual(app.tunnel_setup_start(body)[0], 200); self.assertEqual(got[0][-1], want, m)
        finally:
            threading.Thread = old; app.TS["run"] = False

    def test_remote_script_has_the_pieces_the_panel_relies_on(self):
        s = app.REMOTE_WG
        for needle in ("WG_EXIT_PUB:", "WG_PORT:", "SSHPLUS_WG_OK", "allowed-ips 10.99.0.1/32", "ip addr replace 10.99.0.2/30", "ufw allow", "firewall-cmd"):
            self.assertIn(needle, s, needle)

    def test_scripts_are_valid_bash(self):
        import subprocess
        for f in ("start-wg.sh", "start-tunnel.sh", "sshplus-tunnel-net"):
            self.assertEqual(subprocess.run(["bash", "-n", os.path.join(ROOT, "scripts", f)]).returncode, 0, f)
        self.assertIn("TUN_MODE", open(os.path.join(ROOT, "scripts", "start-tunnel.sh")).read())


class Translations(unittest.TestCase):
    """the English UI: every Persian key must have a non-empty English value and sane placeholders"""
    def test_dictionary_shape(self):
        import json, re
        with open(os.path.join(ROOT, "panel", "ui.js"), encoding="utf-8") as f:
            html = f.read()
        m = re.search(r"const EN=(\{.*?\}), ENP=", html, re.S)
        self.assertIsNotNone(m)
        en = json.loads(m.group(1))
        self.assertGreater(len(en), 100)
        for fa, e in en.items():
            self.assertTrue(e.strip(), fa)
            self.assertFalse(re.search(r"[؀-ۿ]", e), "Persian left in the English value of: " + fa)

    def test_every_static_persian_text_has_an_english_translation(self):
        """index.html: each Persian text node / placeholder / title needs an EN entry (or ENP pattern); data-th blocks need an HT entry"""
        import json, re
        from html.parser import HTMLParser
        with open(os.path.join(ROOT, "panel", "ui.js"), encoding="utf-8") as f: js = f.read()
        en = json.loads(re.search(r"const EN=(\{.*?\}), ENP=", js, re.S).group(1))
        enp = json.loads(re.search(r", ENP=(\[.*?\]), HT=", js, re.S).group(1))
        ht = json.loads(re.search(r", HT=(\{.*\});", js).group(1))
        pats = [re.compile("^" + "".join("(.+?)" if re.fullmatch(r"\{\d+\}", x) else re.escape(x) for x in re.split(r"(\{\d+\})", p[0])) + "$", re.S) for p in enp]
        nrm = lambda s: re.sub(r"\s+", " ", s).strip()
        FA = re.compile(r"[؀-ۿ]")
        missing = []
        VOID = {"input", "br", "img", "meta", "link", "hr"}
        class P(HTMLParser):
            def __init__(s): super().__init__(); s.stack = []; s.skip = 0
            def handle_starttag(s, tag, attrs):
                a = dict(attrs)
                for k in ("placeholder", "title", "aria-label"):
                    if a.get(k) and FA.search(a[k]) and not s.skip and "Language /" not in a[k]: s.need(a[k])
                if tag in VOID: return
                th = a.get("data-th")
                if th is not None and th not in ht: missing.append("data-th=" + th)
                s.stack.append((tag, bool(th) or tag in ("script", "style"))); s.skip += 1 if s.stack[-1][1] else 0
            def handle_startendtag(s, tag, attrs):
                for k, v in attrs:
                    if k in ("placeholder", "title", "aria-label") and v and FA.search(v) and not s.skip and "Language /" not in v: s.need(v)
            def handle_endtag(s, tag):
                if tag in VOID or not s.stack: return
                _, skip = s.stack.pop(); s.skip -= 1 if skip else 0
            def handle_data(s, d):
                if not s.skip and FA.search(d) and "Language /" not in d: s.need(d)
            def need(s, text):
                k = nrm(text)
                if k not in en and not any(p.match(k) for p in pats): missing.append(k[:90])
        with open(os.path.join(ROOT, "panel", "index.html"), encoding="utf-8") as f: P().feed(f.read())
        self.assertEqual(missing, [], "Persian text without an English translation")

class Snell(unittest.TestCase):
    def setUp(self):
        import tempfile
        self.d = tempfile.mkdtemp()
        self.keep = {k: getattr(app, k) for k in ("SNELLF", "SNELL_CONF", "SNELL_BIN", "cmd", "enc", "dec", "snell_fw", "pub_ip", "rjson")}
        app.SNELLF = self.d + "/snell.json"; app.SNELL_CONF = self.d + "/snell-server.conf"; app.SNELL_BIN = self.d + "/snell-server"
        app.enc = lambda x: x; app.dec = lambda x: x; app.cmd = lambda c, *a, **k: (0, "", "")
        app.snell_fw = lambda *a, **k: "none"; app.pub_ip = lambda: ("203.0.113.5", True)
    def tearDown(self):
        for k, v in self.keep.items(): setattr(app, k, v)

    def test_conf_and_client_line(self):
        c = dict(on=True, port=20443, psk="a" * 32, obfs="off", ver="5")
        self.assertEqual(app.snell_conf_text(c), "[snell-server]\nlisten = 0.0.0.0:20443\npsk = " + "a" * 32 + "\nipv6 = false\n")
        self.assertIn("obfs = tls", app.snell_conf_text(dict(c, obfs="tls")))
        self.assertEqual(app.snell_client_line(c, "h.example"), "CK-Snell = snell, h.example, 20443, psk=" + "a" * 32 + ", version=5")
        self.assertTrue(app.snell_client_line(dict(c, obfs="http"), "h").endswith("version=5, obfs=http"))

    def test_toggle_rules_and_psk(self):
        self.assertEqual(app.snell_toggle({"on": 1, "port": 20443})[0], 400)                      # not installed
        open(app.SNELL_BIN, "w").write("x")
        self.assertEqual(app.snell_toggle({"on": 1, "port": 80})[0], 400)                         # privileged port
        self.assertEqual(app.snell_toggle({"on": 1, "port": 2053})[0], 400)                       # panel port
        self.assertEqual(app.snell_toggle({"on": 1, "port": 20443, "obfs": "bad"})[0], 400)
        r = app.snell_toggle({"on": 1, "port": 20443, "obfs": "http"})
        self.assertEqual(r[0], 200); c = app.snell_cfg()
        self.assertTrue(c["on"] and len(c["psk"]) == 32 and c["obfs"] == "http")
        self.assertIn("psk = " + c["psk"], open(app.SNELL_CONF).read())
        self.assertEqual(oct(os.stat(app.SNELL_CONF).st_mode & 0o777), "0o640")
        old = c["psk"]; app.snell_regen(); self.assertNotEqual(app.snell_cfg()["psk"], old)
        app.snell_toggle({"on": 0}); self.assertFalse(app.snell_cfg()["on"])

    def test_bad_stored_values_fall_back(self):
        app.wjson(app.SNELLF, {"on": 1, "port": "x", "psk": "short", "obfs": "evil", "ver": "9"})
        c = app.snell_cfg(); self.assertEqual((c["port"], c["psk"], c["obfs"], c["ver"]), (20443, "", "off", "5"))

class SnellAccounts(unittest.TestCase):
    def setUp(self):
        import tempfile
        self.d = tempfile.mkdtemp(); self.log = []
        self.keep = {k: getattr(app, k) for k in ("SNELLF", "SNELL_BIN", "SNELL_DIR", "SNELL_SEEN_F", "cmd", "enc", "dec", "snell_fw", "pub_ip", "listen_ports", "sshd_ports", "tls_taken")}
        app.SNELL_SEEN_F = self.d + "/seen-snell.json"; app.SNELL_LIM["loaded"] = False
        app.SNELLF = self.d + "/snell.json"; app.SNELL_BIN = self.d + "/snell-server"; app.SNELL_DIR = self.d + "/snell"
        open(app.SNELL_BIN, "w").write("x"); app.snell_fw = lambda *a, **k: "none"; app.pub_ip = lambda: ("203.0.113.5", True)
        app.enc = lambda x: x; app.dec = lambda x: x; app.listen_ports = lambda: {}; app.sshd_ports = lambda: {22}; app.tls_taken = lambda c=None: set()
        app.cmd = lambda c, *a, **k: (self.log.append(c) or (0, "", ""))
        app.SNELL_LASTC.clear(); app.SNELL_SEEN.clear()
    def tearDown(self):
        for k, v in self.keep.items(): setattr(app, k, v)

    def test_create_edit_delete(self):
        self.assertEqual(app.snell_acct_save({"u": "bad name"})[0], 400)
        self.assertEqual(app.snell_acct_save({"u": "ali", "q": "5", "l": "2", "d": "10"})[0], 200)
        self.assertEqual(app.snell_acct_save({"u": "ali"})[0], 400)                              # duplicate
        a = app.snell_accts()[0]
        self.assertEqual((a["q"], a["lim"]), (5.0, 2)); self.assertTrue(21000 <= a["port"] < 22000); self.assertEqual(len(a["psk"]), 32)
        self.assertIn("psk = " + a["psk"], open(app.SNELL_DIR + "/ali.conf").read())
        self.assertEqual(app.snell_acct_save({"u": "bob"})[0], 200); b = [x for x in app.snell_accts() if x["name"] == "bob"][0]
        self.assertNotEqual(a["port"], b["port"]); self.assertEqual(b["lim"], 1)                  # own port per account, 30 days by default
        self.assertEqual(app.snell_acct_save({"edit": 1, "u": "ali", "q": "0", "d": "0", "rst": 1})[0], 200)
        self.assertEqual(app.snell_accts()[0]["q"], 0.0)
        self.assertEqual(app.snell_acct_del({"u": "ali"})[0], 200); self.assertEqual([x["name"] for x in app.snell_accts()], ["bob"])
        self.assertFalse(os.path.exists(app.SNELL_DIR + "/ali.conf"))

    def test_keys_pool_one_key_one_account(self):
        self.assertEqual(app.snell_key_add({"obfs": "bad"})[0], 400)
        r1 = app.snell_key_add({"obfs": "http", "ver": "4"}); r2 = app.snell_key_add({"port": "21500"}); self.assertEqual((r1[0], r2[0]), (200, 200))
        ks = {k["id"]: k for k in app.snell_keys()}; self.assertEqual(len(ks), 2); self.assertEqual(ks["k2"]["port"], 21500)
        self.assertNotEqual(ks["k1"]["port"], ks["k2"]["port"]); self.assertEqual(app.snell_key_add({"port": "21500"})[0], 400)   # port already a key
        self.assertEqual(app.snell_key_add({"port": "80"})[0], 400)
        self.assertEqual(app.snell_acct_save({"u": "ali", "key": "k9"})[0], 400)                    # unknown key
        self.assertEqual(app.snell_acct_save({"u": "ali", "key": "k1"})[0], 200)
        a = app.snell_accts()[0]; self.assertEqual((a["port"], a["psk"], a["obfs"], a["ver"], a["key"]), (ks["k1"]["port"], ks["k1"]["psk"], "http", "4", "k1"))
        self.assertIn("obfs = http", open(app.SNELL_DIR + "/ali.conf").read())
        self.assertEqual(app.snell_acct_save({"u": "bob", "key": "k1"})[0], 400)                    # key already used
        self.assertEqual(app.snell_key_del({"id": "k1"})[0], 400)                                   # still assigned
        self.assertEqual(app.snell_acct_del({"u": "ali"})[0], 200); self.assertEqual(len(app.snell_keys()), 2)   # the key goes back to the pool
        self.assertEqual(app.snell_acct_save({"u": "bob", "key": "k1"})[0], 200)
        self.assertEqual(app.snell_key_del({"id": "k2"})[0], 200); self.assertEqual([k["id"] for k in app.snell_keys()], ["k1"])
        self.assertIn("version=4, obfs=http", app.snell_acct_row(app.snell_accts()[0], "h")["line"])

    def test_edit_moves_to_another_key_and_expiry_options(self):
        app.snell_key_add({}); app.snell_key_add({"obfs": "http"})
        self.assertEqual(app.snell_acct_save({"u": "ali", "key": "k1", "d": "10"})[0], 200)
        self.assertEqual(app.snell_acct_save({"u": "bob", "key": "k2"})[0], 200)
        self.assertEqual(app.snell_acct_save({"edit": 1, "u": "ali", "key": "k2"})[0], 400)         # taken by bob
        self.assertEqual(app.snell_acct_save({"edit": 1, "u": "ali", "key": "k9"})[0], 400)
        app.snell_key_add({"port": "21777", "obfs": "http"})
        old = [a for a in app.snell_accts() if a["name"] == "ali"][0]
        self.assertEqual(app.snell_acct_save({"edit": 1, "u": "ali", "key": "k3", "d": "0"})[0], 200)
        a = [x for x in app.snell_accts() if x["name"] == "ali"][0]
        self.assertEqual((a["key"], a["port"], a["obfs"]), ("k3", 21777, "http")); self.assertNotEqual(a["psk"], old["psk"]); self.assertEqual(a["exp"], old["exp"])
        self.assertIn("obfs = http", open(app.SNELL_DIR + "/ali.conf").read())
        self.assertEqual(app.snell_key_del({"id": "k1"})[0], 200)                                   # the old key is free again
        self.assertEqual(app.snell_acct_save({"edit": 1, "u": "ali", "never": 1})[0], 200); self.assertEqual([x for x in app.snell_accts() if x["name"] == "ali"][0]["exp"], 0)
        self.assertEqual(app.snell_acct_save({"edit": 1, "u": "ali", "d": "5"})[0], 200); self.assertGreater([x for x in app.snell_accts() if x["name"] == "ali"][0]["exp"], 0)

    def test_clash_file(self):
        app.snell_key_add({"obfs": "http", "ver": "4"}); app.snell_acct_save({"u": "ali", "key": "k1"})
        y, fn = app.snell_acct_file("ali", "clash", "203.0.113.5"); a = app.snell_accts()[0]
        self.assertEqual(fn, "ck-ali.yaml")
        for want in ("type: snell", "server: 203.0.113.5", "port: %d" % a["port"], "psk: " + a["psk"], "mode: http", "version: 4", "- MATCH,PROXY", "proxy-groups:"):
            self.assertIn(want, y)
        app.snell_key_add({}); app.snell_acct_save({"u": "bob", "key": "k2"})
        y2, _ = app.snell_acct_file("bob", "clash", "203.0.113.5"); self.assertNotIn("obfs-opts", y2)
        self.assertIn("psk=" + a["psk"], app.snell_acct_file("ali", "line", "h")[0]); self.assertIsNone(app.snell_acct_file("nobody", "clash", "h"))
        self.assertIn("server: SERVER_IP", app.snell_clash_yaml(a, "bad host!"))

    def test_every_format_and_version_override(self):
        app.snell_key_add({"obfs": "http", "ver": "5"}); app.snell_acct_save({"u": "ali", "key": "k1"}); a = app.snell_accts()[0]
        want = {"clash": ("ck-ali.yaml", "version: 4"), "stash": ("ck-ali-stash.yaml", "(Stash)"), "surge": ("ck-ali-surge.conf", "[Proxy Group]"),
                "loon": ("ck-ali-loon.conf", "= Snell,203.0.113.5,%d,psk=%s,version=5,obfs-name=http" % (a["port"], a["psk"])),
                "line": ("ck-ali.txt", "CK-ali = snell, 203.0.113.5"), "text": ("ck-ali.txt", "PSK    : " + a["psk"]), "json": ("ck-ali.json", '"psk": "%s"' % a["psk"])}
        for fmt, (fn, frag) in want.items():
            t, name = app.snell_acct_file("ali", fmt, "203.0.113.5"); self.assertEqual(name, fn, fmt); self.assertIn(frag, t, fmt); self.assertIn(a["psk"], t, fmt)
        self.assertEqual(json.loads(app.snell_acct_file("ali", "json", "h")[0])["version"], 5)
        for fmt, frag in (("clash", "version: 3"), ("surge", "version=3"), ("loon", "version=3"), ("line", "version=3"), ("text", "Version: 3"), ("json", '"version": 3')):
            self.assertIn(frag, app.snell_acct_file("ali", fmt, "h", "3")[0], fmt)
        self.assertIn("version: 4", app.snell_acct_file("ali", "clash", "h", "9")[0])               # an invalid override is ignored (key v5 -> Clash says 4)
        self.assertIsNone(app.snell_acct_file("ali", "xml", "h"))
        self.assertIn("obfs=http, obfs-host=", app.snell_acct_file("ali", "surge", "h")[0])

    def test_tcp_capture_frames_and_verdict(self):
        import struct
        def frame(src, dst, sp, dp, flags, payload=b""):
            tcp = struct.pack("!HHIIBBHHH", sp, dp, 0, 0, 5 << 4, flags, 1000, 0, 0) + payload
            ip = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + len(tcp), 0, 0, 64, 6, 0, bytes(map(int, src.split("."))), bytes(map(int, dst.split("."))))
            return ip + tcp
        syn = app.parse_tcp_frame(frame("198.51.100.7", "10.0.0.1", 50000, 21005, 2), 0, 0, 0, 21005)
        self.assertEqual(syn, ("198.51.100.7", 50000, "c2s", 0, 2))
        data = app.parse_tcp_frame(frame("198.51.100.7", "10.0.0.1", 50000, 21005, 0x18, b"x" * 100), 0, 0, 0, 21005); self.assertEqual(data[2:4], ("c2s", 100))
        back = app.parse_tcp_frame(frame("10.0.0.1", "198.51.100.7", 21005, 50000, 0x18, b"y" * 40), 0, 0, 4, 21005); self.assertEqual(back, ("198.51.100.7", 50000, "s2c", 40, 0x18))
        self.assertIsNone(app.parse_tcp_frame(frame("198.51.100.7", "10.0.0.1", 50000, 22, 2), 0, 0, 0, 21005))     # another port
        self.assertIsNone(app.parse_tcp_frame(frame("10.0.0.1", "198.51.100.7", 21005, 50000, 2), 0, 0, 0, 21005))  # wrong direction flag (host-incoming with our sport)
        self.assertEqual(app.snell_verdict([]), "none")
        self.assertEqual(app.snell_verdict([{"c2s": 0, "s2c": 0}]), "no_data")
        self.assertEqual(app.snell_verdict([{"c2s": 100, "s2c": 0}]), "silent")
        self.assertEqual(app.snell_verdict([{"c2s": 100, "s2c": 40}]), "answered")
        self.assertEqual(app.snell_capture_api({"u": "nobody"})[0], 404)

    def test_versions_1_to_6_and_installer_release_rules(self):
        for v in "123456": self.assertEqual(app.snell_key_add({"ver": v})[0], 200, v)
        self.assertEqual(app.snell_key_add({"ver": "7"})[0], 400); self.assertEqual(app.snell_key_add({"ver": "0"})[0], 400)
        self.assertEqual([k["ver"] for k in app.snell_keys()], list("123456"))
        started = []; keep = app.snell_install_job; app.snell_install_job = lambda v, r: started.append((v, r))
        try:
            self.assertEqual(app.snell_install({"ver": "6", "rel": "6.0.0"})[0], 400)                    # a release must look like v6.0.0
            self.assertEqual(app.snell_install({"ver": "3", "rel": "3.0.1; rm -rf /"})[0], 400)
            self.assertEqual(app.snell_install({"ver": "3"})[0], 200)                                 # v1-v3 default: open-snell v3.0.1
            import time as _t; _t.sleep(0.2); self.assertEqual(started, [("3", "v3.0.1")])
            app.SNELLS["run"] = False; self.assertEqual(app.snell_install({"ver": "2"})[0], 200); _t.sleep(0.2); self.assertEqual(started[-1], ("2", "v3.0.1"))
            app.SNELLS["run"] = False
            app.SNELLS["run"] = False
            self.assertEqual(app.snell_install({"ver": "5"})[0], 200); _t.sleep(0.2); self.assertEqual(started[-1], ("5", "v5.0.1"))
        finally: app.snell_install_job = keep; app.SNELLS["run"] = False
        app.snell_acct_save({"u": "ali", "key": "k3"}); self.assertEqual(open(app.SNELL_DIR + "/ali.ver").read().strip(), "3")

    def test_run_wrapper_picks_the_binary_of_the_version(self):
        import subprocess, tempfile
        d = tempfile.mkdtemp(); os.makedirs(d + "/bin"); os.makedirs(d + "/snell")
        src = open(os.path.join(os.path.dirname(__file__), "..", "scripts", "sshplus-snell-run")).read().replace("/etc/SSHPlus/snell", d + "/snell").replace("/usr/local/bin", d + "/bin")
        open(d + "/run", "w").write(src); os.chmod(d + "/run", 0o755)
        for n in ("snell-server", "snell-server-v3"):
            open(d + "/bin/" + n, "w").write("#!/bin/sh\necho %s \"$@\"\n" % n); os.chmod(d + "/bin/" + n, 0o755)
        def run(name, ver):
            if ver is not None: open("%s/snell/%s.ver" % (d, name), "w").write(ver + "\n")
            return subprocess.run([d + "/run", name], capture_output=True, text=True).stdout.strip()
        self.assertEqual(run("a", "3"), "snell-server-v3 -c %s/snell/a.conf" % d)
        self.assertTrue(run("b", "5").startswith("snell-server -c"))                                # no v5 binary: the default one
        self.assertTrue(run("c", None).startswith("snell-server -c"))
        self.assertTrue(run("d", "1").startswith("snell-server-v3 -c")); self.assertTrue(run("e", "2").startswith("snell-server-v3 -c"))   # v1/v2 clients: the open-snell binary
        self.assertEqual(subprocess.run([d + "/run", "bad;name"], capture_output=True, text=True).returncode, 1)

    def test_shared_server_settings_do_not_wipe_keys_and_accounts(self):
        # regression: snell_save used to rewrite the whole file, so Install / Enable / new PSK deleted every key and account
        app.snell_key_add({}); app.snell_acct_save({"u": "ali", "key": "k1"})
        app.snell_toggle({"on": 1, "port": 20500}); app.snell_regen(); app.snell_toggle({"on": 0})
        self.assertEqual([k["id"] for k in app.snell_keys()], ["k1"]); self.assertEqual([a["name"] for a in app.snell_accts()], ["ali"])
        keep = app.snell_install_job; app.snell_install_job = lambda v, r: None
        try: app.snell_install({"ver": "5"})
        finally: app.snell_install_job = keep; app.SNELLS["run"] = False
        self.assertEqual([a["name"] for a in app.snell_accts()], ["ali"]); self.assertEqual(len(app.snell_keys()), 1)

    def test_psk_mismatch_is_read_from_the_server_log(self):
        log = "I1130 main.go:48] Open-snell server, version: v3.0.1\nW1130 server.go:130] Failed to handshake from 1.2.3.4:5: chacha20poly1305: message authentication failed\n"
        app.cmd = lambda c, *a, **k: (0, log, "")
        lines = app.snell_server_log("ali"); self.assertEqual(len(lines), 1); self.assertTrue(app.snell_psk_mismatch(lines))
        self.assertTrue(app.snell_psk_mismatch(["2026-12-01 09:16:45.261393 [server_tunnel-1] <WARN> Decryption failed, from: 5.210.149.224"]))   # official v4/v5 server
        self.assertFalse(app.snell_psk_mismatch(["I1130 started"])); self.assertEqual(app.snell_server_log("ali")[0][:1], "W")

    def test_ports_of_the_shared_server_keys_and_accounts_do_not_collide(self):
        open(app.SNELL_BIN, "w").write("x")
        self.assertEqual(app.snell_toggle({"on": 1, "port": 20443})[0], 200)
        self.assertEqual(app.snell_toggle({"on": 1, "port": 20443})[0], 200)                      # enabling again on its own port is fine
        self.assertEqual(app.snell_key_add({"port": "20443"})[0], 400)                            # a key cannot take the shared server's port
        self.assertEqual(app.snell_key_add({"port": "21500"})[0], 200)
        app.snell_toggle({"on": 0}); self.assertEqual(app.snell_toggle({"on": 1, "port": 21500})[0], 400)   # the shared server cannot take a key's port
        app.snell_acct_save({"u": "ali", "key": "k1"})
        self.assertIn(21500, app.snell_ports_used()); self.assertNotIn(20443, app.snell_ports_used())        # shared server off: its port is free again
        self.assertEqual(app.snell_toggle({"on": 1, "port": 20444})[0], 200); self.assertIn(20444, app.snell_ports_used())

    def test_exact_binary_flag(self):
        self.assertTrue(app.snell_exact_bin("5"))                                                   # the default binary is v5
        self.assertFalse(app.snell_exact_bin("4")); self.assertFalse(app.snell_exact_bin("3"))
        keep = os.path.exists
        app.os.path.exists = lambda p: True if str(p).endswith(("snell-server-v4", "snell-server-v3")) or p == app.SNELL_BIN else keep(p)
        try: self.assertTrue(app.snell_exact_bin("4")); self.assertTrue(app.snell_exact_bin("1")); self.assertTrue(app.snell_exact_bin("2"))
        finally: app.os.path.exists = keep

    def test_install_all_versions_side_by_side(self):
        started = []; keep = (app.snell_install_all_job, app.snell_install_job)
        app.snell_install_all_job = lambda: started.append("all"); app.snell_install_job = lambda v, r: started.append((v, r))
        try:
            import time as _t
            self.assertEqual(app.snell_install({"ver": "all"})[0], 200); _t.sleep(0.2); self.assertEqual(started, ["all"])
        finally: app.snell_install_all_job, app.snell_install_job = keep; app.SNELLS["run"] = False
        self.assertEqual([v for v, _ in app.SNELL_ALL], ["5", "4", "3", "6"])
        calls = []
        def fake_one(ver, rel, step, run):
            calls.append(ver)
            if ver == "4": raise RuntimeError("boom")
            step("ok " + ver, True); return True
        keep1 = app.snell_install_one; app.snell_install_one = fake_one
        try:
            app.SNELLS.update(run=True, steps=[], ok=None); app._snell_job(list(app.SNELL_ALL))
        finally: app.snell_install_one = keep1
        self.assertEqual(calls, ["5", "4", "3", "6"])                                              # a failing version does not stop the others
        self.assertFalse(app.SNELLS["run"]); self.assertFalse(app.SNELLS["ok"]); self.assertTrue(any(not x["ok"] for x in app.SNELLS["steps"]))
        app.SNELLS.update(run=False, steps=[], ok=None)
        app.cmd = lambda c, *a, **k: (0, "", ""); st = app.snell_state("h"); self.assertEqual(set(st["bins"]), set("123456"))

    def test_protocol_differences_from_the_open_source_clients(self):
        # sources: open-snell (server v1-v3) and mihomo transport/snell: v5 is v4 on the wire, v6 has no simple-obfs layer, PSK 12..255 bytes for v6
        self.assertEqual((app.snell_wire_version("5"), app.snell_wire_version("4"), app.snell_wire_version("3"), app.snell_wire_version("6")), ("4", "4", "3", "6"))
        self.assertEqual(app.snell_obfs_for("6", "tls"), "off"); self.assertEqual(app.snell_obfs_for("5", "tls"), "tls")
        self.assertEqual(app.snell_key_add({"ver": "6", "obfs": "tls"})[0], 400); self.assertEqual(app.snell_key_add({"ver": "6", "obfs": "off"})[0], 200)
        app.snell_acct_save({"u": "ali", "key": "k1"}); a = app.snell_accts()[0]
        self.assertGreaterEqual(len(a["psk"]), app.SNELL_V6_MIN_PSK)                                   # generated PSKs satisfy the v6 rule
        a6 = dict(a, ver="6", obfs="tls")                                                              # even a stale obfs value never reaches a v6 file or config
        self.assertNotIn("obfs", app.snell_acct_conf(a6, {"on": 1, "port": 1, "psk": "", "obfs": "tls", "ver": "6"}))
        for fn in (app.snell_clash_yaml, app.snell_surge_conf, app.snell_loon_line, app.snell_text, app.snell_json):
            t = fn(a6, "h"); self.assertNotIn("obfs-opts", t); self.assertNotIn("obfs=tls", t); self.assertNotIn("obfs-name", t)
        self.assertIn("UDP: not supported by Snell v1/v2", app.snell_text(dict(a, ver="2"), "h")); self.assertIn("UDP: supported", app.snell_text(dict(a, ver="3"), "h"))
        self.assertIn("Clash-style cores: write version 4", app.snell_text(dict(a, ver="5"), "h"))
        self.assertIn("version=5", app.snell_surge_conf(dict(a, ver="5"), "h"))                         # Surge-style files keep 5
        self.assertEqual(app.snell_client_generation(456, "off"), "v4+"); self.assertEqual(app.snell_client_generation(90, "off"), "v1-v3")
        self.assertEqual(app.snell_client_generation(456, "tls"), ""); self.assertEqual(app.snell_client_generation(0, "off"), "")
        self.assertEqual((app.snell_ver_class("3"), app.snell_ver_class("5")), ("v1-v3", "v4+"))

    def test_capture_flags_a_client_of_the_wrong_generation(self):
        app.snell_key_add({"ver": "3"}); app.snell_acct_save({"u": "ali", "key": "k1"})
        keep = (app.snell_capture, app.snell_server_log)
        app.snell_capture = lambda port, secs=10: (200, {"ok": 1, "rows": [{"c2s": 456, "s2c": 0}], "verdict": "silent"}); app.snell_server_log = lambda n: []
        try:
            c, r = app.snell_capture_api({"u": "ali"})
            self.assertEqual((r["client_gen"], r["key_gen"], r["gen_mismatch"]), ("v4+", "v1-v3", True))
            app.snell_capture = lambda port, secs=10: (200, {"ok": 1, "rows": [{"c2s": 90, "s2c": 0}], "verdict": "silent"})
            self.assertFalse(app.snell_capture_api({"u": "ali"})[1]["gen_mismatch"])
        finally: app.snell_capture, app.snell_server_log = keep

    def test_psk_fingerprint_matches_the_client_formula(self):
        # same as the CK Client log hint: printf %s "$PSK" | sha256sum | cut -c1-8
        self.assertEqual(app.snell_psk_fp("0123456789abcdef0123456789abcdef"), "3eb1bd43"); self.assertEqual(app.snell_psk_fp(""), "")
        app.snell_key_add({}); app.snell_acct_save({"u": "ali", "key": "k1"}); a = app.snell_accts()[0]
        self.assertEqual(app.snell_acct_row(a, "h")["fp"], app.snell_psk_fp(a["psk"]))
        st = app.snell_state("h"); self.assertEqual(st["keys"][0]["fp"], app.snell_psk_fp(a["psk"])); self.assertIn("fp", st)

    def test_snell_v6_official_release_mode_and_config(self):
        # Surge's v6.0.0: official download, mode default/unshaped (unsafe-raw not offered), accepts v6 clients only; no obfs
        self.assertEqual(app.SNELL_REL["6"], "v6.0.0"); started = []
        keep = app.snell_install_job; app.snell_install_job = lambda v, r: started.append((v, r))
        try:
            import time as _t
            self.assertEqual(app.snell_install({"ver": "6"})[0], 200); _t.sleep(0.2); self.assertEqual(started, [("6", "v6.0.0")])
        finally: app.snell_install_job = keep; app.SNELLS["run"] = False
        self.assertEqual(app.snell_key_add({"ver": "6", "mode": "unsafe-raw"})[0], 400)
        self.assertEqual(app.snell_key_add({"ver": "6", "mode": "unshaped"})[0], 200); self.assertEqual(app.snell_key_add({"ver": "6"})[0], 200)
        self.assertEqual(app.snell_key_add({"ver": "5", "mode": "unshaped"})[0], 200)                  # mode is ignored outside v6
        ks = {k["id"]: k for k in app.snell_keys()}; self.assertEqual((ks["k1"]["mode"], ks["k2"]["mode"], ks["k3"]["mode"]), ("unshaped", "default", "default"))
        app.snell_acct_save({"u": "ali", "key": "k1"}); a = app.snell_accts()[0]; self.assertEqual(a["mode"], "unshaped")
        conf = open(app.SNELL_DIR + "/ali.conf").read()
        self.assertIn("mode = unshaped", conf); self.assertNotIn("ipv6", conf); self.assertNotIn("obfs", conf)
        app.snell_acct_save({"u": "bob", "key": "k2"}); self.assertNotIn("mode", open(app.SNELL_DIR + "/bob.conf").read())    # default mode: key left out
        app.snell_acct_save({"u": "cy", "key": "k3"}); self.assertIn("ipv6 = false", open(app.SNELL_DIR + "/cy.conf").read())  # v5 keeps the old line
        y = app.snell_acct_file("ali", "clash", "h")[0]; self.assertIn("version: 6", y); self.assertIn("mode: unshaped", y); self.assertNotIn("obfs-opts", y)
        self.assertEqual(json.loads(app.snell_acct_file("ali", "json", "h")[0])["mode"], "unshaped")
        self.assertIn("only v6 clients can connect", app.snell_acct_file("ali", "text", "h")[0])
        self.assertNotIn("mode:", app.snell_acct_file("bob", "clash", "h")[0])
        self.assertTrue(any(k["mode"] == "unshaped" for k in app.snell_state("h")["keys"]))

    def test_obfs_tls_is_refused_for_v4_and_v5(self):
        # field result with the reference client against Surge's v4.1.1 / v5.0.1: tls failed, http and off worked
        self.assertEqual(app.snell_key_add({"ver": "4", "obfs": "tls"})[0], 400); self.assertEqual(app.snell_key_add({"ver": "5", "obfs": "tls"})[0], 400)
        self.assertEqual(app.snell_key_add({"ver": "5", "obfs": "http"})[0], 200); self.assertEqual(app.snell_key_add({"ver": "4", "obfs": "off"})[0], 200)
        self.assertEqual(app.snell_key_add({"ver": "3", "obfs": "tls"})[0], 200)                    # v3 + tls is the verified combination

    def test_over_quota_or_expired(self):
        a = {"name": "x", "port": 21001, "psk": "a" * 32, "q": 1.0, "exp": 0, "lim": 1, "used": 0}
        self.assertFalse(app.snell_acct_over(a)); a["used"] = 1073741824; self.assertTrue(app.snell_acct_over(a))
        a.update(q=0.0, used=0, exp=100); self.assertTrue(app.snell_acct_over(a, today=100)); self.assertFalse(app.snell_acct_over(a, today=99))

    def test_tick_counts_bytes_and_stops_when_over(self):
        a = {"name": "x", "port": 21001, "psk": "a" * 32, "q": 1.0, "exp": 0, "lim": 1, "used": 0, "obfs": "off", "ver": "5"}
        act = lambda b, on=True: {"active": on, "bytes": b}
        self.assertEqual(app.snell_acct_tick(a, {}, act(1500), {}), 0); self.assertEqual(a["used"], 0)     # first sample is the baseline
        self.assertEqual(app.snell_acct_tick(a, {}, act(3000), {}), 1500); self.assertEqual(a["used"], 1500)
        self.assertEqual(app.snell_acct_tick(a, {}, act(100), {}), 100); self.assertEqual(a["used"], 1600)  # the process restarted: counter starts again
        self.assertEqual(app.snell_acct_tick(a, {}, act(None), {}), 0)                                       # no accounting data: nothing is added
        a["used"] = 1073741824; self.log.clear()
        app.snell_acct_tick(a, {}, act(5), {}); self.assertIn(["systemctl", "stop", "sshplus-snell@x.service"], self.log)
        self.log.clear(); a["used"] = 0; app.snell_acct_tick(a, app.snell_cfg(), act(5, False), {})                       # stopped but not over: started again
        self.assertIn(["systemctl", "start", "sshplus-snell@x.service"], self.log)

    def test_unit_info_one_call_for_all_accounts(self):
        out = ("Id=sshplus-snell@ali.service\nActiveState=active\nIPIngressBytes=100\nIPEgressBytes=50\n\n"
               "Id=sshplus-snell@bob.service\nActiveState=inactive\nIPIngressBytes=18446744073709551615\nIPEgressBytes=18446744073709551615\n\n"
               "Id=sshplus-snell@cy.service\nActiveState=active\nIPIngressBytes=[not set]\nIPEgressBytes=[not set]\n")
        calls = []
        app.cmd = lambda c, *a, **k: (calls.append(c) or (0, out, ""))
        info = app.snell_unit_info([{"name": "ali"}, {"name": "bob"}, {"name": "cy"}])
        self.assertEqual(len(calls), 1)
        self.assertEqual(info, {"ali": {"active": True, "bytes": 150}, "bob": {"active": False, "bytes": None}, "cy": {"active": True, "bytes": None}})
        self.assertEqual(app.snell_unit_info([]), {})

    def test_ips_by_port_single_ss_call(self):
        out = ("0 0 10.0.0.1:21001 198.51.100.7:5000\n0 0 10.0.0.1:21001 198.51.100.7:5001\n0 0 10.0.0.1:21002 203.0.113.9:4000\n0 0 10.0.0.1:22 192.0.2.1:50\n")
        self.assertEqual(app.snell_ips_by_port(out), {21001: ["198.51.100.7"], 21002: ["203.0.113.9"], 22: ["192.0.2.1"]})

    def test_loop_does_not_overwrite_edits_made_meanwhile(self):
        app.snell_key_add({}); app.snell_key_add({}); app.snell_acct_save({"u": "ali", "key": "k1"}); app.snell_acct_save({"u": "bob", "key": "k2"})
        counters = iter([5000, 9000])
        def fake(c, *a, **k):
            if c[:2] == ["systemctl", "show"]:
                v = next(counters)
                return 0, "\n\n".join("Id=sshplus-snell@%s.service\nActiveState=active\nIPIngressBytes=%d\nIPEgressBytes=0" % (n, v) for n in ("ali", "bob")), ""
            return 0, "", ""
        app.cmd = fake
        app.snell_loop_once()                                                                       # baseline
        orig = app.snell_acct_tick
        def tick_then_edit(a, c, info, table, now=None):                                           # an edit and a delete land while the loop is working
            d = orig(a, c, info, table, now)
            if a["name"] == "bob": app.snell_acct_save({"edit": 1, "u": "ali", "q": "7"}); app.snell_acct_del({"u": "bob"})
            return d
        app.snell_acct_tick = tick_then_edit
        try: app.snell_loop_once()
        finally: app.snell_acct_tick = orig
        accts = {x["name"]: x for x in app.snell_accts()}
        self.assertEqual(list(accts), ["ali"]); self.assertEqual(accts["ali"]["q"], 7.0); self.assertEqual(accts["ali"]["used"], 4000)   # edit kept, deleted account not revived, bytes counted

    def test_snell_state_is_part_of_the_backup(self):
        self.assertIn(self.keep["SNELLF"], app.BK_FILES)

    def test_device_limit_keeps_the_first_addresses(self):
        seen = {"1.1.1.1": 10, "2.2.2.2": 20, "3.3.3.3": 30}
        self.assertEqual(app.snell_limit_victims(["3.3.3.3", "1.1.1.1", "2.2.2.2"], seen, 2), ["3.3.3.3"])
        self.assertEqual(app.snell_limit_victims(["1.1.1.1"], seen, 1), []); self.assertEqual(app.snell_limit_victims(["1.1.1.1", "2.2.2.2"], seen, 0), ["2.2.2.2"])

    def test_client_ips_parse(self):
        out = "0 0 10.0.0.1:21001 198.51.100.7:5000\n0 0 10.0.0.1:21001 198.51.100.7:5001\n0 0 10.0.0.1:21001 [::ffff:203.0.113.9]:4000\n"
        app.cmd = lambda c, *a, **k: (0, out, ""); self.assertEqual(app.snell_client_ips(21001), ["198.51.100.7", "203.0.113.9"])

    def test_not_installed(self):
        os.remove(app.SNELL_BIN); self.assertEqual(app.snell_acct_save({"u": "ali"})[0], 400)

class AmneziaWG31(unittest.TestCase):
    PUB = "P" * 43 + "="

    def setUp(self):
        import tempfile
        self.d = tempfile.mkdtemp(); self.log = []; self.dump = ""; self.n = [0]
        names = ("AWGF", "AWG_CONF", "AWG_ENV", "SNELLF", "awg_bin", "cmd", "enc", "dec", "awg_fw", "awg_keypair", "awg_genkey", "awg_kernel_ok31", "pub_ip", "sshd_ports", "fw_kind")
        self.keep = {k: getattr(app, k) for k in names}
        app.AWGF = self.d + "/awg.json"; app.AWG_CONF = self.d + "/awg0.conf"; app.AWG_ENV = self.d + "/awg.env"; app.SNELLF = self.d + "/snell.json"
        app.enc = lambda x: x; app.dec = lambda x: x; app.awg_bin = lambda: "/usr/bin/awg"; app.awg_fw = lambda *a, **k: "none"; app.fw_kind = lambda: "none"
        app.awg_kernel_ok31 = lambda: True; app.pub_ip = lambda: ("203.0.113.5", True); app.sshd_ports = lambda: {22}
        def kp():
            self.n[0] += 1; return ("%043d=" % self.n[0], "K%042d=" % self.n[0], "")
        app.awg_keypair = kp; app.awg_genkey = lambda: ("H" * 43 + "=", "")
        def fake(c, *a, **k):
            if c[:3] == ["/usr/bin/awg", "show", "awg0"] and c[3] == "dump": return (0, self.dump, "") if self.dump is not None else (1, "", "")
            self.log.append(c); return 0, "", ""
        app.cmd = fake

    def tearDown(self):
        for k, v in self.keep.items(): setattr(app, k, v)

    def enable(self, profile="3.1", port=40000):
        r = app.awg_toggle({"on": 1, "port": port, "profile": profile}); self.assertEqual(r[0], 200, r)

    def test_profile_31_parameters_follow_the_documented_rules(self):
        for _ in range(300):
            p = app.awg_params_new("3.1", "H" * 43 + "=")
            self.assertEqual(app.awg_params_ok(p, "3.1")[1], "", p)
            self.assertEqual((p["h1"], p["h2"], p["h3"], p["h4"]), ("1", "2", "3", "4"))
            self.assertTrue(3 <= p["jc"] <= 6 and 40 <= p["jmin"] <= 89 and p["jmin"] + 50 <= p["jmax"] <= p["jmin"] + 250)
            self.assertTrue(15 <= p["s1"] <= 150 and 15 <= p["s2"] <= 150 and p["s1"] + 56 != p["s2"])
            self.assertTrue(12 <= p["s3"] <= 55 and p["s3"] != p["s2"] + 28 and 12 <= p["s4"] <= 27 and p["s4"] != 16)
            self.assertEqual((p["cpa"], p["hpk"]), ("32-128", "H" * 43 + "="))

    def test_profile_20_has_random_ranges_and_no_header_key(self):
        for _ in range(100):
            p = app.awg_params_new("2.0"); self.assertEqual(app.awg_params_ok(p, "2.0")[1], "", p)
            self.assertEqual((p["hpk"], p["cpa"]), ("", "")); self.assertTrue(8 <= p["s3"] <= 55 and 4 <= p["s4"] <= 27 and p["s4"] != 16)
            rg = sorted(app.awg_rng(p[k]) for k in ("h1", "h2", "h3", "h4"))
            self.assertTrue(all(a[0] >= 5 and a[0] < a[1] for a in rg) and all(rg[i][1] < rg[i + 1][0] for i in range(3)))

    def test_parameter_validation(self):
        good = app.awg_params_new("3.1", "H" * 43 + "=")
        for k, v, frag in (("jc", 123, "Jc"), ("s1", 11, "S1..S4"), ("s4", 16, "S4"), ("s3", good["s2"] + 28, "S3"), ("hpk", "short", "HeaderProtectionKey"),
                           ("h2", "1", "overlap"), ("h1", "0", "H1"), ("i1", "<c 4>", "I1"), ("cpa", "9-1", "ContentPadding"), ("jmax", good["jmin"], "Jmin")):
            r, er = app.awg_params_ok(dict(good, **{k: v}), "3.1"); self.assertIsNone(r, k); self.assertIn(frag, er, k)
        self.assertEqual(app.awg_params_ok(dict(good, s1=20, s2=76), "3.1")[1][:2], "S1")
        self.assertEqual(app.awg_params_ok(dict(good, i1="<b 0xf1><r 64><t>"), "3.1")[1], "")
        self.assertIsNone(app.awg_params_ok(good, "9.9")[0])
        self.assertIn("2.0 profile", app.awg_params_ok(dict(app.awg_params_new("2.0"), h1="1-2"), "2.0")[1])

    def test_kernel_rule(self):
        app.awg_kernel_ok31 = self.keep["awg_kernel_ok31"]; keep = app.cmd
        try:
            for uname, want in (("6.8.0-45-generic", True), ("6.7.0", True), ("6.1.0-13-amd64", False), ("5.15.0-100", False), ("7.0.1", True), ("", False)):
                app.cmd = lambda c, *a, **k: (0, uname, ""); self.assertEqual(app.awg_kernel_ok31(), want, uname)
        finally: app.cmd = keep

    def test_configs_carry_the_same_obfuscation_and_never_the_other_side_key(self):
        self.enable(); app.awg_peer_save({"u": "ali"}); c = app.awg_cfg(); x = c["peers"][0]
        srv = app.awg_server_conf(c); cli = app.awg_client_conf(c, x, "203.0.113.5")
        for line in ("Jc = %d" % c["params"]["jc"], "S3 = %d" % c["params"]["s3"], "H1 = 1", "H4 = 4", "HeaderProtectionKey = " + "H" * 43 + "=", "ContentPaddingAddition = 32-128"):
            self.assertIn(line, srv); self.assertIn(line, cli)
        self.assertIn("AllowedIPs = 10.77.0.2/32", srv); self.assertNotIn("Address", srv); self.assertIn("ListenPort = 40000", srv)
        self.assertIn("MTU = 1280", cli); self.assertIn("AllowedIPs = 0.0.0.0/0, ::/0", cli); self.assertIn("Endpoint = 203.0.113.5:40000", cli)
        self.assertIn("PrivateKey = " + x["priv"], cli); self.assertNotIn(x["priv"], srv); self.assertNotIn(c["spriv"], cli); self.assertIn("PublicKey = " + c["spub"], cli)
        self.assertEqual(oct(os.stat(app.AWG_CONF).st_mode & 0o777), "0o600")
        self.assertNotIn("HeaderProtectionKey", app.awg_server_conf(dict(c, profile="2.0", params=app.awg_params_new("2.0"))))

    def test_accounts_lifecycle(self):
        self.assertEqual(app.awg_peer_save({"u": "ali"})[0], 400)                                 # not enabled yet
        self.enable()
        self.assertEqual(app.awg_peer_save({"u": "bad name"})[0], 400)
        self.assertEqual(app.awg_peer_save({"u": "ali", "q": "5", "d": "10"})[0], 200); self.assertEqual(app.awg_peer_save({"u": "ali"})[0], 400)
        self.assertEqual(app.awg_peer_save({"u": "bob"})[0], 200)
        ps = {x["name"]: x for x in app.awg_cfg()["peers"]}
        self.assertEqual((ps["ali"]["ip"], ps["bob"]["ip"], ps["ali"]["q"]), ("10.77.0.2", "10.77.0.3", 5.0)); self.assertGreater(ps["bob"]["exp"], 0)   # 30 days by default
        old = ps["ali"]["pub"]
        self.assertEqual(app.awg_peer_save({"edit": 1, "u": "ali", "newkey": 1, "d": "0", "q": "7", "rst": 1})[0], 200)
        a = [x for x in app.awg_cfg()["peers"] if x["name"] == "ali"][0]; self.assertNotEqual(a["pub"], old); self.assertEqual((a["ip"], a["q"], a["used"]), ("10.77.0.2", 7.0, 0))
        self.assertIn(["/usr/bin/awg", "set", "awg0", "peer", old, "remove"], self.log)             # the old key is removed from the running interface
        self.assertEqual(app.awg_peer_save({"edit": 1, "u": "ali", "never": 1})[0], 200); self.assertEqual([x for x in app.awg_cfg()["peers"] if x["name"] == "ali"][0]["exp"], 0)
        self.assertEqual(app.awg_peer_del({"u": "ali"})[0], 200); self.assertEqual(app.awg_peer_save({"u": "cy"})[0], 200)
        self.assertEqual([x["ip"] for x in app.awg_cfg()["peers"] if x["name"] == "cy"], ["10.77.0.2"])    # a freed address is reused
        self.assertEqual(app.awg_peer_save({"edit": 1, "u": "nobody"})[0], 404); self.assertEqual(app.awg_peer_del({"u": "nobody"})[0], 404)

    def test_over_accounts_are_left_out_of_the_server_file(self):
        self.enable(); app.awg_peer_save({"u": "ali", "q": "1"}); app.awg_peer_save({"u": "bob"}); c = app.awg_cfg()
        c["peers"][0]["used"] = 1073741824; self.assertTrue(app.awg_over(c["peers"][0])); txt = app.awg_server_conf(c)
        self.assertNotIn(c["peers"][0]["pub"], txt); self.assertIn(c["peers"][1]["pub"], txt)
        c["peers"][1]["exp"] = 100; self.assertTrue(app.awg_over(c["peers"][1], today=100)); self.assertFalse(app.awg_over(c["peers"][1], today=99))

    def test_dump_parse_and_monitor_loop(self):
        self.enable(); app.awg_peer_save({"u": "ali", "q": "1"}); app.awg_peer_save({"u": "bob"}); c = app.awg_cfg(); a, b = c["peers"]
        def dump(arx, atx, brx=0, btx=0, hs=0):
            return ("PRIV\tPUB\t40000\toff\t...\n%s\t(none)\t198.51.100.7:5000\t10.77.0.2/32\t%d\t%d\t%d\toff\n%s\t(none)\t(none)\t10.77.0.3/32\t0\t%d\t%d\toff\n"
                    % (a["pub"], hs, arx, atx, b["pub"], brx, btx))
        self.dump = dump(100, 50, hs=int(time.time()) - 5); rows = app.awg_dump()
        self.assertEqual(rows[a["pub"]], {"ep": "198.51.100.7", "hs": rows[a["pub"]]["hs"], "rx": 100, "tx": 50}); self.assertEqual(rows[b["pub"]]["ep"], "")
        app.AWG_LASTC.clear(); app.awg_loop_once()                                                    # baseline
        self.assertEqual([x["used"] for x in app.awg_cfg()["peers"]], [0, 0])
        self.dump = dump(1100, 950); app.awg_loop_once(); self.assertEqual(app.awg_cfg()["peers"][0]["used"], 1900)
        self.dump = dump(50, 50); app.awg_loop_once(); self.assertEqual(app.awg_cfg()["peers"][0]["used"], 2000)   # counters restarted with the interface
        self.dump = dump(1073741824, 0); self.log.clear(); app.awg_loop_once()                       # ali is over her 1 GB: removed from the interface
        self.assertIn(["/usr/bin/awg", "set", "awg0", "peer", a["pub"], "remove"], self.log)
        self.assertNotIn(a["pub"], open(app.AWG_CONF).read())                                         # and from the file a restart would read
        self.dump = "PRIV\tPUB\t40000\toff\n%s\t(none)\t(none)\t10.77.0.3/32\t0\t0\t0\toff\n" % b["pub"]; self.log.clear(); app.awg_loop_once()
        self.assertFalse(any(x[3:5] == ["peer", a["pub"]] and "allowed-ips" in x for x in self.log))   # still over: not added back
        app.awg_peer_save({"edit": 1, "u": "ali", "rst": 1, "q": "0"}); self.log.clear(); app.awg_loop_once()
        self.assertTrue(any(x[:5] == ["/usr/bin/awg", "set", "awg0", "peer", a["pub"]] and "allowed-ips" in x for x in self.log))   # renewed: back on the interface
        self.dump = None; app.awg_loop_once()                                                         # interface down: nothing happens

    def test_loop_does_not_overwrite_an_edit_made_meanwhile(self):
        self.enable(); app.awg_peer_save({"u": "ali"}); app.awg_peer_save({"u": "bob"}); a, b = app.awg_cfg()["peers"]
        mk = lambda n: "PRIV\tPUB\t40000\toff\n%s\t(none)\t(none)\t10.77.0.2/32\t0\t%d\t0\toff\n%s\t(none)\t(none)\t10.77.0.3/32\t0\t%d\t0\toff\n" % (a["pub"], n, b["pub"], n)
        app.AWG_LASTC.clear(); self.dump = mk(1000); app.awg_loop_once()
        orig = app.awg_dump
        def dump_then_edit():
            r = orig(); app.awg_peer_save({"edit": 1, "u": "ali", "q": "9"}); app.awg_peer_del({"u": "bob"}); return r
        self.dump = mk(5000); app.awg_dump = dump_then_edit
        try: app.awg_loop_once()
        finally: app.awg_dump = orig
        ps = {x["name"]: x for x in app.awg_cfg()["peers"]}; self.assertEqual(list(ps), ["ali"]); self.assertEqual(ps["ali"]["q"], 9.0); self.assertEqual(ps["ali"]["used"], 4000)

    def test_toggle_rules(self):
        app.awg_bin = lambda: ""; self.assertEqual(app.awg_toggle({"on": 1})[0], 400)
        app.awg_bin = lambda: "/usr/bin/awg"
        app.awg_kernel_ok31 = lambda: False; self.assertEqual(app.awg_toggle({"on": 1, "profile": "3.1"})[0], 400)         # old kernel: no 3.1
        self.assertEqual(app.awg_toggle({"on": 1, "profile": "2.0", "port": 40000})[0], 200); self.assertEqual(app.awg_cfg()["profile"], "2.0")
        app.awg_toggle({"on": 0}); self.assertFalse(app.awg_cfg()["on"])
        app.awg_kernel_ok31 = lambda: True
        self.assertEqual(app.awg_toggle({"on": 1, "profile": "9"})[0], 400); self.assertEqual(app.awg_toggle({"on": 1, "port": 80})[0], 400)
        app.wjson(app.SNELLF, {"keys": [{"port": 21000}], "accts": []}); self.assertEqual(app.awg_toggle({"on": 1, "port": 21000})[0], 400)   # Snell v5 also listens on UDP
        self.assertEqual(app.awg_toggle({"on": 1, "port": 7300})[0], 400)                                               # UDPGW
        r = app.awg_toggle({"on": 1, "profile": "3.1", "port": 40000}); self.assertEqual((r[0], r[1]["regenerated"]), (200, True))   # profile changed: new parameters
        self.assertTrue(app.awg_cfg()["params"]["hpk"]); self.assertEqual(app.awg_toggle({"on": 1})[1]["regenerated"], False)
        self.assertEqual(app.awg_cfg()["port"], 40000)
        self.assertTrue(app.snell_port_taken(40000))                                                                    # and Snell keeps off the AmneziaWG port

    def test_random_port_is_in_range_and_avoids_51820(self):
        for _ in range(30): p = app.awg_random_port(); self.assertTrue(10000 <= p <= 59999 and p not in (51820, 51821))

    def test_files_in_every_format(self):
        self.enable(); app.awg_peer_save({"u": "ali"}); x = app.awg_cfg()["peers"][0]
        t, fn = app.awg_peer_file("ali", "conf", "203.0.113.5"); self.assertEqual(fn, "ck-ali.conf"); self.assertIn("[Peer]", t); self.assertIn("PrivateKey = " + x["priv"], t)
        t, fn = app.awg_peer_file("ali", "json", "h.example"); self.assertEqual(fn, "ck-ali-json.json"); j = json.loads(t)
        self.assertEqual((j["server"], j["port"], j["address"], j["mtu"], j["profile"]), ("h.example", 40000, "10.77.0.2/32", 1280, "3.1")); self.assertEqual(j["params"]["h1"], "1")
        t, fn = app.awg_peer_file("ali", "text", "bad host!"); self.assertEqual(fn, "ck-ali-text.txt"); self.assertIn("203.0.113.5", t); self.assertIn("3.1", t)
        self.assertIsNone(app.awg_peer_file("ali", "xml", "h")); self.assertIsNone(app.awg_peer_file("nobody", "conf", "h"))

    def test_capture_verdicts(self):
        v = app.awg_verdict
        self.assertEqual(v(0, False, "", None, False), "none"); self.assertEqual(v(5, True, "", None, False), "params"); self.assertEqual(v(5, True, "1.2.3.4", None, False), "handshake")
        self.assertEqual(v(5, True, "1.2.3.4", 30, False), "ok"); self.assertEqual(v(5, True, "1.2.3.4", 400, False), "handshake"); self.assertEqual(v(0, True, "1.2.3.4", 400, False), "none")
        self.assertEqual(v(0, True, "1.2.3.4", 30, True), "over"); self.assertEqual(app.awg_capture("nobody")[0], 404)

    def test_state_and_backup(self):
        self.assertIn(self.keep["AWGF"], app.BK_FILES)
        st = app.awg_state(); self.assertEqual((st["installed"], st["on"], st["peers"], st["mtu"]), (True, False, [], 1280)); self.assertTrue(st["ok31"])
        self.enable(); app.awg_peer_save({"u": "ali"}); self.dump = None; st = app.awg_state()
        self.assertNotIn("hpk", st["params"]); self.assertEqual(len(st["params"]["hpk_fp"]), 8); self.assertEqual(st["peers"][0]["u"], "ali"); self.assertFalse(st["peers"][0]["present"])

class VlessReality(unittest.TestCase):
    def setUp(self):
        import tempfile
        self.d = tempfile.mkdtemp(); self.log = []; self.stats = {}; self.sites = {}; self.ss = ""; self.ipt = ""
        app.RL_IPSEEN.clear(); app.RL_BLOCKED.clear(); app.RL_SEEN.clear()
        names = ("RLF", "RL_DIR", "RL_CONF", "RL_BIN", "RL_ACCESS", "RL_SEEN_F", "SNELLF", "AWGF", "PORTS", "cmd", "enc", "dec", "fw_kind", "listen_ports", "tls_taken", "sshd_ports", "pub_ip")
        self.keep = {k: getattr(app, k) for k in names}
        app.RLF = self.d + "/reality.json"; app.RL_DIR = self.d + "/xray"; app.RL_CONF = self.d + "/xray/config.json"; app.RL_BIN = self.d + "/xray-bin"
        app.SNELLF = self.d + "/snell.json"; app.AWGF = self.d + "/awg.json"; app.PORTS = self.d + "/ports.json"; app.RL_ACCESS = self.d + "/access.log"; app.RL_SEEN_F = self.d + "/seen-rl.json"; open(app.RL_BIN, "w").write("x")
        app.wjson(app.PORTS, {"ssh": 22, "db": [442, 444], "tdb": [2087], "gdb": [4455]})
        app.enc = lambda x: x; app.dec = lambda x: x; app.fw_kind = lambda: "none"; app.listen_ports = lambda: {}; app.tls_taken = lambda c=None: set()
        app.sshd_ports = lambda: {22}; app.pub_ip = lambda: ("203.0.113.5", True)
        def fake(c, *a, **k):
            if c[0] == "curl":
                host = c[-1].split("//")[1].rstrip("/"); return self.sites.get(host, (28, "", "timeout"))
            if c[:2] == ["ss", "-tnH"]: return 0, self.ss, ""
            if c[:3] == ["iptables", "-S", "INPUT"]: return 0, self.ipt, ""
            if len(c) > 2 and c[1:3] == ["api", "statsquery"]:
                items = [{"name": "user>>>%s>>>traffic>>>%s" % (n, dr), "value": str(v // 2)} for n, v in self.stats.items() for dr in ("uplink", "downlink")]
                self.stats = {}; return 0, json.dumps({"stat": items}), ""
            self.log.append(c); return 0, "", ""
        app.cmd = fake

    def tearDown(self):
        for k, v in self.keep.items(): setattr(app, k, v)

    def site(self, host, ms, h2="2"): self.sites[host] = (0, "%s %.3f" % (h2, ms / 1000.0), "")

    def enable(self, **kw):
        self.site("www.apple.com", 40); r = app.rl_toggle(dict({"on": 1}, **kw)); self.assertEqual(r[0], 200, r); return r

    def test_keys_are_base64url_x25519_pairs(self):
        a = app.rl_keypair(); b = app.rl_keypair()
        self.assertEqual(a[2], ""); self.assertTrue(app.RL_KEY_RE.match(a[0]) and app.RL_KEY_RE.match(a[1])); self.assertNotEqual(a[0], b[0])
        import base64
        from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
        from cryptography.hazmat.primitives import serialization as S
        raw = base64.urlsafe_b64decode(a[0] + "="); pub = X25519PrivateKey.from_private_bytes(raw).public_key().public_bytes(S.Encoding.Raw, S.PublicFormat.Raw)
        self.assertEqual(app.rl_b64(pub), a[1])                                                  # the public key really belongs to the private key
        old = "Private key: %s\nPublic key: %s\n" % (a[0], a[1]); new = "PrivateKey: %s\nPassword (PublicKey): %s\nHash32: xyz\n" % (a[0], a[1])
        self.assertEqual(app.rl_parse_x25519(old), (a[0], a[1])); self.assertEqual(app.rl_parse_x25519(new), (a[0], a[1])); self.assertIsNone(app.rl_parse_x25519("nonsense"))

    def test_site_test_and_choice(self):
        self.site("www.microsoft.com", 90); self.site("www.apple.com", 40); self.site("www.samsung.com", 20, h2="1.1")      # fastest but no HTTP/2
        res, best = app.rl_scan()
        self.assertEqual(best, "www.apple.com"); by = {r["host"]: r for r in res}
        self.assertEqual((by["www.apple.com"]["ms"], by["www.apple.com"]["h2"]), (40, True)); self.assertFalse(by["www.samsung.com"]["h2"]); self.assertFalse(by["www.amazon.com"]["ok"])
        self.assertEqual(app.rl_pick_site([{"host": "a.example", "ok": False, "ms": 0, "h2": False}]), "")

    def test_port_choice(self):
        self.assertEqual(app.rl_pick_port(), 443); app.listen_ports = lambda: {443: {"nginx"}}; self.assertEqual(app.rl_pick_port(), 8443)
        app.tls_taken = lambda c=None: {8443}; self.assertEqual(app.rl_pick_port(), 4443)
        self.assertEqual(app.rl_pick_port(443), 0); self.assertEqual(app.rl_pick_port(9999), 9999)
        app.wjson(app.SNELLF, {"keys": [{"port": 4443}], "accts": []}); self.assertEqual(app.rl_pick_port(), 2083)                  # Snell ports are respected
        app.wjson(app.PORTS, {"db": [2083, 444]}); self.assertEqual(app.rl_pick_port(), 2087); self.assertEqual(app.rl_pick_port(444), 0)   # so are the Dropbear ports

    def test_automatic_enable_builds_the_best_config(self):
        app.RL_BIN = self.d + "/missing"; self.assertEqual(app.rl_toggle({"on": 1})[0], 400); app.RL_BIN = self.d + "/xray-bin"
        self.assertEqual(app.rl_toggle({"on": 1})[0], 400)                                         # no site answered: a clear refusal
        self.site("www.microsoft.com", 90); self.site("www.apple.com", 40)
        r = app.rl_toggle({"on": 1}); self.assertEqual(r[0], 200); c = app.rl_cfg()
        self.assertEqual((c["on"], c["port"], c["sni"], c["fp"]), (True, 443, "www.apple.com", "chrome")); self.assertTrue(c["pbk"] and c["priv"] and len(c["sid"]) == 8)
        self.assertIn(["systemctl", "restart", "sshplus-xray"], self.log); self.assertEqual(len(c["tests"]), len(app.RL_CANDIDATES))
        cfg = json.load(open(app.RL_CONF)); inb = {i["tag"]: i for i in cfg["inbounds"]}["reality-in"]; rs = inb["streamSettings"]["realitySettings"]
        self.assertEqual((inb["port"], inb["protocol"], inb["settings"]["decryption"], inb["streamSettings"]["security"]), (443, "vless", "none", "reality"))
        self.assertEqual((rs["dest"], rs["serverNames"], rs["shortIds"], rs["privateKey"]), ("www.apple.com:443", ["www.apple.com"], [c["sid"]], c["priv"])); self.assertNotEqual(rs["privateKey"], c["pbk"])
        self.assertEqual({i["tag"]: i for i in cfg["inbounds"]}["api"]["port"], app.RL_API_PORT); self.assertIn("StatsService", cfg["api"]["services"])
        self.assertEqual(cfg["routing"]["rules"][0], {"type": "field", "inboundTag": ["api"], "outboundTag": "api"}); self.assertTrue(cfg["policy"]["levels"]["0"]["statsUserUplink"])
        self.assertEqual(oct(os.stat(app.RL_CONF).st_mode & 0o777), "0o640")
        keys = (c["priv"], c["pbk"], c["sid"]); r = app.rl_toggle({"on": 1}); c2 = app.rl_cfg(); self.assertEqual((c2["priv"], c2["pbk"], c2["sid"]), keys)   # enabling again keeps the keys
        self.assertEqual(app.rl_toggle({"on": 0})[0], 200); self.assertFalse(app.rl_cfg()["on"]); self.assertIn(["systemctl", "disable", "--now", "sshplus-xray"], self.log)

    def test_enable_validation(self):
        self.assertEqual(app.rl_toggle({"on": 1, "sni": "bad host!"})[0], 400); self.assertEqual(app.rl_toggle({"on": 1, "fp": "netscape", "sni": "www.apple.com"})[0], 400)
        r = app.rl_toggle({"on": 1, "sni": "www.example.org", "port": 8443, "fp": "firefox"}); self.assertEqual(r[0], 200); c = app.rl_cfg()
        self.assertEqual((c["sni"], c["port"], c["fp"]), ("www.example.org", 8443, "firefox"))                                 # an own SNI skips the site scan
        app.listen_ports = lambda: {9000: {"x"}}; app.rl_toggle({"on": 0}); self.assertEqual(app.rl_toggle({"on": 1, "sni": "www.example.org", "port": 9000})[0], 400)

    def test_accounts_and_links(self):
        self.assertEqual(app.rl_peer_save({"u": "ali"})[0], 400); self.enable()
        self.assertEqual(app.rl_peer_save({"u": "bad name"})[0], 400); self.assertEqual(app.rl_peer_save({"u": "ali", "q": "5", "d": "10"})[0], 200); self.assertEqual(app.rl_peer_save({"u": "ali"})[0], 400)
        c = app.rl_cfg(); x = c["peers"][0]; self.assertTrue(app.RL_UUID_RE.match(x["uuid"])); self.assertEqual(x["q"], 5.0)
        inb = {i["tag"]: i for i in json.load(open(app.RL_CONF))["inbounds"]}["reality-in"]; self.assertEqual(inb["settings"]["clients"], [{"id": x["uuid"], "flow": "xtls-rprx-vision", "email": "ali", "level": 0}])
        link = app.rl_peer_file("ali", "link", "203.0.113.5")[0].strip()
        self.assertTrue(link.startswith("vless://%s@203.0.113.5:443?" % x["uuid"])); self.assertTrue(link.endswith("#CK-ali"))
        for frag in ("encryption=none", "flow=xtls-rprx-vision", "security=reality", "sni=www.apple.com", "fp=chrome", "pbk=" + c["pbk"], "sid=" + c["sid"], "type=tcp"): self.assertIn(frag, link)
        y = app.rl_peer_file("ali", "clash", "h.example")[0]
        for frag in ("type: vless", "server: h.example", "uuid: " + x["uuid"], "flow: xtls-rprx-vision", "servername: www.apple.com", "public-key: " + c["pbk"], "short-id: " + c["sid"], "client-fingerprint: chrome"): self.assertIn(frag, y)
        j = json.loads(app.rl_peer_file("ali", "xray", "h.example")[0]); rs = j["outbounds"][0]["streamSettings"]["realitySettings"]
        self.assertEqual((rs["publicKey"], rs["shortId"], rs["serverName"]), (c["pbk"], c["sid"], "www.apple.com")); self.assertEqual(j["outbounds"][0]["settings"]["vnext"][0]["users"][0]["flow"], "xtls-rprx-vision")
        t, fn = app.rl_peer_file("ali", "text", "bad host!"); self.assertEqual(fn, "ck-ali-text.txt"); self.assertIn("203.0.113.5", t)
        self.assertIsNone(app.rl_peer_file("ali", "xml", "h")); self.assertIsNone(app.rl_peer_file("nobody", "link", "h"))
        self.log.clear(); self.assertEqual(app.rl_peer_save({"edit": 1, "u": "ali", "q": "5"})[0], 200); self.assertNotIn(["systemctl", "restart", "sshplus-xray"], self.log)   # nothing changed for Xray: no restart
        old = x["uuid"]; self.assertEqual(app.rl_peer_save({"edit": 1, "u": "ali", "newid": 1, "never": 1, "rst": 1})[0], 200)
        x = app.rl_cfg()["peers"][0]; self.assertNotEqual(x["uuid"], old); self.assertEqual(x["exp"], 0); self.assertIn(["systemctl", "restart", "sshplus-xray"], self.log)
        self.assertEqual(app.rl_peer_del({"u": "ali"})[0], 200); self.assertEqual(app.rl_peer_del({"u": "ali"})[0], 404)
        self.assertEqual(json.load(open(app.RL_CONF))["inbounds"][1]["settings"]["clients"], [])

    def test_accounting_and_enforcement(self):
        self.enable(); app.rl_peer_save({"u": "ali", "q": "1"}); app.rl_peer_save({"u": "bob"})
        self.stats = {"ali": 3000, "bob": 500}; app.rl_loop_once()
        self.assertEqual({x["name"]: x["used"] for x in app.rl_cfg()["peers"]}, {"ali": 3000, "bob": 500})
        self.stats = {"ali": 1073741824}; self.log.clear(); app.rl_loop_once()                       # ali is over her 1 GB: left out and Xray restarted
        self.assertIn(["systemctl", "restart", "sshplus-xray"], self.log)
        self.assertEqual([c["email"] for c in json.load(open(app.RL_CONF))["inbounds"][1]["settings"]["clients"]], ["bob"])
        self.log.clear(); app.rl_loop_once(); self.assertNotIn(["systemctl", "restart", "sshplus-xray"], self.log)      # no change: no restart
        app.rl_peer_save({"edit": 1, "u": "ali", "rst": 1, "q": "0"}); self.assertEqual(sorted(c["email"] for c in json.load(open(app.RL_CONF))["inbounds"][1]["settings"]["clients"]), ["ali", "bob"])
        self.assertTrue(app.rl_over({"q": 0, "used": 0, "exp": 100}, today=100)); self.assertFalse(app.rl_over({"q": 0, "used": 0, "exp": 100}, today=99))
        app.RL_BIN = self.d + "/missing"; app.rl_loop_once()                                         # not installed: nothing happens

    def test_stats_parse(self):
        self.stats = {"ali": 1000}; self.assertEqual(app.rl_stats(), {"ali": 1000}); self.assertEqual(app.rl_stats(), {})
        keep = app.cmd; app.cmd = lambda c, *a, **k: (0, "not json", ""); self.assertIsNone(app.rl_stats()); app.cmd = lambda c, *a, **k: (1, "", ""); self.assertIsNone(app.rl_stats()); app.cmd = keep

    def test_connection_test_verdicts(self):
        v = app.rl_verdict
        self.assertEqual(v(0, 0, False), "none"); self.assertEqual(v(3, 0, False), "auth"); self.assertEqual(v(3, 5000, False), "ok"); self.assertEqual(v(0, 5000, False), "ok"); self.assertEqual(v(3, 0, True), "over")
        self.assertEqual(app.rl_capture("nobody")[0], 404)

    def test_state_backup_and_ports(self):
        self.assertIn(self.keep["RLF"], app.BK_FILES)
        st = app.rl_state(); self.assertEqual((st["installed"], st["on"], st["peers"]), (True, False, []))
        self.enable(); app.rl_peer_save({"u": "ali"}); st = app.rl_state(); self.assertEqual((st["port"], st["sni"], st["peers"][0]["u"]), (443, "www.apple.com", "ali")); self.assertEqual(len(st["pbk_fp"]), 8)
        self.assertNotIn("uuid", st["peers"][0]); self.assertNotIn("priv", st); self.assertIn(443, app.snell_ports_used())            # Snell keys keep off the Reality port

    ACC = ("2026/12/02 10:00:00.1 from %s:%d accepted tcp:example.org:443 [reality-in >> direct] email: %s\n")

    def conn(self, *ips, port=443): return "".join("0 0 10.0.0.1:%d %s:%d\n" % (port, ip, 40000 + i) for i, ip in enumerate(ips))

    def test_access_log_parse_and_attribution(self):
        txt = (self.ACC % ("198.51.100.7", 5000, "ali") + "2026/12/02 10:00:01 from 198.51.100.8:6000 accepted udp:1.1.1.1:53 [reality-in >> direct] email: bob\n"
               + "garbage line\n2026/12/02 10:00:02 from [2001:db8::1]:7000 accepted tcp:x.example:443 [reality-in >> direct] email: cy\n"
               + self.ACC % ("198.51.100.7", 5001, "bob"))
        self.assertEqual(app.rl_attribution(txt), {"198.51.100.7": "bob", "198.51.100.8": "bob", "2001:db8::1": "cy"})      # the last account seen from an address wins
        self.assertEqual(app.rl_attribution(""), {})

    def test_config_writes_the_access_log_and_the_unit_may_write_it(self):
        self.enable(); self.assertEqual(json.load(open(app.RL_CONF))["log"], {"loglevel": "warning", "access": self.keep["RL_ACCESS"] if False else app.RL_ACCESS})
        self.assertEqual(self.keep["RL_ACCESS"], "/var/log/sshplus-xray/access.log")
        self.assertIn("LogsDirectory=sshplus-xray", open(os.path.join(ROOT, "systemd", "sshplus-xray.service")).read())

    def test_limit_cuts_the_newest_extra_ips_and_lets_them_back_later(self):
        self.enable(); app.rl_peer_save({"u": "ali", "l": "1"}); app.rl_peer_save({"u": "bob", "l": "0"})
        open(app.RL_ACCESS, "w").write(self.ACC % ("198.51.100.1", 1, "ali") + self.ACC % ("198.51.100.2", 2, "ali") + self.ACC % ("198.51.100.3", 3, "bob") + self.ACC % ("198.51.100.4", 4, "bob"))
        c = app.rl_cfg(); self.ss = self.conn("198.51.100.1", "198.51.100.3", "198.51.100.4")
        self.assertEqual(app.rl_limit_tick(c, now=100), [])                                         # ali has one address, bob is unlimited
        self.ss = self.conn("198.51.100.1", "198.51.100.2", "198.51.100.3", "198.51.100.4"); self.log.clear()
        self.assertEqual(app.rl_limit_tick(c, now=110), ["198.51.100.2"])                          # the newer address of ali is cut, bob keeps both
        self.assertIn(["iptables", "-I", "INPUT", "-s", "198.51.100.2", "-p", "tcp", "--dport", "443", "-m", "comment", "--comment", "sshplus-rl", "-j", "DROP"], self.log)
        self.assertIn(["ss", "-K", "state", "established", "sport", "=", ":443", "dst", "198.51.100.2"], self.log)
        self.log.clear(); self.assertEqual(app.rl_limit_tick(c, now=120), []); self.assertEqual(self.log, [])      # still blocked: nothing is repeated
        self.ss = self.conn("198.51.100.1", "198.51.100.2"); self.log.clear(); app.rl_limit_tick(c, now=500)       # after 5 minutes the rule is removed ...
        self.assertIn(["iptables", "-D", "INPUT", "-s", "198.51.100.2", "-p", "tcp", "--dport", "443", "-m", "comment", "--comment", "sshplus-rl", "-j", "DROP"], self.log)
        self.assertIn("198.51.100.2", app.RL_BLOCKED)                                                # ... and, still connected as an extra address, it is cut again

    def test_unknown_addresses_and_unlimited_accounts_are_left_alone(self):
        self.enable(); app.rl_peer_save({"u": "ali", "l": "1"}); open(app.RL_ACCESS, "w").write(self.ACC % ("198.51.100.1", 1, "ali"))
        self.ss = self.conn("198.51.100.1", "203.0.113.9"); self.assertEqual(app.rl_limit_tick(app.rl_cfg(), now=1), [])       # 203.0.113.9 never appeared in the log: not attributed
        app.rl_peer_save({"edit": 1, "u": "ali", "l": "0"}); self.assertEqual(app.rl_limit_tick(app.rl_cfg(), now=2), [])

    def test_limit_field_in_account_forms(self):
        self.enable(); self.assertEqual(app.rl_peer_save({"u": "ali", "l": "2"})[0], 200); self.assertEqual(app.rl_cfg()["peers"][0]["lim"], 2)
        app.rl_peer_save({"edit": 1, "u": "ali", "l": "99"}); self.assertEqual(app.rl_cfg()["peers"][0]["lim"], 50)
        app.rl_peer_save({"edit": 1, "u": "ali", "l": "0"}); self.assertEqual(app.rl_cfg()["peers"][0]["lim"], 0)
        app.rl_peer_save({"edit": 1, "u": "ali", "q": "3"}); self.assertEqual(app.rl_cfg()["peers"][0]["lim"], 0)          # an empty field changes nothing
        self.assertEqual(app.rl_peer_save({"edit": 1, "u": "ali", "l": "x"})[0], 400); self.assertEqual(app.rl_peer_save({"u": "bob"})[0], 200); self.assertEqual(app.rl_cfg()["peers"][1]["lim"], 0)

    def test_state_shows_connected_ips_and_blocks(self):
        self.enable(); app.rl_peer_save({"u": "ali", "l": "1"}); open(app.RL_ACCESS, "w").write(self.ACC % ("198.51.100.1", 1, "ali") + self.ACC % ("198.51.100.2", 2, "ali"))
        self.ss = self.conn("198.51.100.1", "198.51.100.2"); app.rl_limit_tick(app.rl_cfg(), now=1); row = app.rl_state()["peers"][0]
        self.assertEqual((row["lim"], sorted(row["ips"]), row["blocked"]), (1, ["198.51.100.1", "198.51.100.2"], ["198.51.100.2"]))

    def test_blocks_are_cleaned_up(self):
        self.enable(); app.rl_peer_save({"u": "ali", "l": "1"}); open(app.RL_ACCESS, "w").write(self.ACC % ("198.51.100.1", 1, "ali") + self.ACC % ("198.51.100.2", 2, "ali"))
        self.ss = self.conn("198.51.100.1", "198.51.100.2"); app.rl_limit_tick(app.rl_cfg(), now=1); self.log.clear()
        app.rl_toggle({"on": 0}); self.assertEqual(app.RL_BLOCKED, {}); self.assertTrue(any(x[:3] == ["iptables", "-D", "INPUT"] for x in self.log))     # switching Reality off removes the rules
        self.ipt = "-P INPUT ACCEPT\n-A INPUT -s 198.51.100.9/32 -p tcp -m tcp --dport 443 -m comment --comment sshplus-rl -j DROP\n-A INPUT -i lo -j ACCEPT\n"; self.log.clear()
        app.rl_unblock_all(); self.assertEqual([x for x in self.log if x[:2] == ["iptables", "-D"]], [["iptables", "-D", "INPUT", "-s", "198.51.100.9/32", "-p", "tcp", "-m", "tcp", "--dport", "443", "-m", "comment", "--comment", "sshplus-rl", "-j", "DROP"]])

    def test_access_log_tail_is_bounded(self):
        open(app.RL_ACCESS, "w").write("A" * 1000 + "\nlast line\n"); self.assertTrue(app.rl_log_tail(limit=20).endswith("last line\n")); self.assertLess(len(app.rl_log_tail(limit=20)), 30)
        os.truncate(app.RL_ACCESS, 40 * 1024 * 1024); app.rl_log_tail(); self.assertEqual(os.path.getsize(app.RL_ACCESS), 0)       # never grows past 32 MB
        os.remove(app.RL_ACCESS); self.assertEqual(app.rl_log_tail(), "")

class IpLimitsTogether(unittest.TestCase):
    """The simultaneous-IP limits of SSH, Snell, Reality (and the absence of one in AmneziaWG) must not touch each other."""
    ACC = ("2026/12/02 10:00:00.1 from %s:%d accepted tcp:example.org:443 [reality-in >> direct] email: %s\n")

    def setUp(self):
        import tempfile
        self.d = tempfile.mkdtemp(); self.log = []; self.ss = ""
        names = ("RLF", "RL_DIR", "RL_CONF", "RL_BIN", "RL_ACCESS", "RL_SEEN_F", "SNELLF", "SNELL_BIN", "SNELL_DIR", "SNELL_SEEN_F", "AWGF", "PORTS", "cmd", "enc", "dec", "fw_kind",
                 "listen_ports", "tls_taken", "sshd_ports", "pub_ip", "snell_fw")
        self.keep = {k: getattr(app, k) for k in names}
        for k, v in (("RLF", "/rl.json"), ("RL_DIR", "/xray"), ("RL_CONF", "/xray/config.json"), ("RL_BIN", "/xray-bin"), ("RL_ACCESS", "/access.log"), ("RL_SEEN_F", "/seen-rl.json"),
                     ("SNELLF", "/snell.json"), ("SNELL_BIN", "/snell-bin"), ("SNELL_DIR", "/snell"), ("SNELL_SEEN_F", "/seen-snell.json"), ("AWGF", "/awg.json"), ("PORTS", "/ports.json")): setattr(app, k, self.d + v)
        open(app.RL_BIN, "w").write("x"); open(app.SNELL_BIN, "w").write("x"); app.wjson(app.PORTS, {"db": [442, 444], "tdb": [2087], "gdb": [4455]})
        app.enc = lambda x: x; app.dec = lambda x: x; app.fw_kind = lambda: "none"; app.listen_ports = lambda: {}; app.tls_taken = lambda c=None: set(); app.sshd_ports = lambda: {22}
        app.pub_ip = lambda: ("203.0.113.5", True); app.snell_fw = lambda *a, **k: "none"
        app.RL_IPSEEN.clear(); app.RL_BLOCKED.clear(); app.RL_SEEN.clear(); app.SNELL_SEEN.clear(); app.SNELL_LIM["loaded"] = False
        def fake(c, *a, **k):
            if c[:2] == ["ss", "-tnH"]: return 0, self.ss, ""
            if c[0] == "curl": return 0, "2 0.020", ""
            self.log.append(c); return 0, "", ""
        app.cmd = fake

    def tearDown(self):
        for k, v in self.keep.items(): setattr(app, k, v)
        app.RL_IPSEEN.clear(); app.RL_BLOCKED.clear(); app.SNELL_SEEN.clear()

    def conn(self, port, *ips): return "".join("0 0 10.0.0.1:%d %s:%d\n" % (port, ip, 40000 + i) for i, ip in enumerate(ips))

    def setup_all(self):
        r = app.rl_toggle({"on": 1}); self.assertEqual(r[0], 200)
        app.rl_peer_save({"u": "rl1", "l": "1"})
        app.snell_key_add({"obfs": "off", "ver": "5", "port": "21000"}); app.snell_acct_save({"u": "sn1", "key": "k1", "l": "1"})
        open(app.RL_ACCESS, "w").write(self.ACC % ("198.51.100.1", 1, "rl1") + self.ACC % ("198.51.100.2", 2, "rl1"))

    def test_the_same_client_address_on_three_services_is_limited_per_service_only(self):
        self.setup_all(); rlport = app.rl_cfg()["port"]; snport = app.snell_accts()[0]["port"]
        # 198.51.100.1 is on every service, .2 is a second device of both limited accounts, plus an SSH (Dropbear 442) connection from .2
        self.ss = self.conn(rlport, "198.51.100.1", "198.51.100.2") + self.conn(snport, "198.51.100.1", "198.51.100.2") + self.conn(442, "198.51.100.2")
        self.log.clear(); app.rl_limit_tick(app.rl_cfg(), now=10)
        a = app.snell_accts()[0]; app.snell_acct_tick(a, app.snell_cfg(), {"active": True, "bytes": None}, app.snell_ips_by_port(), now=10)
        rl_cmds = [c for c in self.log if c[0] == "iptables" or (c[0] == "ss" and ":%d" % rlport in c)]; sn_cmds = [c for c in self.log if c[0] == "ss" and ":%d" % snport in c]
        # first-seen order is by time; both addresses were seen in the same pass, so the lower address keeps working and the higher is cut, on each service separately
        self.assertEqual([c for c in rl_cmds if c[0] == "iptables"], [["iptables", "-I", "INPUT", "-s", "198.51.100.2", "-p", "tcp", "--dport", str(rlport), "-m", "comment", "--comment", "sshplus-rl", "-j", "DROP"]])
        self.assertEqual(sn_cmds, [["ss", "-K", "state", "established", "sport", "=", ":%d" % snport, "dst", "198.51.100.2"]])
        self.assertFalse(any(c[0] == "iptables" and str(snport) in c for c in self.log))        # Snell never uses a firewall rule
        self.assertFalse(any(c[0] == "ss" and c[-3:-1] == ["sport", "="] for c in self.log))     # (sanity: the ss -K commands carry their own port)
        self.assertFalse(any(c[0] == "ss" and ":442" in c for c in self.log))                    # SSH/Dropbear connections are never touched by these two
        self.assertEqual(set(app.RL_BLOCKED), {"198.51.100.2"}); self.assertEqual(app.RL_BLOCKED["198.51.100.2"][2], rlport)

    def test_ssh_limit_logic_is_independent(self):
        sip = {1: "198.51.100.1", 2: "198.51.100.2", 3: "198.51.100.2"}; start = {1: 10, 2: 20, 3: 21}
        vic, dips = app.limit_victims([1, 2, 3], 1, sip, start)
        self.assertEqual((sorted(vic), dips), ([2, 3], ["198.51.100.2"]))                         # SSH counts devices (addresses), keeps the oldest
        self.assertEqual(app.limit_victims([1, 2, 3], 2, sip, start), ([], []))

    def test_amneziawg_has_no_ip_limit_and_the_form_does_not_pretend(self):
        ui = open(os.path.join(ROOT, "panel", "ui.js"), encoding="utf-8").read()
        self.assertIn('{u:b.u,q:b.q,d:b.d}', ui.split('"/api/awg/peer"')[1][:80] + '{u:b.u,q:b.q,d:b.d}')                  # the AmneziaWG route sends no limit
        self.assertIn('$("nl").closest("div")', ui)                                                # and the form hides the IP field for that type
        self.assertNotIn("lim", app.awg_peer_row({"name": "a", "ip": "10.77.0.2", "q": 0, "exp": 0, "used": 0, "pub": "x"}, {}))

    def test_first_seen_times_survive_a_restart_of_the_panel(self):
        self.setup_all(); rlport = app.rl_cfg()["port"]
        self.ss = self.conn(rlport, "198.51.100.2"); app.rl_limit_tick(app.rl_cfg(), now=10)        # the old, working device was seen first
        app.ipseen_save(app.RL_SEEN_F, app.RL_IPSEEN)
        self.ss = self.conn(rlport, "198.51.100.2", "198.51.100.1"); app.RL_IPSEEN.clear()          # the panel restarts: memory is gone ...
        app.RL_IPSEEN.update(app.ipseen_load(app.RL_SEEN_F))                                        # ... and is read back
        self.assertEqual(app.rl_limit_tick(app.rl_cfg(), now=500), ["198.51.100.1"])                # the NEW address is cut, not the old one
        app.RL_IPSEEN.clear(); app.RL_BLOCKED.clear()                                               # without the file the lower address would win the tie and the old device would be cut
        self.assertEqual(app.rl_limit_tick(app.rl_cfg(), now=500), ["198.51.100.2"])
        self.assertEqual(app.ipseen_load(self.d + "/missing.json"), {}); open(self.d + "/bad.json", "w").write("not json"); self.assertEqual(app.ipseen_load(self.d + "/bad.json"), {})

    def test_live_display_of_connected_addresses(self):
        ui = open(os.path.join(ROOT, "panel", "ui.js"), encoding="utf-8").read()
        for fn in ("loadSnell", "loadAwg", "loadRl"): self.assertIn("async function %s(live)" % fn, ui)                          # a light refresh exists for every tab
        self.assertIn("loadSnell(true)", ui); self.assertIn("loadAwg(true)", ui); self.assertIn("loadRl(true)", ui)
        self.assertIn("!document.hidden", ui)                                                                                      # nothing runs for a background browser tab
        self.assertEqual(ui.count("a.ips.map(esc).join"), 3)                                                                       # Snell, Reality and MTProto list the addresses, not only the count
        self.assertIn('if(!live){ if(document.activeElement!==$("snellPort"))', ui)                                                # the light refresh leaves the form fields alone
        self.assertIn('if(!live){ if(document.activeElement!==$("rlPort"))', ui); self.assertIn('if(!live){ if(document.activeElement!==$("awgPort"))', ui)

    def test_volume_counters_are_read_and_redrawn_every_5_seconds(self):
        self.assertEqual(app.USAGE_TICK, 5)
        src = open(os.path.join(ROOT, "panel", "app.py"), encoding="utf-8").read()
        for fn in ("snell_loop", "awg_loop", "rl_loop"):
            body = src.split("def %s():" % fn)[1].split("\n\n")[0]; self.assertIn("time.sleep(USAGE_TICK)", body, fn)
        ui = open(os.path.join(ROOT, "panel", "ui.js"), encoding="utf-8").read()
        self.assertIn("const LIVE_MS=5000;", ui); self.assertEqual(ui.count("LIVE_MS)"), 2)                                          # users tab and the three live tabs

    def test_tie_is_broken_by_the_numeric_address(self):
        self.assertEqual(app.snell_limit_victims(["198.51.100.10", "198.51.100.9"], {}, 1), ["198.51.100.10"])     # 9 < 10 numerically (not as text)
        self.assertEqual(app.snell_limit_victims(["10.0.0.5", "2001:db8::1"], {}, 1), ["2001:db8::1"])              # IPv4 before IPv6
        self.assertEqual(app.snell_limit_victims(["x", "198.51.100.1"], {}, 1), ["x"])

    def test_reality_ignores_ipv6_for_firewall_rules(self):
        self.setup_all(); c = app.rl_cfg(); self.log.clear(); app.rl_block(c, "2001:db8::1", "rl1"); self.assertEqual(self.log, []); self.assertEqual(app.RL_BLOCKED, {})

    def test_loops_keep_the_files_in_sync(self):
        self.setup_all(); app.RL_SEEN["_cleaned"] = 1; rlport = app.rl_cfg()["port"]; self.ss = self.conn(rlport, "198.51.100.1")
        app.rl_loop_once(); self.assertIn("rl1", json.load(open(app.RL_SEEN_F)))
        sn = app.snell_accts()[0]; self.ss = self.conn(sn["port"], "198.51.100.7"); keep = app.snell_unit_info
        app.snell_unit_info = lambda accts: {"sn1": {"active": True, "bytes": None}}
        try: app.snell_loop_once()
        finally: app.snell_unit_info = keep
        self.assertIn("sn1", json.load(open(app.SNELL_SEEN_F)))

class TunnelRouteTests(IpLimitsTogether):
    """Out route (direct / through the tunnel) of Snell, AmneziaWG and Reality accounts."""
    def setUp(self):
        IpLimitsTogether.setUp(self); self.tmp = tempfile.mkdtemp(); self.keep2 = {k: getattr(app, k) for k in ("AWG_TUNLIST", "tun_conf_ok", "tun_table_ok")}
        app.AWG_TUNLIST = os.path.join(self.tmp, "awg-tun.list"); self.ok = [True, True]
        app.tun_conf_ok = lambda: self.ok[0]; app.tun_table_ok = lambda: self.ok[1]
    def tearDown(self):
        IpLimitsTogether.tearDown(self)
        for k, v in self.keep2.items(): setattr(app, k, v)
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_tm_norm(self):
        self.assertEqual((app.tm_norm("tunnel"), app.tm_norm("x"), app.tm_norm(None)), ("tunnel", "direct", "direct"))

    def peers(self):
        return [{"name": "a", "uuid": "11111111-1111-1111-1111-111111111111", "q": 0.0, "exp": 0, "used": 0, "lim": 0, "tm": "tunnel"},
                {"name": "b", "uuid": "22222222-2222-2222-2222-222222222222", "q": 0.0, "exp": 0, "used": 0, "lim": 0, "tm": "direct"}]

    def test_reality_routes_only_tunnel_accounts_through_the_marked_outbound(self):
        c = {"port": 443, "sni": "www.example.com", "fp": "chrome", "priv": "x", "pbk": "y", "sid": "ab", "peers": self.peers(), "on": True, "tests": []}
        j = app.rl_xray_config(c)
        tun = [o for o in j["outbounds"] if o["tag"] == "tunnel"][0]
        self.assertEqual(tun["streamSettings"]["sockopt"]["mark"], 100); self.assertEqual(tun["settings"]["domainStrategy"], "UseIPv4")
        rules = [r for r in j["routing"]["rules"] if r.get("outboundTag") == "tunnel"]
        self.assertEqual(rules[0]["user"], ["a"])
        # tunnel not usable: the tunnel account is left out entirely (never falls back to a direct exit)
        j2 = app.rl_xray_config(c, tun_ok=False); ids = [x["email"] for ib in j2["inbounds"] for x in ib.get("settings", {}).get("clients", [])]
        self.assertEqual(ids, ["b"]); self.assertFalse([o for o in j2["outbounds"] if o["tag"] == "tunnel"])

    def test_amneziawg_tunnel_peers_are_listed_and_blocked_when_the_tunnel_is_down(self):
        c = {"port": 51820, "on": True, "profile": "2.0", "params": app.awg_params_new("2.0"), "spub": "x", "spriv": app.enc("k"), "peers": [
            {"name": "a", "pub": "A" * 43 + "=", "priv": "", "ip": "10.77.0.2", "q": 0.0, "exp": 0, "used": 0, "tm": "tunnel"},
            {"name": "b", "pub": "B" * 43 + "=", "priv": "", "ip": "10.77.0.3", "q": 0.0, "exp": 0, "used": 0, "tm": "direct"}]}
        self.assertIn("10.77.0.2/32", app.awg_server_conf(c)); self.assertIn("10.77.0.3/32", app.awg_server_conf(c))
        down = app.awg_server_conf(c, tun_ok=False); self.assertNotIn("10.77.0.2/32", down); self.assertIn("10.77.0.3/32", down)
        self.assertTrue(app.awg_blocked(c["peers"][0], False)); self.assertFalse(app.awg_blocked(c["peers"][1], False))
        with mock.patch.object(app, "cmd", return_value=(0, "", "")): app.awg_tun_sync(c)
        self.assertEqual(open(app.AWG_TUNLIST).read(), "10.77.0.2\n")

    def test_a_tunnel_account_is_refused_while_no_tunnel_is_installed(self):
        self.ok[0] = False
        r = app.rl_toggle({"on": 1}); self.assertEqual(r[0], 200)
        self.assertEqual(app.rl_peer_save({"u": "t1", "tm": "tunnel"})[0], 400)
        self.ok[0] = True
        self.assertEqual(app.rl_peer_save({"u": "t1", "tm": "tunnel"})[0], 200)
        self.assertEqual([x["tm"] for x in app.rl_cfg()["peers"]], ["tunnel"])

    def test_snell_tunnel_account_runs_as_the_tunnel_user_through_a_dropin(self):
        keep = (app.SNELL_SYSTEMD, app.tun_user_ensure); app.SNELL_SYSTEMD = self.tmp; app.tun_user_ensure = lambda: None
        try:
            app.snell_tun_apply("sn1", "tunnel"); p = app.snell_dropin("sn1"); t = open(p).read()
            self.assertIn("User=sshplus-tun", t); self.assertTrue(p.startswith(self.tmp))
            app.snell_tun_apply("sn1", "direct"); self.assertFalse(os.path.exists(p))
        finally: app.SNELL_SYSTEMD, app.tun_user_ensure = keep

    def test_in_through_server_two_uses_its_address_and_forwards_the_ports(self):
        tc = {"TUN_HOST": "198.51.100.9", "REV_MAP": "443:8443", "REV_SKIPPED": "444"}
        with mock.patch.object(app, "tconf", return_value=tc):
            self.assertEqual(app.in_ep("B", 443, "203.0.113.5"), ("198.51.100.9", 8443))
            self.assertEqual(app.in_ep("B", 51821, "203.0.113.5", True), ("198.51.100.9", 51821))      # UDP: same number
            self.assertEqual(app.in_ep("A", 443, "203.0.113.5"), ("203.0.113.5", 443))
            self.assertTrue(app.in_skipped("B", 444)); self.assertFalse(app.in_skipped("A", 444))
        c = app.rl_cfg(); c["peers"] = self.peers(); c["peers"][0]["en"] = "B"; c["port"] = 443; app.rl_save(c)
        self.assertIn(443, app.rev_extra_tcp())
        self.ok[0] = False
        self.assertEqual(app.rl_peer_save({"u": "a", "edit": 1, "en": "B"})[0], 400)       # entry through server 2 needs the tunnel
        self.assertIn("/etc/sshplus-exit.udp", app.REMOTE_SCRIPT); self.assertIn("-p udp", app.REMOTE_SCRIPT)

    def test_removing_the_tunnel_makes_the_accounts_direct(self):
        c = app.rl_cfg(); c["peers"] = self.peers(); c["on"] = True; app.rl_save(c)
        with mock.patch.object(app, "cmd", return_value=(0, "", "")), mock.patch.object(app, "snell_accts", return_value=[]):
            self.assertEqual(app.tun_accounts_to_direct(), 1)
        self.assertEqual({x["tm"] for x in app.rl_cfg()["peers"]}, {"direct"})

    def test_the_tunnel_script_marks_only_new_connections_of_the_snell_tunnel_user(self):
        t = open(os.path.join(os.path.dirname(app.__file__), "..", "scripts", "sshplus-tunnel-net")).read()
        self.assertIn('--uid-owner "$tu" -m conntrack --ctstate NEW -j MARK', t); self.assertIn("--restore-mark", t); self.assertIn("lookup", t)
        self.assertIn("PRIO_AWG", t)
        x = open(os.path.join(os.path.dirname(app.__file__), "..", "systemd", "sshplus-xray.service")).read(); self.assertIn("CAP_NET_ADMIN", x)


class MtprotoTests(IpLimitsTogether):
    """Telegram MTProto tab (Telemt): the config the panel writes and the account handling."""
    def setUp(self):
        IpLimitsTogether.setUp(self)
        self.keep3 = {k: getattr(app, k) for k in ("MTPF", "MTP_DIR", "MTP_CONF", "MTP_HOME", "MTP_BIN", "mtp_api")}
        app.MTPF = self.d + "/mtp.json"; app.MTP_DIR = self.d + "/telemt"; app.MTP_CONF = app.MTP_DIR + "/telemt.toml"; app.MTP_HOME = self.d + "/opt"; app.MTP_BIN = self.d + "/telemt-bin"
        self.api = []; app.mtp_api = lambda m, p, b=None: (self.api.append((m, p, b)) or (200, {"data": []}))
    def tearDown(self):
        for k, v in self.keep3.items(): setattr(app, k, v)
        IpLimitsTogether.tearDown(self)

    def test_config_has_only_fake_tls_and_the_account_limits(self):
        c = {"on": True, "port": 8443, "domain": "www.example.com", "users": [
            {"name": "a", "secret": "0" * 32, "q": 1.5, "exp": 20000, "lim": 2}, {"name": "b", "secret": "1" * 32, "q": 0.0, "exp": 0, "lim": 0}]}
        t = app.mtp_toml(c, "203.0.113.5")
        self.assertIn("tls = true", t); self.assertIn("classic = false", t); self.assertIn("secure = false", t)
        self.assertIn('tls_domain = "www.example.com"', t); self.assertIn("port = 8443", t); self.assertIn('listen = "127.0.0.1:9091"', t)
        self.assertIn('a = "%s"' % ("0" * 32), t); self.assertIn("a = 1610612736", t); self.assertIn('a = "2024-10-04T00:00:00Z"', t); self.assertIn("a = 2", t)
        self.assertEqual(t.count("b = "), 1)                      # b: only its secret, no quota / expiry / IP limit

    def test_users_are_stored_with_an_encrypted_secret_and_pushed_to_the_running_service(self):
        c = app.mtp_cfg(); c.update(on=True, port=8443, domain="www.example.com"); app.mtp_save(c)
        with mock.patch.object(app, "cmd", return_value=(0, "", "")):
            self.assertEqual(app.mtp_user_save({"u": "u1", "q": "2", "l": "1", "d": "10"})[0], 200)
            self.assertEqual(app.mtp_user_save({"u": "u1", "q": "2"})[0], 400)                    # duplicate
            self.assertEqual(app.mtp_user_save({"u": "bad name"})[0], 400)
        u = app.mtp_cfg()["users"][0]; self.assertEqual((u["name"], u["q"], u["lim"]), ("u1", 2.0, 1))
        self.assertEqual(self.api[0][0:2], ("POST", "/v1/users")); self.assertEqual(self.api[0][2]["data_quota_bytes"], 2147483648); self.assertEqual(self.api[0][2]["username"], "u1")
        self.assertIn("u1 = ", open(app.MTP_CONF).read())
        with mock.patch.object(app, "cmd", return_value=(0, "", "")):
            self.assertEqual(app.mtp_user_save({"u": "u1", "edit": 1, "never": 1, "q": "0"})[0], 200)
            self.assertEqual(app.mtp_user_del({"u": "u1"})[0], 200)
        self.assertEqual([a[0] for a in self.api], ["POST", "PATCH", "DELETE"]); self.assertIsNone(self.api[1][2]["expiration_rfc3339"]); self.assertIsNone(self.api[1][2]["data_quota_bytes"])
        self.assertEqual(app.mtp_cfg()["users"], [])

    def test_accounts_need_the_proxy_to_be_enabled_first(self):
        self.assertEqual(app.mtp_user_save({"u": "u1"})[0], 400)
        self.assertEqual(app.mtp_toggle({"on": 1})[0], 400)                                       # Telemt is not installed



class BundleLinkTests(unittest.TestCase):
    """CK Client one-link bundles; an AmneziaWG link holds one account and serves its .conf."""
    def setUp(self):
        self.d = tempfile.mkdtemp(); self.keep = app.BUNDLES_F; app.BUNDLES_F = self.d + "/b.json"
    def tearDown(self):
        app.BUNDLES_F = self.keep; shutil.rmtree(self.d, ignore_errors=True)

    def test_awg_link_is_single_and_stable(self):
        c, r = app.bundle_save({"items": [{"t": "awg", "u": "a1"}]}); self.assertEqual(c, 200)
        c2, r2 = app.bundle_save({"items": [{"t": "awg", "u": "a1"}]}); self.assertEqual(r["tok"], r2["tok"])
        c3, _ = app.bundle_save({"items": [{"t": "awg", "u": "a1"}, {"t": "ssh", "u": "x"}]}); self.assertEqual(c3, 200)

    def test_awg_inside_mixed_link_is_an_awg_line(self):
        _, r = app.bundle_save({"items": [{"t": "awg", "u": "a1"}, {"t": "wgu", "u": "w1"}]})
        with mock.patch.object(app, "awg_peer_file", return_value=("[Interface]\nPrivateKey = x\n", "a.conf")), \
             mock.patch.object(app, "wgu_peer_file", return_value=("[Interface]\nPrivateKey = y\n", "w.conf")):
            b = app.bundle_body(app.bundle_find(r["tok"]), "h.example:443").split()
        self.assertEqual(len(b), 2); self.assertTrue(all(x.startswith("awg://") for x in b))
        raw = base64.urlsafe_b64decode(b[0][6:] + "=" * (-len(b[0][6:]) % 4)).decode()
        self.assertTrue(raw.startswith("# AWG-a1\n[Interface]"))

    def test_awg_body_is_the_conf(self):
        _, r = app.bundle_save({"items": [{"t": "awg", "u": "a1"}]})
        with mock.patch.object(app, "awg_peer_file", return_value=("[Interface]\nPrivateKey = x\n", "ck-a1.conf")):
            self.assertTrue(app.bundle_body(app.bundle_find(r["tok"]), "h.example:443").startswith("[Interface]"))


class CkLinkTests(unittest.TestCase):
    """data moved into /etc/CK.VPN keeps its old path as a symlink"""
    def test_moves_once_and_leaves_symlink(self):
        d = tempfile.mkdtemp(); old = d + "/old.db"; new = d + "/sub/new.db"
        open(old, "w").write("alice 1\n")
        app.ck_link(old, new)
        self.assertTrue(os.path.islink(old)); self.assertEqual(open(old).read(), "alice 1\n"); self.assertEqual(open(new).read(), "alice 1\n")
        app.ck_link(old, new)                                                     # second run changes nothing
        self.assertEqual(open(new).read(), "alice 1\n")

    def test_never_overwrites_existing_new_data(self):
        d = tempfile.mkdtemp(); old = d + "/o"; new = d + "/n"
        open(old, "w").write("old"); open(new, "w").write("new")
        app.ck_link(old, new)
        self.assertEqual(open(new).read(), "new"); self.assertFalse(os.path.islink(old))


class AwgKernelTests(unittest.TestCase):
    def test_container_is_refused_and_nothing_is_installed(self):
        app.AWGS.update(run=True, steps=[], ok=None)
        calls = []
        with mock.patch.object(app.shutil, "which", return_value="/usr/bin/apt-get"), \
             mock.patch.object(app, "cmd", return_value=(0, "lxc", "")), \
             mock.patch.object(app.subprocess, "run", side_effect=lambda *a, **k: calls.append(a)):
            app.awg_kernel_job()
        self.assertEqual(calls, [])
        self.assertFalse(app.AWGS["run"]); self.assertFalse(app.AWGS["ok"])
        self.assertIn("container", app.AWGS["steps"][0]["t"])

if __name__ == "__main__":
    unittest.main()


class WireguardUserTests(unittest.TestCase):
    @staticmethod
    def P(n, ip, tm="direct", **k): return dict({"name": n, "pub": n[0].upper() * 43 + "=", "priv": "", "ip": ip, "q": 0.0, "exp": 0, "used": 0, "tm": tm, "en": "A"}, **k)

    def cfg(self, *peers, port=40000):
        return {"port": port, "on": True, "spub": "S" * 43 + "=", "spriv": app.enc("k"), "peers": list(peers)}

    def test_server_conf_leaves_out_over_limit_and_blocked_peers(self):
        a = self.P("ali", "10.78.0.2"); b = self.P("bob", "10.78.0.3", "tunnel"); c = self.P("cy", "10.78.0.4", q=1.0, used=2 * 1073741824)
        t = app.wgu_server_conf(self.cfg(a, b, c))
        self.assertIn("10.78.0.2/32", t); self.assertIn("10.78.0.3/32", t); self.assertNotIn("10.78.0.4/32", t)
        self.assertNotIn("10.78.0.3/32", app.wgu_server_conf(self.cfg(a, b, c), tun_ok=False))
        self.assertNotIn("Jc", t); self.assertNotIn("H1", t)

    def test_client_conf_is_plain_wireguard(self):
        t = app.wgu_client_conf(self.cfg(), dict(self.P("ali", "10.78.0.2"), priv=app.enc("PRIV")), "h.example")
        self.assertIn("Address = 10.78.0.2/32", t); self.assertIn("Endpoint = h.example:40000", t)
        for k in ("Jc", "Jmin", "S1", "H1", "HeaderProtectionKey"): self.assertNotIn(k + " =", t)

    def test_ports_conflict_in_both_directions(self):
        with mock.patch.object(app, "awg_udp_listeners", return_value=set()), mock.patch.object(app, "snell_ports_used", return_value=set()), \
             mock.patch.object(app, "tconf", return_value={"WG_PORT": "51830"}):
            with mock.patch.object(app, "awg_cfg", return_value={"port": 41000, "on": False}), mock.patch.object(app, "wgu_cfg", return_value={"port": 42000, "on": False}):
                self.assertTrue(app.wgu_port_taken(41000)); self.assertTrue(app.wgu_port_taken(51830)); self.assertTrue(app.wgu_port_taken(51820))
                self.assertTrue(app.awg_port_taken(42000)); self.assertFalse(app.awg_port_taken(43000)); self.assertFalse(app.wgu_port_taken(43000))
                self.assertFalse(app.wgu_port_taken(42000, own=42000))

    def test_one_tunnel_list_holds_both_protocols(self):
        import tempfile
        d = tempfile.mkdtemp(); keep = (app.AWG_TUNLIST, app.TNET)
        app.AWG_TUNLIST = d + "/awg-tun.list"; app.TNET = "/nonexistent"
        try:
            a = {"peers": [self.P("a", "10.77.0.2", "tunnel"), self.P("b", "10.77.0.3")]}
            with mock.patch.object(app, "wgu_cfg", return_value={"peers": [self.P("w", "10.78.0.2", "tunnel")]}):
                app.tun_list_sync(a)
            self.assertEqual(open(app.AWG_TUNLIST).read(), "10.77.0.2\n10.78.0.2\n")
        finally: app.AWG_TUNLIST, app.TNET = keep

    def test_cfg_ignores_bad_rows_and_bundle_takes_wg_account(self):
        import tempfile
        keep = app.WGUF; app.WGUF = tempfile.mkdtemp() + "/wgu.json"
        try:
            app.wjson(app.WGUF, {"port": 40000, "on": True, "peers": [self.P("ok", "10.78.0.2"), self.P("bad", "10.77.0.2"), self.P("1x", "10.78.0.3")]})
            self.assertEqual([x["name"] for x in app.wgu_cfg()["peers"]], ["ok"])
        finally: app.WGUF = keep
        self.assertEqual(app.bundle_save({"items": [{"t": "wgu", "u": "a"}, {"t": "ssh", "u": "b"}]})[0], 200)


class Hysteria2Tests(unittest.TestCase):
    @staticmethod
    def P(n, **k): return dict({"name": n, "pw": app.enc("pw-" + n), "q": 0.0, "exp": 0, "used": 0, "en": "A"}, **k)

    def cfg(self, *peers):
        return {"on": True, "port": 443, "sni": "www.bing.com", "pin": ":".join(["AB"] * 32), "secret": "s" * 32, "peers": list(peers)}

    def test_yaml_lists_only_active_accounts_and_never_an_empty_user_list(self):
        t = app.hy_yaml(self.cfg(self.P("ali"), self.P("bob", q=1.0, used=2 * 1073741824)))
        self.assertIn('"ali": "pw-ali"', t); self.assertNotIn("bob", t)
        t0 = app.hy_yaml(self.cfg(self.P("bob", q=1.0, used=2 * 1073741824)))
        self.assertIn("nobody-", t0); self.assertNotIn("pw-bob", t0)
        self.assertIn("listen: :443", t); self.assertIn("127.0.0.1:%d" % app.HY_API, t)

    def test_link_carries_pin_and_in_s2_port(self):
        c = self.cfg(self.P("ali"))
        u = app.hy_uri(c, c["peers"][0], "h.example", 443)
        self.assertTrue(u.startswith("hy2://ali:pw-ali@h.example:443/?sni=www.bing.com&insecure=1&pinSHA256=AB:AB"))
        self.assertTrue(u.endswith("#CK-ali"))

    def test_udp_ports_are_shared_by_all_four_udp_protocols(self):
        with mock.patch.object(app, "awg_udp_listeners", return_value=set()), mock.patch.object(app, "snell_ports_used", return_value=set()), \
             mock.patch.object(app, "awg_cfg", return_value={"port": 41000}), mock.patch.object(app, "wgu_cfg", return_value={"port": 42000}), \
             mock.patch.object(app, "hy_cfg", return_value={"port": 443}):
            self.assertTrue(app.hy_port_taken(41000)); self.assertTrue(app.hy_port_taken(42000)); self.assertFalse(app.hy_port_taken(443))
            self.assertTrue(app.awg_port_taken(443)); self.assertTrue(app.wgu_port_taken(443)); self.assertFalse(app.wgu_port_taken(42000))


class Hysteria2TunnelTests(unittest.TestCase):
    """Out = server 2 for Hysteria 2: a second process (own port, user sshplus-tun) serves only the tunnel accounts."""
    P = staticmethod(Hysteria2Tests.P)

    def cfg(self, *peers):
        return {"on": True, "port": 443, "tport": 41234, "sni": "www.bing.com", "pin": ":".join(["AB"] * 32), "secret": "s" * 32, "obf": "ob", "peers": list(peers)}

    def test_each_process_serves_only_its_own_accounts(self):
        c = self.cfg(self.P("ali"), self.P("bob", tm="tunnel"))
        d, t = app.hy_yaml(c), app.hy_yaml(c, tun=True)
        self.assertIn('"ali"', d); self.assertNotIn('"bob"', d); self.assertIn("listen: :443", d)
        self.assertIn('"bob"', t); self.assertNotIn('"ali"', t); self.assertIn("listen: :41234", t)
        self.assertIn(app.HYT_CRT, t); self.assertIn("127.0.0.1:%d" % app.HYT_API, t)

    def test_tunnel_process_serves_nobody_while_the_tunnel_is_down(self):
        c = self.cfg(self.P("bob", tm="tunnel"))
        t = app.hy_yaml(c, tun=True, tun_ok=False)
        self.assertNotIn("pw-bob", t); self.assertIn("nobody-", t)

    def test_link_uses_the_tunnel_port_for_tunnel_accounts(self):
        c = self.cfg(self.P("ali"), self.P("bob", tm="tunnel"))
        self.assertEqual(app.hy_port_of(c, c["peers"][0]), 443); self.assertEqual(app.hy_port_of(c, c["peers"][1]), 41234)

    def test_second_port_counts_as_taken_for_every_udp_protocol(self):
        with mock.patch.object(app, "awg_udp_listeners", return_value=set()), mock.patch.object(app, "snell_ports_used", return_value=set()), \
             mock.patch.object(app, "awg_cfg", return_value={"port": 41000}), mock.patch.object(app, "wgu_cfg", return_value={"port": 42000}), \
             mock.patch.object(app, "hy_cfg", return_value={"port": 443, "tport": 43000}):
            self.assertTrue(app.awg_port_taken(43000)); self.assertTrue(app.wgu_port_taken(43000)); self.assertTrue(app.hy_port_taken(43000)); self.assertFalse(app.hy_port_taken(443))

    def test_unit_runs_as_the_tunnel_user(self):
        u = open(os.path.join(os.path.dirname(__file__), "..", "systemd", "sshplus-hy2t.service")).read()
        self.assertIn("User=sshplus-tun", u); self.assertIn("hy2t.yaml", u)


class CertbotRunTests(unittest.TestCase):
    def test_run_live_kills_a_hanging_command_with_its_children(self):
        app.TJ.update(run=True, steps=[], ok=None); app.tj_begin("x")
        t0 = time.time(); rc, out, to = app.run_live(["sh", "-c", "echo start; sleep 60 & sleep 60"], t=2)
        self.assertTrue(to); self.assertLess(time.time() - t0, 15); self.assertIn("start", out)

    def test_run_live_returns_output_and_code(self):
        app.TJ.update(run=True, steps=[], ok=None); app.tj_begin("x")
        rc, out, to = app.run_live(["sh", "-c", "echo hi; exit 3"], t=10)
        self.assertEqual((rc, to), (3, False)); self.assertIn("hi", out)

    def test_acme_reach_reports_a_blocked_server(self):
        with mock.patch("urllib.request.urlopen", side_effect=OSError("timed out")):
            ok, er = app.acme_reach(); self.assertFalse(ok); self.assertIn("timed out", er)


class LatencyTests(unittest.TestCase):
    def test_telemt_goes_straight_to_the_data_centres_and_xray_does_not_sniff(self):
        c = {"port": 443, "domain": "www.microsoft.com", "users": [], "on": True}
        self.assertIn("use_middle_proxy = false", app.mtp_toml(c, "203.0.113.5"))
        self.assertIn("Nice=-5", app.mtp_unit_text())
        x = {"on": True, "port": 443, "sni": "www.microsoft.com", "fp": "chrome", "priv": app.enc("k"), "pbk": "p", "sid": "ab", "tests": [], "peers": []}
        self.assertNotIn("sniffing", json.dumps(app.rl_xray_config(x)))

    def test_proxies_run_before_the_panel(self):
        d = os.path.join(os.path.dirname(__file__), "..", "systemd")
        for f in ("sshplus-xray.service", "sshplus-snell@.service", "sshplus-stunnel.service", "sshplus-hy2.service"): self.assertIn("Nice=-5", open(os.path.join(d, f)).read(), f)
        self.assertIn("Nice=10", open(os.path.join(d, "sshplus-panel.service")).read())


class Hysteria2VersionTests(unittest.TestCase):
    def test_version_skips_the_ascii_logo(self):
        out = "░█░█░█░█░█▀▀░▀█▀░█▀▀░█▀▄░▀█▀░█▀█\n░█▀█░░█░░▀▀█░░█░░█▀▀░█▀▄░░█░░█▀█\n\nVersion:\tv2.6.2\nBuildDate:\t2025-01-01\n"
        with mock.patch.object(app, "cmd", return_value=(0, out, "")): self.assertEqual(app.hy_version(), "v2.6.2")
        with mock.patch.object(app, "cmd", return_value=(0, "garbage", "")): self.assertEqual(app.hy_version(), "")


class Hysteria2ObfsTests(unittest.TestCase):
    def test_salamander_in_server_yaml_link_and_clash(self):
        c = {"on": True, "port": 40000, "sni": "www.bing.com", "pin": ":".join(["AB"] * 32), "secret": "s" * 32, "obf": "abc123", "peers": [{"name": "ali", "pw": app.enc("pw"), "q": 0.0, "exp": 0, "used": 0, "en": "A"}]}
        t = app.hy_yaml(c); self.assertIn("type: salamander", t); self.assertIn("password: abc123", t)
        self.assertIn("&obfs=salamander&obfs-password=abc123", app.hy_uri(c, c["peers"][0], "h", 40000))
        self.assertNotIn("obfs", app.hy_yaml(dict(c, obf="")))

    def test_hy2_lines_mix_into_a_ck_client_bundle(self):
        self.assertIn("hy2", app.BUNDLE_KINDS)
        self.assertEqual(app.bundle_save({"items": [{"t": "hy2", "u": "a"}, {"t": "ssh", "u": "b"}]})[0], 200)


class BundleSshPortsTests(unittest.TestCase):
    X = {"u": "ali", "pw": "p", "host": "h.example", "db": [2087, 2096], "ssh": [22], "tls": {"host": "h.example", "ports": [443], "sni": "d.example", "insecure": False}}

    def test_only_the_chosen_ports_are_in_the_links(self):
        got = app.ssh_uris(dict(self.X), only={2096, 443})
        self.assertEqual(len(got), 2); self.assertTrue(any(":2096" in u for u in got)); self.assertTrue(any(":443?" in u for u in got))
        self.assertFalse(any(":22#" in u or ":2087" in u for u in got))

    def test_no_match_falls_back_to_the_first_port(self):
        self.assertEqual(app.ssh_uris(dict(self.X), only={9999}), [app.ssh_uri(dict(self.X))])

    def test_bundle_keeps_valid_ports_for_ssh_items_only(self):
        with mock.patch.object(app, "bundle_load", return_value={}), mock.patch.object(app, "wjson") as w:
            code, r = app.bundle_save({"items": [{"t": "ssh", "u": "ali", "ports": [2096, "x", 70000, 443, 443]}, {"t": "rl", "u": "bob", "ports": [1]}]})
        self.assertEqual(code, 200); saved = list(w.call_args[0][1].values())[0]["items"]
        self.assertEqual(saved[0], {"t": "ssh", "u": "ali", "ports": [443, 2096]}); self.assertEqual(saved[1], {"t": "rl", "u": "bob"})
