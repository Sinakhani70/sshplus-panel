package com.ckclient.app;

import android.content.Context;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.util.TypedValue;
import android.view.Gravity;
import android.widget.TextView;

/** Colours of the CK.VPN panel and small view helpers (the UI is built in code, no layout files). */
final class Ui {
    private Ui() { }

    static final int BG = Color.parseColor("#0B1120");
    static final int CARD = Color.parseColor("#111827");
    static final int BORDER = Color.parseColor("#1F2937");
    static final int INPUT = Color.parseColor("#080C17");
    static final int TEXT = Color.parseColor("#F3F4F6");
    static final int MUTED = Color.parseColor("#9CA3AF");
    static final int PRIMARY = Color.parseColor("#06B6D4");
    static final int ON_PRIMARY = Color.parseColor("#031116");
    static final int OK = Color.parseColor("#10B981");
    static final int ERROR = Color.parseColor("#EF4444");
    static final int WARN = Color.parseColor("#F59E0B");

    static int dp(Context c, float v) {
        return (int) TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, c.getResources().getDisplayMetrics());
    }

    static GradientDrawable rounded(Context c, int fill, int stroke, float radiusDp) {
        GradientDrawable g = new GradientDrawable();
        g.setColor(fill);
        g.setCornerRadius(dp(c, radiusDp));
        if (stroke != 0) g.setStroke(dp(c, 1), stroke);
        return g;
    }

    /** Glass card: a soft vertical gradient (slate blue to deep navy) with a faint light edge. */
    static GradientDrawable glass(Context c, float radiusDp) {
        GradientDrawable g = new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, new int[]{Color.parseColor("#212D44"), Color.parseColor("#0F1626")});
        g.setCornerRadius(dp(c, radiusDp));
        g.setStroke(dp(c, 1), Color.parseColor("#2AFFFFFF"));
        return g;
    }

    /** Page background: the same aurora as the Windows app - navy with violet (top right), cyan (bottom left) and a little pink light. */
    static android.graphics.drawable.Drawable pageBackground(Context c) {
        android.graphics.drawable.Drawable[] layers = {
                new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, new int[]{Color.parseColor("#0D1424"), Color.parseColor("#070B16")}),
                radial(c, 0.92f, 0.04f, 520, "#8B5CF6", 0x77),
                radial(c, 0.04f, 0.98f, 480, "#06B6D4", 0x66),
                radial(c, 0.64f, 0.62f, 300, "#EC4899", 0x28)};
        return new android.graphics.drawable.LayerDrawable(layers);
    }

    private static GradientDrawable radial(Context c, float cx, float cy, float radiusDp, String rgb, int alpha) {
        int col = Color.parseColor(rgb);
        GradientDrawable g = new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, new int[]{(alpha << 24) | (col & 0xFFFFFF), col & 0xFFFFFF});
        g.setGradientType(GradientDrawable.RADIAL_GRADIENT);
        g.setGradientCenter(cx, cy);
        g.setGradientRadius(dp(c, radiusDp));
        return g;
    }

    /** Left-to-right gradient button background (primary actions). */
    static GradientDrawable gradient(Context c, int from, int to, float radiusDp) {
        GradientDrawable g = new GradientDrawable(GradientDrawable.Orientation.LEFT_RIGHT, new int[]{from, to});
        g.setCornerRadius(dp(c, radiusDp));
        return g;
    }

    /** Glass card whose body carries a trace of the given colour (cyan, violet, pink...). */
    static GradientDrawable glass(Context c, float radiusDp, int tint) {
        int top = blend(Color.parseColor("#212D44"), tint, 0.16f);
        GradientDrawable g = new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, new int[]{top, Color.parseColor("#0F1626")});
        g.setCornerRadius(dp(c, radiusDp));
        g.setStroke(dp(c, 1), (0x40 << 24) | (tint & 0xFFFFFF));
        return g;
    }

    private static int blend(int a, int b, float t) {
        return Color.rgb((int) (Color.red(a) * (1 - t) + Color.red(b) * t), (int) (Color.green(a) * (1 - t) + Color.green(b) * t), (int) (Color.blue(a) * (1 - t) + Color.blue(b) * t));
    }

    static GradientDrawable oval(int fill) {
        GradientDrawable g = new GradientDrawable();
        g.setShape(GradientDrawable.OVAL);
        g.setColor(fill);
        return g;
    }

    static TextView text(Context c, CharSequence t, float sp, int color, boolean bold) {
        TextView v = new TextView(c);
        v.setText(t);
        v.setTextSize(sp);
        v.setTextColor(color);
        if (bold) v.setTypeface(android.graphics.Typeface.DEFAULT_BOLD);
        return v;
    }

    static TextView button(Context c, CharSequence t, int bg, int fg, float sp) {
        TextView v = text(c, t, sp, fg, true);
        v.setGravity(Gravity.CENTER);
        v.setBackground(rounded(c, bg, bg == CARD ? BORDER : 0, 14));
        v.setPadding(dp(c, 14), dp(c, 12), dp(c, 14), dp(c, 12));
        v.setClickable(true);
        return v;
    }
}
