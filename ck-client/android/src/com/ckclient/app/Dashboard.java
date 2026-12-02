package com.ckclient.app;

import android.app.Activity;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.RectF;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.Locale;

/**
 * Dashboard (traffic, IP information, website tests) and Unlock pages. The tests are run by the Go
 * engine through the tunnel (this app is excluded from the VPN, so it cannot measure it itself); the
 * engine's loopback API is announced by the "api" event (CkVpnService.apiPort / apiToken).
 */
final class Dashboard {
    private static final int BUCKETS = 60; // x 10 s = 10 minutes
    private static final String[][] SITES = {{"Apple", "www.apple.com"}, {"GitHub", "github.com"}, {"Google", "www.google.com"}, {"YouTube", "www.youtube.com"}};
    private static final String[] UNLOCK = {"ChatGPT", "Claude", "Gemini", "Netflix", "Disney+", "Prime Video", "Spotify", "TikTok", "YouTube Premium"};

    private final Activity a;
    private final ScrollView dashView, unlockView;
    private final Graph graph;
    private final TextView[] cells = new TextView[6];
    private final TextView ipHeader, ipRows, ipRefresh;
    private final TextView[] siteRes = new TextView[SITES.length];
    private final TextView[] unlockState = new TextView[UNLOCK.length];
    private final TextView[] unlockNote = new TextView[UNLOCK.length];

    private final float[] upHist = new float[BUCKETS], downHist = new float[BUCKETS];
    private long lastUp, lastDown, lastAt, bucketStart;
    private boolean wasConnected, showIp, ipBusy;
    private JSONObject ip;
    private String ipErr = "";

    Dashboard(Activity act) {
        a = act;
        dashView = page();
        unlockView = page();
        LinearLayout d = (LinearLayout) dashView.getChildAt(0);
        LinearLayout u = (LinearLayout) unlockView.getChildAt(0);

        // ---- traffic
        LinearLayout t = card(d, a.getString(R.string.d_traffic), null);
        graph = new Graph();
        t.addView(graph, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, Ui.dp(a, 84)));
        String[] labels = {a.getString(R.string.d_up_speed), a.getString(R.string.d_down_speed), a.getString(R.string.ping),
                a.getString(R.string.d_uploaded), a.getString(R.string.d_downloaded), a.getString(R.string.d_time)};
        LinearLayout r1 = new LinearLayout(a), r2 = new LinearLayout(a);
        for (int i = 0; i < 6; i++) {
            LinearLayout c = new LinearLayout(a);
            c.setOrientation(LinearLayout.VERTICAL);
            c.setPadding(0, Ui.dp(a, 10), 0, 0);
            c.addView(Ui.text(a, labels[i], 10, Ui.MUTED, false));
            cells[i] = Ui.text(a, "-", 14, Ui.TEXT, true);
            c.addView(cells[i]);
            (i < 3 ? r1 : r2).addView(c, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        }
        t.addView(r1);
        t.addView(r2);

        // ---- IP information
        ipRefresh = Ui.text(a, a.getString(R.string.d_refresh), 12, Ui.PRIMARY, true);
        ipRefresh.setPadding(Ui.dp(a, 8), Ui.dp(a, 4), 0, Ui.dp(a, 4));
        LinearLayout ipc = card(d, a.getString(R.string.d_ip), ipRefresh);
        ipRefresh.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { refreshIp(); }
        });
        ipHeader = Ui.text(a, "", 17, Ui.TEXT, true);
        ipHeader.setPadding(0, 0, 0, Ui.dp(a, 6));
        ipc.addView(ipHeader);
        ipRows = Ui.text(a, "", 12, Ui.TEXT, false);
        ipRows.setLineSpacing(Ui.dp(a, 3), 1f);
        ipRows.setOnClickListener(new View.OnClickListener() { // tapping the rows shows / hides the address
            public void onClick(View v) { showIp = !showIp; renderIp(); }
        });
        ipc.addView(ipRows);

        // ---- website tests
        TextView all = Ui.text(a, a.getString(R.string.d_test_all), 12, Ui.PRIMARY, true);
        all.setPadding(Ui.dp(a, 8), Ui.dp(a, 4), 0, Ui.dp(a, 4));
        LinearLayout sc = card(d, a.getString(R.string.d_sites), all);
        all.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { for (int i = 0; i < SITES.length; i++) testSite(i); }
        });
        LinearLayout tiles = new LinearLayout(a);
        for (int i = 0; i < SITES.length; i++) {
            final int idx = i;
            LinearLayout tile = new LinearLayout(a);
            tile.setOrientation(LinearLayout.VERTICAL);
            tile.setGravity(Gravity.CENTER);
            tile.setBackground(Ui.rounded(a, Ui.INPUT, 0, 12));
            tile.setPadding(Ui.dp(a, 4), Ui.dp(a, 12), Ui.dp(a, 4), Ui.dp(a, 12));
            tile.addView(Ui.text(a, SITES[i][0], 13, Ui.TEXT, true));
            siteRes[i] = Ui.text(a, a.getString(R.string.d_tap), 11, Ui.PRIMARY, true);
            siteRes[i].setPadding(0, Ui.dp(a, 4), 0, 0);
            tile.addView(siteRes[i]);
            tile.setOnClickListener(new View.OnClickListener() {
                public void onClick(View v) { testSite(idx); }
            });
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
            lp.setMargins(Ui.dp(a, 3), 0, Ui.dp(a, 3), 0);
            tiles.addView(tile, lp);
        }
        sc.addView(tiles);

        // ---- unlock page
        TextView note = Ui.text(a, a.getString(R.string.d_unlock_note), 11, Ui.MUTED, false);
        u.addView(note, wrap(0, 0, 10));
        TextView uAll = Ui.button(a, a.getString(R.string.d_test_all), Ui.PRIMARY, Ui.ON_PRIMARY, 13);
        uAll.setBackground(Ui.gradient(a, Ui.PRIMARY, Color.parseColor("#8B5CF6"), 14));
        uAll.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { for (int i = 0; i < UNLOCK.length; i++) testUnlock(i); }
        });
        u.addView(uAll, wrap(0, 0, 10));
        LinearLayout row = null;
        for (int i = 0; i < UNLOCK.length; i++) {
            if (i % 2 == 0) {
                row = new LinearLayout(a);
                u.addView(row, wrap(0, 0, 8));
            }
            final int idx = i;
            LinearLayout tile = new LinearLayout(a);
            tile.setOrientation(LinearLayout.VERTICAL);
            tile.setBackground(Ui.glass(a, 14, new int[]{0x06B6D4, 0x8B5CF6, 0xEC4899}[idx % 3]));
            tile.setPadding(Ui.dp(a, 12), Ui.dp(a, 12), Ui.dp(a, 12), Ui.dp(a, 12));
            tile.addView(Ui.text(a, UNLOCK[i], 13, Ui.TEXT, true));
            unlockState[i] = Ui.text(a, a.getString(R.string.d_tap), 12, Ui.MUTED, true);
            unlockState[i].setPadding(0, Ui.dp(a, 6), 0, 0);
            tile.addView(unlockState[i]);
            unlockNote[i] = Ui.text(a, "", 10, Ui.MUTED, false);
            tile.addView(unlockNote[i]);
            tile.setOnClickListener(new View.OnClickListener() {
                public void onClick(View v) { testUnlock(idx); }
            });
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
            lp.setMargins(Ui.dp(a, 3), 0, Ui.dp(a, 3), 0);
            row.addView(tile, lp);
        }
        renderIp();
    }

    View dashView() { return dashView; }
    View unlockView() { return unlockView; }

    // ------------------------------------------------------------------ periodic update

    /** Called once a second from the UI thread. */
    void tick() {
        boolean conn = CkVpnService.state == CkVpnService.ST_CONNECTED;
        long now = System.currentTimeMillis();
        float upS = 0, downS = 0;
        if (conn && lastAt > 0 && CkVpnService.up >= lastUp && CkVpnService.down >= lastDown && now > lastAt) {
            float dt = (now - lastAt) / 1000f;
            upS = (CkVpnService.up - lastUp) / dt;
            downS = (CkVpnService.down - lastDown) / dt;
        }
        lastUp = CkVpnService.up;
        lastDown = CkVpnService.down;
        lastAt = now;
        if (bucketStart == 0 || now - bucketStart >= 10000) {
            System.arraycopy(upHist, 1, upHist, 0, BUCKETS - 1);
            System.arraycopy(downHist, 1, downHist, 0, BUCKETS - 1);
            upHist[BUCKETS - 1] = 0;
            downHist[BUCKETS - 1] = 0;
            bucketStart = now;
        }
        upHist[BUCKETS - 1] = Math.max(upHist[BUCKETS - 1], upS);
        downHist[BUCKETS - 1] = Math.max(downHist[BUCKETS - 1], downS);
        graph.invalidate();
        cells[0].setText(conn ? bytes((long) upS) + "/s" : "-");
        cells[0].setTextColor(Ui.WARN);
        cells[1].setText(conn ? bytes((long) downS) + "/s" : "-");
        cells[1].setTextColor(Ui.PRIMARY);
        cells[2].setText(conn && CkVpnService.pingMs >= 0 ? CkVpnService.pingMs + " ms" : "-");
        cells[3].setText(conn ? bytes(CkVpnService.up) : "-");
        cells[4].setText(conn ? bytes(CkVpnService.down) : "-");
        long s = conn && CkVpnService.since > 0 ? (now - CkVpnService.since) / 1000 : 0;
        cells[5].setText(conn ? String.format(Locale.US, "%02d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) : "-");
        if (conn && !wasConnected) refreshIp();
        if (!conn && wasConnected) { ip = null; ipErr = ""; renderIp(); }
        wasConnected = conn;
    }

    // ------------------------------------------------------------------ IP information

    private void refreshIp() {
        if (ipBusy) return;
        if (!ready()) { ip = null; ipErr = a.getString(R.string.d_connect_first); renderIp(); return; }
        ipBusy = true;
        ipErr = "";
        renderIp();
        new Thread(new Runnable() {
            public void run() {
                JSONObject r = call("/ip");
                final JSONObject res = r;
                a.runOnUiThread(new Runnable() {
                    public void run() {
                        ipBusy = false;
                        if (res != null && res.optBoolean("ok")) { ip = res; ipErr = ""; }
                        else { ip = null; ipErr = res == null ? "failed" : res.optString("err", "failed"); }
                        renderIp();
                    }
                });
            }
        }, "dash-ip").start();
    }

    private void renderIp() {
        if (ipBusy) { ipHeader.setText(""); ipRows.setText(a.getString(R.string.d_looking)); return; }
        if (ip == null) { ipHeader.setText(""); ipRows.setText(ipErr.length() == 0 ? a.getString(R.string.d_connect_first) : ipErr); return; }
        ipHeader.setText(flag(ip.optString("cc")) + "  " + ip.optString("country"));
        String addr = showIp ? ip.optString("ip") + "  (" + a.getString(R.string.d_hide) + ")" : "••••••••••  (" + a.getString(R.string.d_show) + ")";
        ipRows.setText("IP:  " + addr + "\n" + a.getString(R.string.d_isp) + ":  " + ip.optString("isp") + "\n" + a.getString(R.string.d_asn) + ":  " + ip.optString("as")
                + "\n" + a.getString(R.string.d_location) + ":  " + ip.optString("city") + ", " + ip.optString("region")
                + "\n" + a.getString(R.string.d_timezone) + ":  " + ip.optString("tz"));
    }

    /** Regional-indicator letters make the flag emoji ("TR" -> flag of Turkey); Android draws them. */
    static String flag(String cc) {
        if (cc == null || cc.length() != 2) return "";
        cc = cc.toUpperCase(Locale.US);
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < 2; i++) {
            char c = cc.charAt(i);
            if (c < 'A' || c > 'Z') return "";
            sb.appendCodePoint(0x1F1E6 + (c - 'A'));
        }
        return sb.toString();
    }

    // ------------------------------------------------------------------ website and unlock tests

    private void testSite(final int i) {
        if (!ready()) { siteRes[i].setText(a.getString(R.string.d_connect_first)); siteRes[i].setTextColor(Ui.ERROR); return; }
        siteRes[i].setText("...");
        siteRes[i].setTextColor(Ui.MUTED);
        new Thread(new Runnable() {
            public void run() {
                final JSONObject r = call("/site?host=" + SITES[i][1]);
                a.runOnUiThread(new Runnable() {
                    public void run() {
                        if (r == null || !r.optBoolean("ok")) { siteRes[i].setText(a.getString(R.string.d_failed)); siteRes[i].setTextColor(Ui.ERROR); return; }
                        int st = r.optInt("status");
                        siteRes[i].setText(st >= 400 ? "HTTP " + st + " · " + r.optLong("ms") + " ms" : r.optLong("ms") + " ms");
                        siteRes[i].setTextColor(st >= 400 ? Ui.WARN : Ui.OK);
                    }
                });
            }
        }, "dash-site").start();
    }

    private void testUnlock(final int i) {
        if (!ready()) { unlockState[i].setText(a.getString(R.string.d_connect_first)); unlockState[i].setTextColor(Ui.ERROR); return; }
        unlockState[i].setText(a.getString(R.string.d_testing));
        unlockState[i].setTextColor(Ui.MUTED);
        unlockNote[i].setText("");
        new Thread(new Runnable() {
            public void run() {
                String name = UNLOCK[i];
                try { name = java.net.URLEncoder.encode(name, "UTF-8"); } catch (Exception ignored) { }
                final JSONObject r = call("/unlock?name=" + name);
                a.runOnUiThread(new Runnable() {
                    public void run() {
                        if (r == null) { unlockState[i].setText(a.getString(R.string.d_failed)); unlockState[i].setTextColor(Ui.WARN); return; }
                        String state = r.optString("state");
                        if ("ok".equals(state)) { unlockState[i].setText(a.getString(R.string.d_reachable)); unlockState[i].setTextColor(Ui.OK); }
                        else if ("blocked".equals(state)) { unlockState[i].setText(a.getString(R.string.d_blocked)); unlockState[i].setTextColor(Ui.ERROR); }
                        else { unlockState[i].setText(a.getString(R.string.d_failed)); unlockState[i].setTextColor(Ui.WARN); }
                        long ms = r.optLong("ms");
                        unlockNote[i].setText(r.optString("note") + (ms > 0 ? " · " + ms + " ms" : ""));
                    }
                });
            }
        }, "dash-unlock").start();
    }

    private boolean ready() {
        return CkVpnService.state == CkVpnService.ST_CONNECTED && CkVpnService.apiPort > 0;
    }

    /** GET on the engine's loopback API; null on any failure. */
    private static JSONObject call(String path) {
        HttpURLConnection c = null;
        try {
            c = (HttpURLConnection) new URL("http://127.0.0.1:" + CkVpnService.apiPort + "/" + CkVpnService.apiToken + path).openConnection();
            c.setConnectTimeout(5000);
            c.setReadTimeout(30000);
            if (c.getResponseCode() != 200) return null;
            BufferedReader r = new BufferedReader(new InputStreamReader(c.getInputStream(), "UTF-8"));
            StringBuilder sb = new StringBuilder();
            String line;
            while ((line = r.readLine()) != null) sb.append(line);
            return new JSONObject(sb.toString());
        } catch (Exception e) {
            return null;
        } finally {
            if (c != null) c.disconnect();
        }
    }

    // ------------------------------------------------------------------ helpers

    private ScrollView page() {
        ScrollView sv = new ScrollView(a);
        sv.setBackground(Ui.pageBackground(a));
        sv.setFillViewport(true);
        LinearLayout root = new LinearLayout(a);
        root.setOrientation(LinearLayout.VERTICAL);
        int pad = Ui.dp(a, 16);
        root.setPadding(pad, pad, pad, pad);
        sv.addView(root, new ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        return sv;
    }

    /** A card with a title row (optional action at the right); returns the card to fill. */
    private int cardTint = 0;

    private LinearLayout card(LinearLayout parent, String title, TextView action) {
        LinearLayout c = new LinearLayout(a);
        c.setOrientation(LinearLayout.VERTICAL);
        int[] tints = {0x06B6D4, 0x8B5CF6, 0xEC4899};
        c.setBackground(Ui.glass(a, 18, tints[cardTint++ % 3]));
        c.setElevation(Ui.dp(a, 4));
        int p = Ui.dp(a, 16);
        c.setPadding(p, p, p, p);
        LinearLayout head = new LinearLayout(a);
        head.setGravity(Gravity.CENTER_VERTICAL);
        TextView t = Ui.text(a, title, 16, Ui.TEXT, true);
        head.addView(t, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        if (action != null) head.addView(action);
        head.setPadding(0, 0, 0, Ui.dp(a, 10));
        c.addView(head);
        parent.addView(c, wrap(0, 0, 12));
        return c;
    }

    private LinearLayout.LayoutParams wrap(int l, int t, int bDp) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.setMargins(Ui.dp(a, l), Ui.dp(a, t), 0, Ui.dp(a, bDp));
        return lp;
    }

    private String bytes(long n) {
        String[] u = {"B", "KB", "MB", "GB", "TB"};
        double f = n;
        int i = 0;
        while (f >= 1024 && i < 4) { f /= 1024; i++; }
        return i == 0 ? n + " B" : String.format(Locale.US, "%.1f %s", f, u[i]);
    }

    /** 10-minute graph: peak speed per 10 s, download (cyan) behind upload (orange). */
    private final class Graph extends View {
        private final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);

        Graph() { super(a); }

        @Override
        protected void onDraw(Canvas c) {
            int w = getWidth(), h = getHeight();
            p.setColor(Ui.INPUT);
            c.drawRoundRect(new RectF(0, 0, w, h), Ui.dp(a, 8), Ui.dp(a, 8), p);
            float peak = 1024;
            for (int i = 0; i < BUCKETS; i++) peak = Math.max(peak, Math.max(upHist[i], downHist[i]));
            float bw = (float) w / BUCKETS;
            for (int i = 0; i < BUCKETS; i++) {
                bar(c, i, bw, downHist[i], peak, Ui.PRIMARY, 0);
                bar(c, i, bw, upHist[i], peak, Ui.WARN, bw / 4);
            }
            p.setColor(Ui.MUTED);
            p.setTextSize(Ui.dp(a, 10));
            c.drawText("10 min  ·  peak " + bytes((long) peak) + "/s", Ui.dp(a, 8), Ui.dp(a, 14), p);
        }

        private void bar(Canvas c, int i, float bw, float v, float peak, int color, float inset) {
            int h = getHeight();
            float bh = v / peak * (h - Ui.dp(a, 22));
            if (v > 0 && bh < Ui.dp(a, 2)) bh = Ui.dp(a, 2);
            if (bh <= 0) return;
            p.setColor(color);
            c.drawRect(i * bw + inset, h - Ui.dp(a, 4) - bh, (i + 1) * bw - inset - 1, h - Ui.dp(a, 4), p);
        }
    }
}
