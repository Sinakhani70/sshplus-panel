package com.ckclient.app;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/** One saved server connection (same fields as the Windows/iOS apps). The password is kept separately, encrypted. */
final class Profile {
    String name = "";
    String type = "ssh";         // "ssh" or "snell"
    String obfs = "";            // snell: "", "http" or "tls"
    String obfsHost = "";        // snell: obfs host / SNI (default bing.com)
    int snellVersion = 5;
    String host = "";
    int port = 22;
    String user = "";
    String password = "";       // only in memory / when sent to the engine; stored encrypted by Store
    String transport = "direct"; // "direct" | "tls"
    String sni = "";
    boolean udpgwEnabled = true;
    String udpgwAddr = "127.0.0.1:7300";
    String dns = "1.1.1.1,8.8.8.8";
    String pingTarget = "1.1.1.1:443";
    String hostKey = "";
    String address = "";         // awg: tunnel address from the .conf, e.g. 10.77.0.2/32
    int mtu = 0;                 // awg

    boolean isTls() { return "tls".equals(transport); }

    boolean isSnell() { return "snell".equals(type); }

    /** AmneziaWG: "password" holds the whole .conf text (it contains the private key; Store encrypts it). */
    boolean isAwg() { return "awg".equals(type); }

    /** VLESS: "password" holds the vless:// link (it contains the account id; Store encrypts it). */
    boolean isVless() { return "vless".equals(type); }

    /** Hysteria 2: "password" holds the hysteria2:// link (it contains the password; Store encrypts it). */
    boolean isHy2() { return "hy2".equals(type); }

    /** "WireGuard" for a .conf without obfuscation keys, otherwise "AmneziaWG" (the same engine runs both). */
    String awgName() {
        return java.util.regex.Pattern.compile("(?im)^\\s*(jc|jmin|jmax|s[1-4]|h[1-4]|i[1-5]|headerprotectionkey|contentpaddingaddition)\\s*=").matcher(password).find() ? "AmneziaWG" : "WireGuard";
    }

    JSONObject toJson(boolean withPassword) throws JSONException {
        JSONObject o = new JSONObject();
        o.put("name", name);
        o.put("type", type);
        o.put("obfs", obfs);
        o.put("obfsHost", obfsHost);
        o.put("snellVersion", snellVersion);
        o.put("host", host);
        o.put("port", port);
        o.put("user", user);
        // for a Snell profile the secret is the PSK
        if (withPassword) o.put(isSnell() ? "psk" : (isAwg() ? "conf" : ((isVless() || isHy2()) ? "link" : "password")), password);
        o.put("address", address);
        o.put("mtu", mtu);
        o.put("transport", transport);
        o.put("sni", sni);
        o.put("udpgwEnabled", udpgwEnabled);
        o.put("udpgwAddr", udpgwAddr);
        JSONArray d = new JSONArray();
        for (String s : dns.split(",")) {
            s = s.trim();
            if (s.length() > 0) d.put(s);
        }
        o.put("dns", d);
        o.put("pingTarget", pingTarget);
        o.put("hostKey", hostKey);
        return o;
    }

    /** Reads either the engine's import JSON (dns is an array) or our own stored form. */
    static Profile fromJson(JSONObject o) {
        Profile p = new Profile();
        p.name = o.optString("name", "");
        p.type = o.optString("type", "ssh");
        if (p.type.length() == 0) p.type = "ssh";
        p.obfs = o.optString("obfs", "");
        p.obfsHost = o.optString("obfsHost", "");
        p.snellVersion = o.optInt("snellVersion", 5);
        p.host = o.optString("host", "");
        p.port = o.optInt("port", 22);
        p.user = o.optString("user", "");
        p.password = o.optString("password", "");
        if (p.isSnell()) p.password = o.optString("psk", p.password);
        if (p.isAwg()) p.password = o.optString("conf", p.password);
        if (p.isVless() || p.isHy2()) p.password = o.optString("link", p.password);
        p.address = o.optString("address", "");
        p.mtu = o.optInt("mtu", 0);
        p.transport = o.optString("transport", "direct");
        p.sni = o.optString("sni", "");
        p.udpgwEnabled = o.optBoolean("udpgwEnabled", true);
        String a = o.optString("udpgwAddr", "");
        if (a.length() > 0) p.udpgwAddr = a;
        JSONArray d = o.optJSONArray("dns");
        if (d != null && d.length() > 0) {
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < d.length(); i++) {
                if (i > 0) sb.append(',');
                sb.append(d.optString(i));
            }
            p.dns = sb.toString();
        }
        String pt = o.optString("pingTarget", "");
        if (pt.length() > 0) p.pingTarget = pt;
        p.hostKey = o.optString("hostKey", "");
        return p;
    }
}
