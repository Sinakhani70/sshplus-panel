package com.ckclient.app;

import android.Manifest;
import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.hardware.Camera;
import android.os.Build;
import android.os.Bundle;
import android.view.Gravity;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.TextView;
import android.widget.Toast;

import com.google.zxing.BarcodeFormat;
import com.google.zxing.BinaryBitmap;
import com.google.zxing.DecodeHintType;
import com.google.zxing.MultiFormatReader;
import com.google.zxing.PlanarYUVLuminanceSource;
import com.google.zxing.Result;
import com.google.zxing.common.HybridBinarizer;

import java.util.ArrayList;
import java.util.EnumMap;
import java.util.List;
import java.util.Map;

/** Scans a QR code with the camera (preview frames decoded by ZXing) and returns its text as EXTRA_TEXT. */
public class ScanActivity extends Activity implements SurfaceHolder.Callback, Camera.PreviewCallback {
    static final String EXTRA_TEXT = "text";
    private static final int REQ_CAMERA = 31;

    private SurfaceView surface;
    private Camera camera;
    private boolean surfaceReady, done, decoding;
    private final MultiFormatReader reader = new MultiFormatReader();
    private Thread worker;

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        Map<DecodeHintType, Object> hints = new EnumMap<DecodeHintType, Object>(DecodeHintType.class);
        List<BarcodeFormat> fmts = new ArrayList<BarcodeFormat>();
        fmts.add(BarcodeFormat.QR_CODE);
        hints.put(DecodeHintType.POSSIBLE_FORMATS, fmts);
        hints.put(DecodeHintType.TRY_HARDER, Boolean.TRUE);
        reader.setHints(hints);

        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(Color.BLACK);
        surface = new SurfaceView(this);
        surface.getHolder().addCallback(this);
        root.addView(surface, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        TextView hint = Ui.text(this, getString(R.string.scan_hint), 14, Color.WHITE, true);
        hint.setGravity(Gravity.CENTER);
        hint.setBackgroundColor(0x99000000);
        int p = Ui.dp(this, 14);
        hint.setPadding(p, p, p, p);
        root.addView(hint, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP));

        TextView cancel = Ui.text(this, getString(R.string.cancel), 15, Color.WHITE, true);
        cancel.setGravity(Gravity.CENTER);
        cancel.setBackground(Ui.rounded(this, 0xCC222222, 0x00000000, 14));
        cancel.setPadding(p * 2, p, p * 2, p);
        cancel.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { finish(); }
        });
        FrameLayout.LayoutParams clp = new FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
        clp.bottomMargin = Ui.dp(this, 36);
        root.addView(cancel, clp);
        setContentView(root);

        if (Build.VERSION.SDK_INT >= 23 && checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{Manifest.permission.CAMERA}, REQ_CAMERA);
        }
    }

    @Override
    public void onRequestPermissionsResult(int code, String[] perms, int[] res) {
        if (code != REQ_CAMERA) return;
        if (res.length > 0 && res[0] == PackageManager.PERMISSION_GRANTED) {
            startCamera();
        } else {
            Toast.makeText(this, R.string.scan_denied, Toast.LENGTH_LONG).show();
            finish();
        }
    }

    private boolean hasCameraPermission() {
        return Build.VERSION.SDK_INT < 23 || checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED;
    }

    @Override public void surfaceCreated(SurfaceHolder h) { surfaceReady = true; startCamera(); }
    @Override public void surfaceChanged(SurfaceHolder h, int f, int w, int hh) { }
    @Override public void surfaceDestroyed(SurfaceHolder h) { surfaceReady = false; stopCamera(); }

    @Override
    protected void onResume() {
        super.onResume();
        if (surfaceReady) startCamera();
    }

    @Override
    protected void onPause() {
        super.onPause();
        stopCamera();
    }

    private synchronized void startCamera() {
        if (camera != null || done || !surfaceReady || !hasCameraPermission()) return;
        try {
            camera = Camera.open();
            Camera.Parameters prm = camera.getParameters();
            List<String> modes = prm.getSupportedFocusModes();
            if (modes != null && modes.contains(Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE)) prm.setFocusMode(Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE);
            Camera.Size best = null;   // a mid-size preview: sharp enough for a QR, quick to decode
            for (Camera.Size s : prm.getSupportedPreviewSizes()) {
                if (s.width <= 1280 && s.height <= 960 && (best == null || s.width * s.height > best.width * best.height)) best = s;
            }
            if (best != null) prm.setPreviewSize(best.width, best.height);
            camera.setParameters(prm);
            camera.setDisplayOrientation(90);   // the activity is locked to portrait
            camera.setPreviewDisplay(surface.getHolder());
            camera.setPreviewCallback(this);
            camera.startPreview();
        } catch (Exception e) {
            stopCamera();
            Toast.makeText(this, getString(R.string.scan_err) + " " + e.getMessage(), Toast.LENGTH_LONG).show();
            finish();
        }
    }

    private synchronized void stopCamera() {
        if (camera == null) return;
        try {
            camera.setPreviewCallback(null);
            camera.stopPreview();
        } catch (Exception ignored) { }
        try { camera.release(); } catch (Exception ignored) { }
        camera = null;
    }

    @Override
    public void onPreviewFrame(final byte[] data, Camera cam) {
        if (done || decoding || data == null) return;
        Camera.Size sz = cam.getParameters().getPreviewSize();
        final int w = sz.width, h = sz.height;
        decoding = true;
        worker = new Thread(new Runnable() {
            public void run() {
                String text = null;
                try {
                    // Y plane of an NV21 frame is the luminance; QR codes are rotation-invariant
                    PlanarYUVLuminanceSource src = new PlanarYUVLuminanceSource(data, w, h, 0, 0, w, h, false);
                    Result r = reader.decodeWithState(new BinaryBitmap(new HybridBinarizer(src)));
                    text = r.getText();
                } catch (Exception notFound) {
                    // no code in this frame
                } finally {
                    reader.reset();
                }
                final String t = text;
                runOnUiThread(new Runnable() {
                    public void run() {
                        decoding = false;
                        if (t != null && t.length() > 0 && !done) {
                            done = true;
                            Intent r = new Intent();
                            r.putExtra(EXTRA_TEXT, t);
                            setResult(RESULT_OK, r);
                            finish();
                        }
                    }
                });
            }
        }, "qr-decode");
        worker.start();
    }
}
