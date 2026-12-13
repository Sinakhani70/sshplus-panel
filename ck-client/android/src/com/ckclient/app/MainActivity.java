package com.ckclient.app;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.DialogInterface;
import android.content.Intent;
import android.net.VpnService;
import android.os.Bundle;
import android.os.Handler;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.ArrayAdapter;
import android.widget.CheckBox;
import android.widget.EditText;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.Spinner;
import android.widget.TextView;
import android.widget.Toast;
import android.widget.AdapterView;

import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

public class MainActivity extends Activity {
    private static final int Color_PINK = android.graphics.Color.parseColor("#EC4899");
    private static final int Color_VIOLET = android.graphics.Color.parseColor("#8B5CF6");
    private static final int REQ_VPN = 1;
    private static final int REQ_FILE = 2;
    private static final int REQ_QR = 3;

    private Store store;
    private final Handler ui = new Handler();
    private List<Profile> profiles = new ArrayList<Profile>();

    private View dot;
    private TextView stText, stSub, stErr, statUp, statDown, statPing, connectBtn, bestBtn, udpgwInfo, logView, noProfile;
    private Spinner spinner;
    private String pendingStart;
    private Dashboard dashboard;
    private ProfilesPage profilesPage;
    private View[] pages;
    private TextView[] tabs;
    private View tabIndicator;
    private int curTab = -1;

    private final Runnable tick = new Runnable() {
        public void run() {
            render();
            ui.postDelayed(this, 1000);
        }
    };

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        store = new Store(this);
        getWindow().setStatusBarColor(Ui.BG);
        getWindow().setNavigationBarColor(Ui.BG);
        buildUi();
        reloadProfiles();
        handleIntent(getIntent());
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        handleIntent(intent);
    }

    @Override
    protected void onResume() {
        super.onResume();
        reloadProfiles();
        ui.post(tick);
    }

    @Override
    protected void onPause() {
        super.onPause();
        ui.removeCallbacks(tick);
    }

    // ------------------------------------------------------------------ UI

    private void buildUi() {
        int pad = Ui.dp(this, 16);
        ScrollView sv = new ScrollView(this);
        sv.setBackground(Ui.pageBackground(this));
        sv.setFillViewport(true);
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(pad, pad, pad, pad);
        sv.addView(root, new ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        // header
        LinearLayout head = new LinearLayout(this);
        head.setOrientation(LinearLayout.HORIZONTAL);
        head.setGravity(Gravity.CENTER_VERTICAL);
        ImageView logo = new ImageView(this);
        logo.setImageResource(R.drawable.logo);
        head.addView(logo, new LinearLayout.LayoutParams(Ui.dp(this, 48), Ui.dp(this, 48)));
        LinearLayout titles = new LinearLayout(this);
        titles.setOrientation(LinearLayout.VERTICAL);
        titles.setPadding(Ui.dp(this, 12), 0, Ui.dp(this, 12), 0);
        titles.addView(Ui.text(this, getString(R.string.app_name), 22, Ui.TEXT, true));
        titles.addView(Ui.text(this, getString(R.string.subtitle), 12, Ui.MUTED, false));
        head.addView(titles);
        root.addView(head, matchWrap(0, 0, 0, 14));

        // status card
        LinearLayout card = card();
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        dot = new View(this);
        dot.setBackground(Ui.oval(Ui.MUTED));
        row.addView(dot, new LinearLayout.LayoutParams(Ui.dp(this, 12), Ui.dp(this, 12)));
        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        col.setPadding(Ui.dp(this, 10), 0, Ui.dp(this, 10), 0);
        stText = Ui.text(this, "", 17, Ui.TEXT, true);
        stSub = Ui.text(this, "", 12, Ui.MUTED, false);
        col.addView(stText);
        col.addView(stSub);
        row.addView(col);
        card.addView(row);
        stErr = Ui.text(this, "", 12, Ui.ERROR, false);
        stErr.setPadding(0, Ui.dp(this, 6), 0, 0);
        card.addView(stErr);

        LinearLayout stats = new LinearLayout(this);
        stats.setOrientation(LinearLayout.HORIZONTAL);
        stats.setPadding(0, Ui.dp(this, 14), 0, 0);
        statUp = statBox(stats, getString(R.string.upload));
        statDown = statBox(stats, getString(R.string.download));
        statPing = statBox(stats, getString(R.string.ping));
        card.addView(stats);
        root.addView(card, matchWrap(0, 0, 0, 12));

        // connect
        connectBtn = Ui.button(this, "", Ui.PRIMARY, Ui.ON_PRIMARY, 17);
        connectBtn.setPadding(0, Ui.dp(this, 16), 0, Ui.dp(this, 16));
        connectBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { toggle(); }
        });
        root.addView(connectBtn, matchWrap(0, 0, 0, 10));
        bestBtn = Ui.button(this, getString(R.string.btn_best), Ui.CARD, Ui.PRIMARY, 14);
        bestBtn.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { pingAll(true); }
        });
        root.addView(bestBtn, matchWrap(0, 0, 0, 16));

        // profile picker
        root.addView(Ui.text(this, getString(R.string.profile), 11, Ui.MUTED, false), matchWrap(0, 0, 0, 6));
        spinner = new Spinner(this);
        spinner.setBackground(Ui.rounded(this, Ui.INPUT, Ui.BORDER, 12));
        spinner.setPadding(Ui.dp(this, 8), Ui.dp(this, 6), Ui.dp(this, 8), Ui.dp(this, 6));
        spinner.setOnItemSelectedListener(new AdapterView.OnItemSelectedListener() {
            public void onItemSelected(AdapterView<?> parent, View view, int position, long id) {
                if (position >= 0 && position < profiles.size()) {
                    store.setActive(profiles.get(position).name);
                    render();
                }
            }
            public void onNothingSelected(AdapterView<?> parent) { }
        });
        root.addView(spinner, matchWrap(0, 0, 0, 8));
        noProfile = Ui.text(this, getString(R.string.no_profile), 13, Ui.MUTED, false);
        root.addView(noProfile, matchWrap(0, 0, 0, 8));

        LinearLayout btns = new LinearLayout(this);
        btns.setOrientation(LinearLayout.HORIZONTAL);
        btns.addView(smallButton(getString(R.string.btn_import), Ui.PRIMARY, Ui.ON_PRIMARY, new View.OnClickListener() {
            public void onClick(View v) { importFromClipboard(); }
        }), weight());
        btns.addView(smallButton(getString(R.string.btn_qr), Ui.CARD, Ui.PRIMARY, new View.OnClickListener() {
            public void onClick(View v) { scanQr(); }
        }), weight());
        btns.addView(smallButton(getString(R.string.btn_file), Ui.CARD, Ui.PRIMARY, new View.OnClickListener() {
            public void onClick(View v) { pickFile(); }
        }), weight());
        btns.addView(smallButton(getString(R.string.btn_new), Ui.CARD, Ui.TEXT, new View.OnClickListener() {
            public void onClick(View v) { editProfile(null); }
        }), weight());
        btns.addView(smallButton(getString(R.string.btn_edit), Ui.CARD, Ui.TEXT, new View.OnClickListener() {
            public void onClick(View v) { Profile p = selected(); if (p != null) editProfile(p); }
        }), weight());
        btns.addView(smallButton(getString(R.string.btn_delete), Ui.CARD, Ui.ERROR, new View.OnClickListener() {
            public void onClick(View v) { deleteSelected(); }
        }), weight());
        root.addView(btns, matchWrap(0, 0, 0, 12));

        LinearLayout udp = card();
        udpgwInfo = Ui.text(this, "", 13, Ui.TEXT, false);
        udp.addView(udpgwInfo);
        root.addView(udp, matchWrap(0, 0, 0, 12));

        // log
        LinearLayout logHead = new LinearLayout(this);
        logHead.setOrientation(LinearLayout.HORIZONTAL);
        logHead.setGravity(Gravity.CENTER_VERTICAL);
        TextView lt = Ui.text(this, getString(R.string.log), 11, Ui.MUTED, false);
        logHead.addView(lt, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        TextView copy = Ui.text(this, getString(R.string.copy_log), 12, Ui.PRIMARY, true);
        copy.setPadding(Ui.dp(this, 8), Ui.dp(this, 4), Ui.dp(this, 8), Ui.dp(this, 4));
        copy.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) {
                ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
                cm.setPrimaryClip(ClipData.newPlainText("CK Client log", CkVpnService.logText()));
                Toast.makeText(MainActivity.this, R.string.log_copied, Toast.LENGTH_SHORT).show();
            }
        });
        logHead.addView(copy);
        root.addView(logHead, matchWrap(0, 0, 0, 6));
        logView = Ui.text(this, "", 11, Ui.MUTED, false);
        logView.setTypeface(android.graphics.Typeface.MONOSPACE);
        logView.setBackground(Ui.rounded(this, Ui.INPUT, Ui.BORDER, 12));
        logView.setPadding(Ui.dp(this, 10), Ui.dp(this, 10), Ui.dp(this, 10), Ui.dp(this, 10));
        logView.setTextIsSelectable(true);
        logView.setMinHeight(Ui.dp(this, 120));
        root.addView(logView, matchWrap(0, 0, 0, 10));

        root.addView(Ui.text(this, getString(R.string.about_note), 11, Ui.MUTED, false), matchWrap(0, 0, 0, 0));

        // ---- tabs: Home (this page), Dashboard, Unlock - the same pages as the Windows app
        dashboard = new Dashboard(this);
        profilesPage = new ProfilesPage(this, new ProfilesPage.Host() {
            public List<Profile> profiles() { return profiles; }
            public int selectedIndex() { return spinner == null ? -1 : spinner.getSelectedItemPosition(); }
            public void select(int i) { if (spinner != null && i >= 0 && i < profiles.size()) spinner.setSelection(i); }
            public void connectOrDisconnect() { toggle(); }
            public void edit(Profile p) { editProfile(p); }
            public void deleteSelected() { MainActivity.this.deleteSelected(); }
            public void importClipboard() { importFromClipboard(); }
            public void importFile() { pickFile(); }
            public void scanQr() { MainActivity.this.scanQr(); }
            public void pingAll() { MainActivity.this.pingAll(); }
            public void deleteMany(List<String> names) { MainActivity.this.deleteMany(names); }
            public void newProfile() { editProfile(null); }
        });
        pages = new View[]{sv, dashboard.dashView(), profilesPage.view(), dashboard.unlockView()};
        android.widget.FrameLayout frame = new android.widget.FrameLayout(this);
        for (int i = 0; i < pages.length; i++) frame.addView(pages[i], new ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        LinearLayout bar = new LinearLayout(this);
        bar.setPadding(0, Ui.dp(this, 4), 0, Ui.dp(this, 6));
        tabIndicator = new View(this);
        tabIndicator.setBackground(Ui.rounded(this, Ui.PRIMARY, 0, 2));
        int[] names = {R.string.tab_home, R.string.tab_dash, R.string.tab_profiles, R.string.tab_unlock};
        tabs = new TextView[4];
        for (int i = 0; i < 4; i++) {
            final int idx = i;
            tabs[i] = Ui.text(this, getString(names[i]), 13, Ui.MUTED, true);
            tabs[i].setGravity(Gravity.CENTER);
            tabs[i].setPadding(0, Ui.dp(this, 12), 0, Ui.dp(this, 12));
            tabs[i].setOnClickListener(new View.OnClickListener() {
                public void onClick(View v) { showTab(idx); }
            });
            bar.addView(tabs[i], new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        }
        LinearLayout outer = new LinearLayout(this);
        outer.setOrientation(LinearLayout.VERTICAL);
        outer.setBackgroundColor(Ui.BG);
        outer.addView(frame, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));
        View line = new View(this);
        line.setBackgroundColor(Ui.BORDER);
        outer.addView(line, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, Ui.dp(this, 1)));
        android.widget.FrameLayout barBox = new android.widget.FrameLayout(this);
        barBox.setBackgroundColor(Ui.CARD);
        barBox.addView(bar, new ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        android.widget.FrameLayout.LayoutParams ilp = new android.widget.FrameLayout.LayoutParams(Ui.dp(this, 28), Ui.dp(this, 3), Gravity.BOTTOM);
        ilp.bottomMargin = Ui.dp(this, 3);
        barBox.addView(tabIndicator, ilp);
        outer.addView(barBox, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        setContentView(outer);
        showTab(0);
    }

    private void showTab(final int i) {
        final boolean first = curTab < 0;
        for (int k = 0; k < pages.length; k++) {
            pages[k].setVisibility(k == i ? View.VISIBLE : View.GONE);
            tabs[k].setTextColor(k == i ? Ui.PRIMARY : Ui.MUTED);
        }
        curTab = i;
        // the indicator glides to the middle of the selected tab
        tabs[i].post(new Runnable() {
            public void run() {
                float x = tabs[i].getLeft() + (tabs[i].getWidth() - tabIndicator.getWidth()) / 2f;
                if (first) tabIndicator.setTranslationX(x);
                else tabIndicator.animate().translationX(x).setDuration(260).setInterpolator(new android.view.animation.DecelerateInterpolator()).start();
            }
        });
        if (first) return;
        // the page and its cards fade and rise in one after the other
        ViewGroup content = (ViewGroup) ((ScrollView) pages[i]).getChildAt(0);
        for (int k = 0; k < content.getChildCount(); k++) {
            View v = content.getChildAt(k);
            v.setAlpha(0f);
            v.setTranslationY(Ui.dp(this, 14));
            v.animate().alpha(1f).translationY(0f).setStartDelay(k * 55L).setDuration(260).setInterpolator(new android.view.animation.DecelerateInterpolator()).start();
        }
    }

    private LinearLayout card() {
        LinearLayout c = new LinearLayout(this);
        c.setOrientation(LinearLayout.VERTICAL);
        c.setBackground(Ui.glass(this, 18, android.graphics.Color.parseColor("#8B5CF6")));
        c.setElevation(Ui.dp(this, 4));
        int p = Ui.dp(this, 16);
        c.setPadding(p, p, p, p);
        return c;
    }

    private TextView statBox(LinearLayout parent, String title) {
        LinearLayout c = new LinearLayout(this);
        c.setOrientation(LinearLayout.VERTICAL);
        c.addView(Ui.text(this, title, 10, Ui.MUTED, false));
        TextView v = Ui.text(this, "-", 15, Ui.TEXT, true);
        c.addView(v);
        parent.addView(c, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        return v;
    }

    private TextView smallButton(String t, int bg, int fg, View.OnClickListener l) {
        TextView b = Ui.button(this, t, bg, fg, 13);
        b.setPadding(Ui.dp(this, 4), Ui.dp(this, 10), Ui.dp(this, 4), Ui.dp(this, 10));
        b.setOnClickListener(l);
        return b;
    }

    private LinearLayout.LayoutParams weight() {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        lp.setMargins(Ui.dp(this, 3), 0, Ui.dp(this, 3), 0);
        return lp;
    }

    private LinearLayout.LayoutParams matchWrap(int l, int t, int r, int bDp) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.setMargins(Ui.dp(this, l), Ui.dp(this, t), Ui.dp(this, r), Ui.dp(this, bDp));
        return lp;
    }

    // ------------------------------------------------------------------ state

    private void render() {
        int st = CkVpnService.state;
        boolean active = st == CkVpnService.ST_CONNECTING || st == CkVpnService.ST_CONNECTED;
        int color = Ui.MUTED;
        String text = getString(R.string.st_disconnected);
        if (st == CkVpnService.ST_CONNECTED) {
            color = CkVpnService.link ? Ui.OK : Ui.WARN;
            text = getString(CkVpnService.link ? R.string.st_connected : R.string.st_reconnecting);
        } else if (st == CkVpnService.ST_CONNECTING) {
            color = Ui.WARN;
            text = getString(R.string.st_connecting);
        } else if (st == CkVpnService.ST_ERROR) {
            color = Ui.ERROR;
            text = getString(R.string.st_error);
        }
        dot.setBackground(Ui.oval(color));
        stText.setText(text);
        String sub = "";
        if (active) {
            sub = CkVpnService.activeName;
            if (st == CkVpnService.ST_CONNECTED && CkVpnService.since > 0) {
                long s = (System.currentTimeMillis() - CkVpnService.since) / 1000;
                sub += String.format(Locale.US, " · %02d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60);
            }
        }
        stSub.setText(sub);
        stErr.setText(st == CkVpnService.ST_ERROR ? CkVpnService.error : "");

        boolean conn = st == CkVpnService.ST_CONNECTED;
        statUp.setText(conn ? bytes(CkVpnService.up) : "-");
        statDown.setText(conn ? bytes(CkVpnService.down) : "-");
        int ms = CkVpnService.pingMs;
        if (!conn) {
            statPing.setText("-");
            statPing.setTextColor(Ui.TEXT);
        } else if (ms < 0 || !CkVpnService.link) {
            statPing.setText("...");
            statPing.setTextColor(Ui.MUTED);
        } else {
            statPing.setText(ms + " ms");
            statPing.setTextColor(ms < 120 ? Ui.OK : (ms < 300 ? Ui.WARN : Ui.ERROR));
        }

        connectBtn.setText(active ? R.string.disconnect : R.string.connect);
        connectBtn.setBackground(active ? Ui.gradient(this, Ui.ERROR, Color_PINK, 14) : Ui.gradient(this, Ui.PRIMARY, Color_VIOLET, 14));
        connectBtn.setTextColor(active ? Color_WHITE : Ui.ON_PRIMARY);
        spinner.setEnabled(!active);

        Profile p = selected();
        if (p != null && p.isVless()) {
            udpgwInfo.setText("VLESS  ·  " + p.host + ":" + p.port);
        } else if (p != null && p.isHy2()) {
            udpgwInfo.setText("Hysteria2  ·  " + p.host + ":" + p.port);
        } else if (p != null && p.isAwg()) {
            udpgwInfo.setText(p.awgName() + "  ·  " + p.host + ":" + p.port);
        } else if (p != null && p.isSnell()) {
            udpgwInfo.setText("Snell v" + snellVer(p) + "  ·  obfs " + (p.obfs.length() == 0 ? "off" : p.obfs) + "  ·  UDP " + getString(snellVer(p) >= 3 ? R.string.on : R.string.off));
        } else if (p != null) {
            udpgwInfo.setText(getString(R.string.udpgw) + "  " + p.udpgwAddr + "   " + getString(p.udpgwEnabled ? R.string.on : R.string.off));
        } else {
            udpgwInfo.setText(getString(R.string.udpgw) + "  127.0.0.1:7300");
        }
        String log = CkVpnService.logText();
        if (!log.equals(logView.getText().toString())) logView.setText(log);
        dashboard.tick();
        profilesPage.refresh();
    }

    private static final int Color_WHITE = 0xFFFFFFFF;

    private static String bytes(long n) {
        String[] u = {"B", "KB", "MB", "GB", "TB"};
        double v = n;
        int i = 0;
        while (v >= 1024 && i < u.length - 1) { v /= 1024; i++; }
        return i == 0 ? n + " B" : String.format(Locale.US, "%.1f %s", v, u[i]);
    }

    // ------------------------------------------------------------------ profiles

    private Profile selected() {
        int i = spinner == null ? -1 : spinner.getSelectedItemPosition();
        return (i >= 0 && i < profiles.size()) ? profiles.get(i) : null;
    }

    private void reloadProfiles() {
        profiles = store.list();
        List<String> names = new ArrayList<String>();
        int sel = 0;
        String active = store.active();
        for (int i = 0; i < profiles.size(); i++) {
            names.add(profiles.get(i).name + "   ·   " + tag(profiles.get(i)));
            if (profiles.get(i).name.equals(active)) sel = i;
        }
        ArrayAdapter<String> ad = new ArrayAdapter<String>(this, android.R.layout.simple_spinner_item, names) {
            @Override
            public View getView(int position, View convertView, ViewGroup parent) {
                TextView v = (TextView) super.getView(position, convertView, parent);
                v.setTextColor(Ui.TEXT);
                v.setTextSize(15);
                return v;
            }

            @Override
            public View getDropDownView(int position, View convertView, ViewGroup parent) {
                TextView v = (TextView) super.getDropDownView(position, convertView, parent);
                v.setTextColor(Ui.TEXT);
                v.setBackgroundColor(Ui.CARD);
                v.setPadding(Ui.dp(MainActivity.this, 14), Ui.dp(MainActivity.this, 12), Ui.dp(MainActivity.this, 14), Ui.dp(MainActivity.this, 12));
                return v;
            }
        };
        ad.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);
        spinner.setAdapter(ad);
        if (!names.isEmpty()) spinner.setSelection(sel);
        spinner.setVisibility(names.isEmpty() ? View.GONE : View.VISIBLE);
        noProfile.setVisibility(names.isEmpty() ? View.VISIBLE : View.GONE);
    }

    private static int snellVer(Profile p) {
        return (p.snellVersion >= 1 && p.snellVersion <= 5) ? p.snellVersion : 5;
    }

    private static String tag(Profile p) {
        if (p.isVless()) return "VLESS";
        if (p.isHy2()) return "Hysteria2";
        if (p.isAwg()) return p.awgName();
        if (p.isSnell()) return "Snell v" + snellVer(p) + (p.obfs.length() > 0 ? " " + p.obfs : "");
        return p.isTls() ? "SSH + TLS" : "SSH";
    }

    private void deleteSelected() {
        final Profile p = selected();
        if (p == null) return;
        new AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
                .setMessage(getString(R.string.delete_q, p.name))
                .setPositiveButton(R.string.yes, new DialogInterface.OnClickListener() {
                    public void onClick(DialogInterface d, int w) { store.delete(p.name); reloadProfiles(); render(); }
                })
                .setNegativeButton(R.string.no, null)
                .show();
    }

    /** Select mode: delete the ticked profiles after one question; the connected one stays. */
    private void deleteMany(List<String> names) {
        final boolean active = CkVpnService.state == CkVpnService.ST_CONNECTING || CkVpnService.state == CkVpnService.ST_CONNECTED;
        final List<String> del = new java.util.ArrayList<String>();
        String skipped = null;
        for (String n : names) {
            if (active && n.equals(CkVpnService.activeName)) skipped = n; else del.add(n);
        }
        if (del.isEmpty()) {
            Toast.makeText(this, getString(R.string.sel_connected, skipped), Toast.LENGTH_LONG).show();
            return;
        }
        String q = del.size() == 1 ? getString(R.string.delete_q, del.get(0)) : getString(R.string.delete_many_q, del.size());
        if (skipped != null) q += "\n\n" + getString(R.string.sel_connected_stays, skipped);
        new AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
                .setMessage(q)
                .setPositiveButton(R.string.yes, new DialogInterface.OnClickListener() {
                    public void onClick(DialogInterface d, int w) {
                        for (String n : del) store.delete(n);
                        reloadProfiles();
                        profilesPage.selectionDone();
                        render();
                    }
                })
                .setNegativeButton(R.string.no, null)
                .show();
    }

    private void editProfile(final Profile original) {
        if (original != null && (original.isAwg() || original.isVless() || original.isHy2())) {
            Toast.makeText(this, original.isHy2() ? R.string.hy2_import_only : original.isVless() ? R.string.vless_import_only : R.string.awg_import_only, Toast.LENGTH_LONG).show();
            return;
        }
        final Profile p = original == null ? new Profile() : original;
        final boolean isNew = original == null;
        LinearLayout form = new LinearLayout(this);
        form.setOrientation(LinearLayout.VERTICAL);
        int pad = Ui.dp(this, 18);
        form.setPadding(pad, Ui.dp(this, 8), pad, 0);
        final List<View> sshViews = new ArrayList<View>();
        final List<View> snellViews = new ArrayList<View>();

        final EditText name = field(form, getString(R.string.f_name), p.name, false);
        name.setEnabled(isNew);
        addLabel(form, getString(R.string.f_protocol));
        final Spinner type = spinner(form, new String[]{"SSH + UDPGW", "Snell"}, p.isSnell() ? 1 : 0);

        addSection(form, getString(R.string.sec_server));
        final EditText host = field(form, getString(R.string.f_host), p.host, false);
        final EditText port = field(form, getString(R.string.f_port), String.valueOf(p.port), false);
        port.setInputType(InputType.TYPE_CLASS_NUMBER);

        // ---- SSH only
        sshViews.add(addSection(form, getString(R.string.sec_ssh_login)));
        final EditText user = field(form, getString(R.string.f_user), p.user, false, sshViews);
        boolean hasPw = !isNew && p.password.length() > 0 && !p.isSnell();
        final EditText pass = field(form, getString(hasPw ? R.string.f_pass_saved : R.string.f_pass), "", true, sshViews);
        sshViews.add(addSection(form, getString(R.string.sec_ssh_conn)));
        final CheckBox tls = check(form, getString(R.string.f_tls), p.isTls());
        sshViews.add(tls);
        final EditText sni = field(form, getString(R.string.f_sni), p.sni, false, sshViews);
        final CheckBox udp = check(form, getString(R.string.f_udpgw), p.udpgwEnabled);
        sshViews.add(udp);
        final EditText udpAddr = field(form, getString(R.string.f_udpgw_addr), p.udpgwAddr, false, sshViews);

        // ---- Snell only (the same options as the Snell accounts of the CK.VPN panel)
        snellViews.add(addSection(form, getString(R.string.sec_snell)));
        boolean hasPsk = !isNew && p.isSnell() && p.password.length() > 0;
        final EditText psk = field(form, getString(hasPsk ? R.string.f_psk_saved : R.string.f_psk), "", false, snellViews);
        snellViews.add(addHint(form, getString(R.string.hint_psk)));
        snellViews.add(addLabel(form, getString(R.string.f_snell_version)));
        final int[] verList = {5, 4, 3, 2, 1}; // 5 = the CK.VPN panel's default (6 is not supported yet)
        int verSel = 0;
        for (int i = 0; i < verList.length; i++) if (verList[i] == p.snellVersion) verSel = i;
        final Spinner ver = spinner(form, new String[]{"5", "4", "3", "2", "1"}, verSel);
        snellViews.add(ver);
        snellViews.add(addHint(form, getString(R.string.hint_version)));
        String[] obfsItems = {"off", "http", "tls"};
        int obfsSel = 0;
        for (int i = 0; i < obfsItems.length; i++) if (obfsItems[i].equals(p.obfs)) obfsSel = i;
        snellViews.add(addLabel(form, getString(R.string.f_obfs)));
        final Spinner obfs = spinner(form, obfsItems, obfsSel);
        snellViews.add(obfs);
        final EditText obfsHost = field(form, getString(R.string.f_obfs_host), p.obfsHost, false, snellViews);

        // ---- both
        addSection(form, getString(R.string.sec_network));
        final EditText dns = field(form, getString(R.string.f_dns), p.dns, false);
        final EditText ping = field(form, getString(R.string.f_ping), p.pingTarget, false);
        if (!isNew && p.hostKey.length() > 0 && !p.isSnell()) {
            TextView forget = Ui.text(this, getString(R.string.f_forget), 13, Ui.ERROR, true);
            forget.setPadding(0, Ui.dp(this, 12), 0, Ui.dp(this, 4));
            forget.setOnClickListener(new View.OnClickListener() {
                public void onClick(View v) { store.setHostKey(p.name, ""); p.hostKey = ""; v.setVisibility(View.GONE); }
            });
            form.addView(forget);
        }
        final Runnable applyType = new Runnable() {
            public void run() {
                boolean snell = type.getSelectedItemPosition() == 1;
                for (View v : sshViews) v.setVisibility(snell ? View.GONE : View.VISIBLE);
                for (View v : snellViews) v.setVisibility(snell ? View.VISIBLE : View.GONE);
            }
        };
        applyType.run();
        type.setOnItemSelectedListener(new AdapterView.OnItemSelectedListener() {
            public void onItemSelected(AdapterView<?> parent, View view, int position, long id) { applyType.run(); }
            public void onNothingSelected(AdapterView<?> parent) { }
        });

        ScrollView sc = new ScrollView(this);
        sc.addView(form);

        final AlertDialog dlg = new AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
                .setTitle(R.string.edit_title)
                .setView(sc)
                .setPositiveButton(R.string.save, null)
                .setNegativeButton(R.string.cancel, null)
                .create();
        dlg.setOnShowListener(new DialogInterface.OnShowListener() {
            public void onShow(DialogInterface d) {
                dlg.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(new View.OnClickListener() {
                    public void onClick(View v) {
                        boolean snell = type.getSelectedItemPosition() == 1;
                        String n = name.getText().toString().trim();
                        String h = host.getText().toString().trim();
                        String u = user.getText().toString().trim();
                        if (n.length() == 0 || h.length() == 0 || (!snell && u.length() == 0)) { toast(R.string.err_required); return; }
                        int prt;
                        try { prt = Integer.parseInt(port.getText().toString().trim()); } catch (Exception e) { prt = 0; }
                        if (prt < 1 || prt > 65535) { toast(R.string.err_port); return; }
                        if (isNew && store.get(n) != null) { toast(R.string.err_exists); return; }
                        String secret = (snell ? psk : pass).getText().toString().trim();
                        // a stored secret is only reusable for the same protocol
                        boolean haveOld = !isNew && p.password.length() > 0 && p.isSnell() == snell;
                        if (secret.length() == 0 && !haveOld) { toast(snell ? R.string.err_psk : R.string.err_secret); return; }
                        String pt = ping.getText().toString().trim();
                        Profile np = isNew ? new Profile() : p;
                        np.name = n; np.host = h; np.port = prt;
                        np.type = snell ? "snell" : "ssh";
                        if (secret.length() > 0) np.password = secret; else if (!haveOld) np.password = "";
                        if (snell) {
                            np.user = "";
                            String[] os = {"", "http", "tls"};
                            np.obfs = os[Math.max(0, obfs.getSelectedItemPosition())];
                            np.obfsHost = obfsHost.getText().toString().trim();
                            np.snellVersion = verList[Math.max(0, ver.getSelectedItemPosition())];
                            np.transport = "direct";
                            np.sni = "";
                            np.udpgwEnabled = true;
                        } else {
                            np.user = u;
                            np.transport = tls.isChecked() ? "tls" : "direct";
                            np.sni = sni.getText().toString().trim();
                            np.udpgwEnabled = udp.isChecked();
                            String ua = udpAddr.getText().toString().trim();
                            np.udpgwAddr = ua.length() == 0 ? "127.0.0.1:7300" : ua;
                        }
                        String dd = dns.getText().toString().trim();
                        np.dns = dd.length() == 0 ? "1.1.1.1,8.8.8.8" : dd.replace(" ", "");
                        np.pingTarget = pt.length() == 0 ? "1.1.1.1:443" : pt;
                        store.put(np);
                        store.setActive(np.name);
                        reloadProfiles();
                        render();
                        dlg.dismiss();
                    }
                });
            }
        });
        dlg.show();
    }

    private TextView addLabel(LinearLayout parent, String text) {
        TextView lbl = Ui.text(this, text, 12, Ui.MUTED, false);
        lbl.setPadding(0, Ui.dp(this, 10), 0, Ui.dp(this, 2));
        parent.addView(lbl);
        return lbl;
    }

    private TextView addSection(LinearLayout parent, String text) {
        TextView t = Ui.text(this, text.toUpperCase(), 11, Ui.PRIMARY, true);
        t.setPadding(0, Ui.dp(this, 18), 0, Ui.dp(this, 2));
        parent.addView(t);
        return t;
    }

    private TextView addHint(LinearLayout parent, String text) {
        TextView t = Ui.text(this, text, 11, Ui.MUTED, false);
        t.setPadding(0, Ui.dp(this, 2), 0, 0);
        parent.addView(t);
        return t;
    }

    private Spinner spinner(LinearLayout parent, String[] items, int sel) {
        Spinner sp = new Spinner(this);
        ArrayAdapter<String> ad = new ArrayAdapter<String>(this, android.R.layout.simple_spinner_item, items) {
            @Override
            public View getView(int position, View convertView, ViewGroup p) {
                TextView v = (TextView) super.getView(position, convertView, p);
                v.setTextColor(Ui.TEXT);
                return v;
            }

            @Override
            public View getDropDownView(int position, View convertView, ViewGroup p) {
                TextView v = (TextView) super.getDropDownView(position, convertView, p);
                v.setTextColor(Ui.TEXT);
                v.setBackgroundColor(Ui.CARD);
                return v;
            }
        };
        ad.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);
        sp.setAdapter(ad);
        sp.setSelection(sel);
        parent.addView(sp);
        return sp;
    }

    private EditText field(LinearLayout parent, String hint, String value, boolean password, List<View> group) {
        TextView lbl = addLabel(parent, hint);
        EditText e = field(parent, null, value, password);
        group.add(lbl);
        group.add(e);
        return e;
    }

    private EditText field(LinearLayout parent, String hint, String value, boolean password) {
        if (hint != null) addLabel(parent, hint);
        EditText e = new EditText(this);
        e.setText(value);
        e.setTextColor(Ui.TEXT);
        e.setSingleLine(true);
        e.setInputType(password ? (InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD) : (InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS));
        parent.addView(e);
        return e;
    }

    private CheckBox check(LinearLayout parent, String text, boolean on) {
        CheckBox c = new CheckBox(this);
        c.setText(text);
        c.setTextColor(Ui.TEXT);
        c.setChecked(on);
        c.setPadding(0, Ui.dp(this, 8), 0, Ui.dp(this, 4));
        parent.addView(c);
        return c;
    }

    private void toast(int res) { Toast.makeText(this, res, Toast.LENGTH_SHORT).show(); }

    // ------------------------------------------------------------------ connect

    private void toggle() {
        int st = CkVpnService.state;
        if (st == CkVpnService.ST_CONNECTING || st == CkVpnService.ST_CONNECTED) {
            CkVpnService.stop(this);
            return;
        }
        Profile p = selected();
        if (p == null) { toast(R.string.err_no_profile); return; }
        store.setActive(p.name);
        pendingStart = p.name;
        Intent prep = VpnService.prepare(this);
        if (prep != null) {
            startActivityForResult(prep, REQ_VPN);
        } else {
            startVpn();
        }
    }

    private void startVpn() {
        if (pendingStart != null) CkVpnService.start(this, pendingStart);
        pendingStart = null;
        ui.postDelayed(new Runnable() { public void run() { render(); } }, 300);
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode == REQ_FILE) {
            if (resultCode == RESULT_OK && data != null && data.getData() != null) importUri(data.getData());
            return;
        }
        if (requestCode == REQ_QR) {
            if (resultCode == RESULT_OK && data != null) {
                String t = data.getStringExtra(ScanActivity.EXTRA_TEXT);
                if (t != null && t.trim().length() > 0) runImport(t);
            }
            return;
        }
        if (requestCode == REQ_VPN) {
            if (resultCode == RESULT_OK) startVpn(); else { pendingStart = null; toast(R.string.err_perm); }
        }
    }

    // ------------------------------------------------------------------ import

    private void handleIntent(Intent i) {
        if (i == null) return;
        String text = null;
        if (Intent.ACTION_VIEW.equals(i.getAction()) && i.getData() != null
                && ("content".equals(i.getData().getScheme()) || "file".equals(i.getData().getScheme()))) {
            android.net.Uri u = i.getData();   // a .yaml opened with CK Client
            i.setAction(Intent.ACTION_MAIN);
            i.setData(null);
            importUri(u);
            return;
        }
        if (Intent.ACTION_VIEW.equals(i.getAction()) && i.getData() != null) {
            text = i.getDataString();
        } else if (Intent.ACTION_SEND.equals(i.getAction())) {
            text = i.getStringExtra(Intent.EXTRA_TEXT);
        }
        if (text != null && text.trim().length() > 0) {
            i.setAction(Intent.ACTION_MAIN); // handle once
            i.setData(null);
            runImport(text);
        }
    }

    /** A Snell .yaml (Clash/mihomo), a Surge config or a text file with links. */
    private void pickFile() {
        Intent i = new Intent(Intent.ACTION_OPEN_DOCUMENT);
        i.addCategory(Intent.CATEGORY_OPENABLE);
        i.setType("*/*");
        try {
            startActivityForResult(i, REQ_FILE);
        } catch (Exception e) {
            Toast.makeText(this, String.valueOf(e.getMessage()), Toast.LENGTH_LONG).show();
        }
    }

    private void importUri(final android.net.Uri uri) {
        new Thread(new Runnable() {
            public void run() {
                String text = null;
                String err = null;
                try {
                    java.io.InputStream in = getContentResolver().openInputStream(uri);
                    java.io.ByteArrayOutputStream bo = new java.io.ByteArrayOutputStream();
                    byte[] buf = new byte[8192];
                    int n;
                    while ((n = in.read(buf)) > 0 && bo.size() < (1 << 20)) bo.write(buf, 0, n);
                    in.close();
                    text = bo.toString("UTF-8");
                } catch (Exception e) {
                    err = e.getMessage();
                }
                final String t = text;
                final String msg = err;
                runOnUiThread(new Runnable() {
                    public void run() {
                        if (t == null) Toast.makeText(MainActivity.this, getString(R.string.file_err) + " " + msg, Toast.LENGTH_LONG).show();
                        else runImport(t);
                    }
                });
            }
        }, "read-file").start();
    }

    /** The camera reads the QR code of an account (ssh://, vless://, a Snell line...) and imports it like pasted text. */
    private void scanQr() {
        startActivityForResult(new Intent(this, ScanActivity.class), REQ_QR);
    }

    private boolean pingBusy;

    /**
     * "Ping all": every profile is measured without connecting it, by the engine ("ckengine probe"):
     * TCP connect for SSH / Snell / VLESS, a real handshake for WireGuard / AmneziaWG, a QUIC session
     * for Hysteria 2. Answers fill the rows as they arrive; the connected profile is left alone.
     */
    private void pingAll() { pingAll(false); }

    /** best=true is "Best connect" (Home): measure everything, then connect to the lowest ping. */
    private void pingAll(final boolean best) {
        if (pingBusy) return;
        if (best && (CkVpnService.state == CkVpnService.ST_CONNECTING || CkVpnService.state == CkVpnService.ST_CONNECTED)) {
            toast(R.string.best_disconnect_first);
            return;
        }
        if (profiles.isEmpty()) { toast(R.string.err_no_profile); return; }
        final boolean active = CkVpnService.state == CkVpnService.ST_CONNECTING || CkVpnService.state == CkVpnService.ST_CONNECTED;
        final List<Profile> todo = new java.util.ArrayList<Profile>();
        profilesPage.clearProbe();
        for (Profile p : profiles) {
            if (active && p.name.equals(CkVpnService.activeName)) continue; // a second handshake would disturb the live tunnel
            todo.add(p);
            profilesPage.setProbe(p.name, "wait", 0, "", "");
        }
        if (todo.isEmpty()) return;
        pingBusy = true;
        profilesPage.setPinging(true);
        if (best) bestBtn.setText(R.string.best_testing);
        new Thread(new Runnable() {
            public void run() {
                final String[][] res = new String[todo.size()][];
                try {
                    // The engine has no DNS of its own on Android (no /etc/resolv.conf): the app resolves the names.
                    org.json.JSONArray arr = new org.json.JSONArray();
                    for (Profile p : todo) {
                        org.json.JSONObject pj = p.toJson(true);
                        if (p.host != null && p.host.length() > 0 && !p.host.matches("[0-9.:]+")) {
                            try {
                                java.net.InetAddress[] all = java.net.InetAddress.getAllByName(p.host);
                                String ip = null;
                                for (java.net.InetAddress x : all) if (x instanceof java.net.Inet4Address) { ip = x.getHostAddress(); break; }
                                if (ip == null && all.length > 0) ip = all[0].getHostAddress();
                                if (ip != null) pj.put("dialAddr", ip);
                            } catch (Exception noDns) { /* the engine then reports "cannot resolve" */ }
                        }
                        arr.put(pj);
                    }
                    Process pr = new ProcessBuilder(Importer.engine(MainActivity.this).getAbsolutePath(), "probe").redirectErrorStream(false).start();
                    java.io.OutputStream os = pr.getOutputStream();
                    os.write(arr.toString().getBytes("UTF-8")); // the profiles hold passwords: stdin, never a file
                    os.close();
                    java.io.BufferedReader r = new java.io.BufferedReader(new java.io.InputStreamReader(pr.getInputStream(), "UTF-8"));
                    String line;
                    while ((line = r.readLine()) != null) {
                        try {
                            final org.json.JSONObject o = new org.json.JSONObject(line);
                            final int i = o.optInt("i", -1);
                            if (i < 0 || i >= todo.size()) continue;
                            final String[] one = new String[]{o.optBoolean("ok") ? "ok" : "no", String.valueOf(o.optLong("ms")), o.optString("proto"), o.optString("err")};
                            res[i] = one;
                            final String name = todo.get(i).name;
                            runOnUiThread(new Runnable() {
                                public void run() { profilesPage.setProbe(name, one[0], Long.parseLong(one[1]), one[2], one[3]); }
                            });
                        } catch (Exception notJson) { }
                    }
                    pr.waitFor();
                } catch (Exception e) {
                    // the summary below shows what is missing
                }
                runOnUiThread(new Runnable() {
                    public void run() {
                        pingBusy = false;
                        profilesPage.setPinging(false);
                        if (best) { bestBtn.setText(R.string.btn_best); bestFinish(todo, res); }
                        else showPingSummary(todo, res);
                    }
                });
            }
        }, "ping-all").start();
    }

    private void bestFinish(List<Profile> todo, String[][] res) {
        int bi = -1;
        long bms = 0;
        for (int i = 0; i < todo.size(); i++) {
            String[] x = res[i];
            if (x == null || !"ok".equals(x[0])) continue;
            long ms = Long.parseLong(x[1]);
            if (bi < 0 || ms < bms) { bi = i; bms = ms; }
        }
        if (bi < 0) { showPingSummary(todo, res); return; }
        Profile p = todo.get(bi);
        Toast.makeText(this, getString(R.string.best_chosen, p.name, bms), Toast.LENGTH_LONG).show();
        store.setActive(p.name);
        reloadProfiles();
        pendingStart = p.name;
        Intent prep = VpnService.prepare(this);
        if (prep != null) startActivityForResult(prep, REQ_VPN); else startVpn();
    }

    private void showPingSummary(List<Profile> todo, String[][] res) {
        StringBuilder ok = new StringBuilder(), bad = new StringBuilder();
        int n = 0;
        for (int i = 0; i < todo.size(); i++) {
            String[] r = res[i];
            String name = todo.get(i).name;
            if (r != null && "ok".equals(r[0])) {
                n++;
                ok.append("✔ ").append(r[1]).append(" ms   ").append(name).append("  (").append(r[2]).append(")\n");
            } else {
                bad.append("✘ ").append(name).append("  (").append(r == null ? tag(todo.get(i)) : r[2]).append(")")
                        .append(r != null && r[3].length() > 0 ? ": " + r[3] : "").append("\n");
            }
        }
        String msg = getString(R.string.ping_summary, n, todo.size()) + "\n\n" + ok + bad + "\n" + getString(R.string.ping_note);
        new AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
                .setTitle(R.string.btn_pingall)
                .setMessage(msg)
                .setPositiveButton(android.R.string.ok, null)
                .show();
    }

    private void importFromClipboard() {
        ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
        String text = "";
        if (cm != null && cm.hasPrimaryClip() && cm.getPrimaryClip().getItemCount() > 0) {
            CharSequence cs = cm.getPrimaryClip().getItemAt(0).coerceToText(this);
            if (cs != null) text = cs.toString();
        }
        if (text.trim().length() == 0) {
            // Android 10+ lets only the focused app read the clipboard; offer a paste box as a fallback
            final EditText box = new EditText(this);
            box.setHint(R.string.import_hint);
            box.setTextColor(Ui.TEXT);
            box.setHintTextColor(Ui.MUTED);
            new AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
                    .setTitle(R.string.import_paste)
                    .setMessage(R.string.clip_empty)
                    .setView(box)
                    .setPositiveButton(R.string.btn_import, new DialogInterface.OnClickListener() {
                        public void onClick(DialogInterface d, int w) { runImport(box.getText().toString()); }
                    })
                    .setNegativeButton(R.string.cancel, null)
                    .show();
            return;
        }
        runImport(text);
    }

    private void runImport(final String text) {
        new Thread(new Runnable() {
            public void run() {
                List<Profile> found = null;
                String err = null;
                try {
                    found = Importer.importText(MainActivity.this, text);
                } catch (Exception e) {
                    err = e.getMessage();
                }
                final List<Profile> res = found;
                final String msg = err;
                runOnUiThread(new Runnable() {
                    public void run() {
                        if (res == null || res.isEmpty()) {
                            Toast.makeText(MainActivity.this, msg == null ? getString(R.string.clip_empty) : msg, Toast.LENGTH_LONG).show();
                        } else {
                            confirmImport(res);
                        }
                    }
                });
            }
        }, "import").start();
    }

    private void confirmImport(final List<Profile> found) {
        StringBuilder sb = new StringBuilder();
        for (Profile p : found) sb.append("• ").append(p.name).append("  (").append(p.host).append(':').append(p.port).append(p.isVless() ? ", VLESS" : p.isHy2() ? ", Hysteria2" : p.isAwg() ? ", " + p.awgName() : p.isSnell() ? ", Snell" : (p.isTls() ? ", TLS" : "")).append(")\n");
        new AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
                .setTitle(R.string.import_title)
                .setMessage(getString(R.string.import_n, found.size(), sb.toString().trim()))
                .setPositiveButton(R.string.yes, new DialogInterface.OnClickListener() {
                    public void onClick(DialogInterface d, int w) {
                        String first = addImported(found);
                        store.setActive(first);
                        reloadProfiles();
                        render();
                        Toast.makeText(MainActivity.this, getString(R.string.import_done, found.size()), Toast.LENGTH_SHORT).show();
                    }
                })
                .setNegativeButton(R.string.no, null)
                .show();
    }

    /** The same account on the same server just updates the password; a clashing name gets a numeric suffix. */
    private String addImported(List<Profile> found) {
        String first = "";
        for (Profile p : found) {
            Profile old = store.get(p.name);
            if (old != null && old.host.equals(p.host) && old.port == p.port && old.user.equals(p.user)) {
                old.password = p.password;
                old.type = p.type;
                old.obfs = p.obfs;
                old.obfsHost = p.obfsHost;
                old.snellVersion = p.snellVersion;
                old.transport = p.transport;
                old.sni = p.sni;
                store.put(old);
                if (first.length() == 0) first = old.name;
                continue;
            }
            String base = p.name;
            int n = 2;
            while (store.get(p.name) != null) { p.name = base + " (" + n + ")"; n++; }
            store.put(p);
            if (first.length() == 0) first = p.name;
        }
        return first;
    }
}
