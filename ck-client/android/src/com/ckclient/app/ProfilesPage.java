package com.ckclient.app;

import android.app.Activity;
import android.net.Uri;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.util.List;
import java.util.Locale;

/**
 * Profiles tab, the same layout idea as the Windows app (list + details): the profiles as selectable
 * glass rows, then the facts of the selected profile with its own Connect / Edit / Delete.
 */
final class ProfilesPage {
    interface Host {
        List<Profile> profiles();
        int selectedIndex();
        void select(int index);
        void connectOrDisconnect();
        void edit(Profile p);
        void deleteSelected();
        void importClipboard();
        void importFile();
        void scanQr();
        void pingAll();
        void deleteMany(List<String> names);
        void newProfile();
    }

    private final Activity a;
    private final Host host;
    private final ScrollView view;
    private final LinearLayout list;
    private final LinearLayout detail;
    private final TextView connectBtn;
    private String listKey = "";
    private final TextView pingBtn;
    private final java.util.HashMap<String, String[]> probe = new java.util.HashMap<String, String[]>(); // name -> {state, ms, proto, err}
    private int probeVer;
    private boolean pinging;
    private final TextView selToggle, selDel;
    private final LinearLayout selBar;
    private boolean selMode;
    private final java.util.LinkedHashSet<String> checked = new java.util.LinkedHashSet<String>();
    private int selVer;

    ProfilesPage(Activity act, Host h) {
        a = act;
        host = h;
        view = new ScrollView(a);
        view.setBackground(Ui.pageBackground(a));
        view.setFillViewport(true);
        LinearLayout root = new LinearLayout(a);
        root.setOrientation(LinearLayout.VERTICAL);
        int pad = Ui.dp(a, 16);
        root.setPadding(pad, pad, pad, pad);
        view.addView(root, new ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        // toolbar
        LinearLayout bar = new LinearLayout(a);
        bar.addView(pill(a.getString(R.string.btn_import), true, 0, new View.OnClickListener() {
            public void onClick(View v) { host.importClipboard(); }
        }), weight());
        bar.addView(pill(a.getString(R.string.btn_qr), false, Ui.PRIMARY, new View.OnClickListener() {
            public void onClick(View v) { host.scanQr(); }
        }), weight());
        bar.addView(pill(a.getString(R.string.btn_file), false, Ui.PRIMARY, new View.OnClickListener() {
            public void onClick(View v) { host.importFile(); }
        }), weight());
        bar.addView(pill(a.getString(R.string.btn_new), false, Ui.TEXT, new View.OnClickListener() {
            public void onClick(View v) { host.newProfile(); }
        }), weight());
        root.addView(bar, lp(0, 8));
        LinearLayout row2 = new LinearLayout(a);
        pingBtn = pill(a.getString(R.string.btn_pingall), false, Ui.OK, new View.OnClickListener() {
            public void onClick(View v) { host.pingAll(); }
        });
        row2.addView(pingBtn, weight());
        selToggle = pill(a.getString(R.string.btn_select), false, Ui.TEXT, new View.OnClickListener() {
            public void onClick(View v) { setSelectMode(!selMode); }
        });
        row2.addView(selToggle, weight());
        root.addView(row2, lp(0, 8));

        // the bar of the select mode: all / none / delete the ticked ones
        selBar = new LinearLayout(a);
        selBar.addView(pill(a.getString(R.string.sel_all), false, Ui.PRIMARY, new View.OnClickListener() {
            public void onClick(View v) {
                for (Profile p : host.profiles()) checked.add(p.name);
                selVer++;
                refresh();
            }
        }), weight());
        selBar.addView(pill(a.getString(R.string.sel_none), false, Ui.PRIMARY, new View.OnClickListener() {
            public void onClick(View v) { checked.clear(); selVer++; refresh(); }
        }), weight());
        selDel = pill(a.getString(R.string.btn_delete), false, Ui.ERROR, new View.OnClickListener() {
            public void onClick(View v) {
                if (checked.isEmpty()) return;
                host.deleteMany(new java.util.ArrayList<String>(checked));
            }
        });
        selBar.addView(selDel, weight());
        selBar.setVisibility(View.GONE);
        root.addView(selBar, lp(0, 12));

        list = new LinearLayout(a);
        list.setOrientation(LinearLayout.VERTICAL);
        root.addView(list, lp(0, 4));

        detail = new LinearLayout(a);
        detail.setOrientation(LinearLayout.VERTICAL);
        int p = Ui.dp(a, 16);
        detail.setPadding(p, p, p, p);
        root.addView(detail, lp(0, 12));

        LinearLayout actions = new LinearLayout(a);
        connectBtn = pill(a.getString(R.string.connect), true, 0, new View.OnClickListener() {
            public void onClick(View v) { host.connectOrDisconnect(); }
        });
        actions.addView(connectBtn, weight());
        actions.addView(pill(a.getString(R.string.btn_edit), false, Ui.TEXT, new View.OnClickListener() {
            public void onClick(View v) {
                List<Profile> ps = host.profiles();
                int i = host.selectedIndex();
                if (i >= 0 && i < ps.size()) host.edit(ps.get(i));
            }
        }), weight());
        actions.addView(pill(a.getString(R.string.btn_delete), false, Ui.ERROR, new View.OnClickListener() {
            public void onClick(View v) { host.deleteSelected(); }
        }), weight());
        root.addView(actions, lp(0, 0));
    }

    View view() { return view; }

    /** "Ping all": the answer of one profile (state: "wait", "ok" or "no"). */
    void setProbe(String name, String state, long ms, String proto, String err) {
        probe.put(name, new String[]{state, String.valueOf(ms), proto, err});
        probeVer++;
        refresh();
    }

    private void setSelectMode(boolean on) {
        selMode = on;
        checked.clear();
        selVer++;
        selBar.setVisibility(on ? View.VISIBLE : View.GONE);
        selToggle.setText(on ? R.string.btn_done : R.string.btn_select);
        refresh();
    }

    /** After the profiles were deleted: the ticks of profiles that are gone go away too. */
    void selectionDone() {
        checked.clear();
        selVer++;
        refresh();
    }

    void clearProbe() { probe.clear(); probeVer++; }

    void setPinging(boolean on) {
        pinging = on;
        pingBtn.setText(on ? R.string.pinging : R.string.btn_pingall);
        pingBtn.setEnabled(!on);
    }

    // ------------------------------------------------------------------ update (once a second)

    void refresh() {
        List<Profile> ps = host.profiles();
        int sel = host.selectedIndex();
        boolean active = CkVpnService.state == CkVpnService.ST_CONNECTING || CkVpnService.state == CkVpnService.ST_CONNECTED;
        StringBuilder key = new StringBuilder();
        for (Profile p : ps) key.append(p.name).append('|').append(p.type).append(';');
        key.append(selVer).append(selMode).append(probeVer).append(sel).append(active).append(CkVpnService.activeName).append(CkVpnService.state)
                .append(CkVpnService.pingMs / 10);
        if (!key.toString().equals(listKey)) {
            listKey = key.toString();
            rebuild(ps, sel);
        }
        if (!checked.isEmpty()) { // a profile that no longer exists cannot stay ticked
            java.util.HashSet<String> names = new java.util.HashSet<String>();
            for (Profile p : ps) names.add(p.name);
            checked.retainAll(names);
        }
        selDel.setText(checked.isEmpty() ? a.getString(R.string.btn_delete) : a.getString(R.string.sel_delete, checked.size()));
        connectBtn.setText(active ? R.string.disconnect : R.string.connect);
        connectBtn.setBackground(active ? Ui.gradient(a, Ui.ERROR, android.graphics.Color.parseColor("#EC4899"), 14)
                : Ui.gradient(a, Ui.PRIMARY, android.graphics.Color.parseColor("#8B5CF6"), 14));
    }

    private void rebuild(List<Profile> ps, int sel) {
        list.removeAllViews();
        if (ps.isEmpty()) {
            list.addView(Ui.text(a, a.getString(R.string.no_profile), 13, Ui.MUTED, false));
        }
        for (int i = 0; i < ps.size(); i++) {
            final int idx = i;
            Profile p = ps.get(i);
            int col = color(p);
            LinearLayout row = new LinearLayout(a);
            row.setGravity(Gravity.CENTER_VERTICAL);
            int pd = Ui.dp(a, 14);
            row.setPadding(pd, Ui.dp(a, 12), pd, Ui.dp(a, 12));
            android.graphics.drawable.GradientDrawable bg = Ui.glass(a, 16, col);
            if (i == sel) bg.setStroke(Ui.dp(a, 2), col);
            row.setBackground(bg);
            boolean live = CkVpnService.activeName.equals(p.name) && CkVpnService.state != CkVpnService.ST_IDLE;
            if (selMode) { // a check box instead of the status dot
                final boolean on = checked.contains(p.name);
                TextView cb = Ui.text(a, on ? "☑" : "☐", 20, on ? Ui.PRIMARY : Ui.MUTED, true);
                row.addView(cb, new LinearLayout.LayoutParams(Ui.dp(a, 24), ViewGroup.LayoutParams.WRAP_CONTENT));
            } else {
                View dot = new View(a);
                dot.setBackground(Ui.oval(live ? (CkVpnService.state == CkVpnService.ST_CONNECTED ? Ui.OK : Ui.WARN) : Ui.MUTED));
                row.addView(dot, new LinearLayout.LayoutParams(Ui.dp(a, 9), Ui.dp(a, 9)));
            }
            LinearLayout col2 = new LinearLayout(a);
            col2.setOrientation(LinearLayout.VERTICAL);
            col2.setPadding(Ui.dp(a, 12), 0, 0, 0);
            final String[] pr = probe.get(p.name);
            col2.addView(Ui.text(a, p.name, 15, i == sel ? Ui.TEXT : Ui.MUTED, true));
            String sub = tag(p);
            if (live && CkVpnService.state == CkVpnService.ST_CONNECTED && CkVpnService.pingMs >= 0) sub += "  ·  " + CkVpnService.pingMs + " ms";
            TextView st = Ui.text(a, sub, 11, col, true);
            col2.addView(st);
            row.addView(col2, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
            if (pr != null && !(live && CkVpnService.state == CkVpnService.ST_CONNECTED)) { // the "Ping all" answer
                long ms = Long.parseLong(pr[1]);
                String txt = "wait".equals(pr[0]) ? "..." : "ok".equals(pr[0]) ? ms + " ms" : a.getString(R.string.ping_no);
                int pc = "wait".equals(pr[0]) ? Ui.MUTED : "ok".equals(pr[0]) ? (ms > 400 ? Ui.WARN : Ui.OK) : Ui.ERROR;
                row.addView(Ui.text(a, txt, 13, pc, true));
            }
            final String pname = p.name;
            row.setOnClickListener(new View.OnClickListener() {
                public void onClick(View v) {
                    if (selMode) {
                        if (!checked.remove(pname)) checked.add(pname);
                        selVer++;
                        refresh();
                    } else {
                        host.select(idx);
                    }
                }
            });
            list.addView(row, lp(0, 8));
        }
        renderDetail(ps.isEmpty() || sel < 0 || sel >= ps.size() ? null : ps.get(sel));
    }

    private void renderDetail(Profile p) {
        detail.removeAllViews();
        if (p == null) {
            detail.setBackground(Ui.glass(a, 18, Ui.PRIMARY));
            return;
        }
        int col = color(p);
        detail.setBackground(Ui.glass(a, 18, col));
        TextView badge = Ui.text(a, tag(p), 11, col, true);
        badge.setPadding(Ui.dp(a, 10), Ui.dp(a, 3), Ui.dp(a, 10), Ui.dp(a, 3));
        badge.setBackground(Ui.rounded(a, (0x33 << 24) | (col & 0xFFFFFF), 0, 12));
        LinearLayout.LayoutParams bl = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        detail.addView(badge, bl);
        TextView name = Ui.text(a, p.name, 21, Ui.TEXT, true);
        name.setPadding(0, Ui.dp(a, 8), 0, Ui.dp(a, 8));
        detail.addView(name);
        for (String[] kv : facts(p)) {
            LinearLayout row = new LinearLayout(a);
            row.setPadding(0, Ui.dp(a, 3), 0, Ui.dp(a, 3));
            TextView k = Ui.text(a, kv[0], 12, Ui.MUTED, false);
            row.addView(k, new LinearLayout.LayoutParams(Ui.dp(a, 104), ViewGroup.LayoutParams.WRAP_CONTENT));
            row.addView(Ui.text(a, kv[1], 13, Ui.TEXT, false), new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
            detail.addView(row);
        }
        String line = a.getString(R.string.st_disconnected);
        int lc = Ui.MUTED;
        boolean live = CkVpnService.activeName.equals(p.name);
        if (live && CkVpnService.state == CkVpnService.ST_CONNECTED) {
            line = a.getString(R.string.st_connected) + (CkVpnService.pingMs >= 0 ? "  ·  " + CkVpnService.pingMs + " ms" : "");
            lc = Ui.OK;
        } else if (live && CkVpnService.state == CkVpnService.ST_CONNECTING) {
            line = a.getString(R.string.st_connecting);
            lc = Ui.WARN;
        }
        TextView status = Ui.text(a, line, 14, lc, true);
        status.setPadding(0, Ui.dp(a, 10), 0, 0);
        detail.addView(status);
    }

    // ------------------------------------------------------------------ facts

    static String tag(Profile p) {
        if (p.isVless()) return "VLESS";
        if (p.isHy2()) return "Hysteria2";
        if (p.isAwg()) return p.awgName();
        if (p.isSnell()) return "Snell v" + ((p.snellVersion >= 1 && p.snellVersion <= 5) ? p.snellVersion : 5) + (p.obfs.length() > 0 ? " " + p.obfs : "");
        return p.isTls() ? "SSH + TLS" : "SSH";
    }

    static int color(Profile p) {
        if (p.isVless()) return android.graphics.Color.parseColor("#10B981");
        if (p.isHy2()) return android.graphics.Color.parseColor("#F59E0B");
        if (p.isAwg()) return android.graphics.Color.parseColor("#EC4899");
        if (p.isSnell()) return android.graphics.Color.parseColor("#8B5CF6");
        return Ui.PRIMARY;
    }

    private String[][] facts(Profile p) {
        java.util.ArrayList<String[]> f = new java.util.ArrayList<String[]>();
        f.add(new String[]{"Server", p.host + ":" + p.port});
        if (p.isVless()) {
            Uri u = Uri.parse(p.password);
            String sec = u.getQueryParameter("security");
            f.add(new String[]{"Security", sec == null || sec.length() == 0 ? "none" : sec.toUpperCase(Locale.US)});
            add(f, "Transport", u.getQueryParameter("type") == null ? "tcp" : u.getQueryParameter("type"));
            add(f, "SNI", u.getQueryParameter("sni"));
            add(f, "Fingerprint", u.getQueryParameter("fp"));
            add(f, "Flow", u.getQueryParameter("flow"));
        } else if (p.isHy2()) {
            Uri u = Uri.parse(p.password);
            f.add(new String[]{"Transport", "QUIC / UDP"});
            add(f, "SNI", u.getQueryParameter("sni"));
            add(f, "Obfuscation", u.getQueryParameter("obfs"));
            add(f, "Port hopping", u.getQueryParameter("mport"));
            if ("1".equals(u.getQueryParameter("insecure"))) f.add(new String[]{"Certificate", "not verified (insecure)"});
            else if (u.getQueryParameter("pinSHA256") != null) f.add(new String[]{"Certificate", "pinned"});
        } else if (p.isAwg()) {
            add(f, "Address", p.address);
            if (p.mtu > 0) add(f, "MTU", String.valueOf(p.mtu));
            add(f, "DNS", p.dns);
        } else if (p.isSnell()) {
            int v = (p.snellVersion >= 1 && p.snellVersion <= 5) ? p.snellVersion : 5;
            f.add(new String[]{"Version", "v" + v});
            f.add(new String[]{"Obfuscation", p.obfs.length() == 0 ? "off" : p.obfs});
            f.add(new String[]{"UDP", v >= 3 ? "yes" : "no"});
        } else {
            add(f, "User", p.user);
            f.add(new String[]{"Transport", p.isTls() ? "SSH over TLS" + (p.sni.length() > 0 ? " (" + p.sni + ")" : "") : "SSH"});
            f.add(new String[]{"UDPGW", p.udpgwEnabled ? p.udpgwAddr : "off"});
            f.add(new String[]{"Host key", p.hostKey.length() > 0 ? "pinned" : "not yet"});
        }
        return f.toArray(new String[0][]);
    }

    private static void add(java.util.List<String[]> f, String k, String v) {
        if (v != null && v.length() > 0) f.add(new String[]{k, v});
    }

    // ------------------------------------------------------------------ helpers

    private TextView pill(String text, boolean primary, int fg, View.OnClickListener l) {
        TextView v = Ui.text(a, text, 13, primary ? Ui.ON_PRIMARY : fg, true);
        v.setGravity(Gravity.CENTER);
        v.setPadding(Ui.dp(a, 6), Ui.dp(a, 12), Ui.dp(a, 6), Ui.dp(a, 12));
        v.setBackground(primary ? Ui.gradient(a, Ui.PRIMARY, android.graphics.Color.parseColor("#8B5CF6"), 14) : Ui.glass(a, 14, Ui.PRIMARY));
        v.setClickable(true);
        v.setOnClickListener(l);
        return v;
    }

    private LinearLayout.LayoutParams weight() {
        LinearLayout.LayoutParams l = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        l.setMargins(Ui.dp(a, 3), 0, Ui.dp(a, 3), 0);
        return l;
    }

    private LinearLayout.LayoutParams lp(int top, int bottomDp) {
        LinearLayout.LayoutParams l = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        l.setMargins(0, Ui.dp(a, top), 0, Ui.dp(a, bottomDp));
        return l;
    }
}
