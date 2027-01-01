package dev.mry.orbit;

import android.app.Activity;
import android.content.Intent;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Insets;
import android.graphics.Typeface;
import android.net.Uri;
import android.os.Bundle;
import android.util.TypedValue;
import android.view.*;
import android.webkit.*;
import android.widget.*;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * The 0RB1T orbital tracking terminal, bundled inside the app and shown edge to edge.
 * mobile/phone.js is the page's half of this bridge.
 */
public class MainActivity extends Activity {
    // The terminal's page lives inside the app; nothing at this host is ever fetched over the network.
    static final String PAGE = "https://app.0rb1t.mr-y.dev/", HOST = "app.0rb1t.mr-y.dev";
    static final Map<String, String> NO_CACHE = Collections.singletonMap("Cache-Control", "no-store");
    static final int VOID_BG = Color.rgb(10, 12, 13);
    static final int SURFACE = Color.rgb(22, 25, 27);
    static final int IVORY = Color.rgb(232, 230, 224);
    static final int SIGNAL = Color.rgb(226, 125, 76);
    static final int INK_DIM = Color.rgb(182, 184, 181);
    static final int TRACK_BG = Color.rgb(42, 46, 49);
    static final int REQ_IMPORT = 1001;
    static final int REQ_EXPORT = 1002;

    String site;           // where OTA bundles and APK downloads live, e.g. https://0rb1t.mr-y.dev
    FrameLayout root;
    WebView appView;
    WebUpdater updater;
    volatile WebUpdater.Snapshot served;
    LinearLayout updateOverlay;
    ProgressBar updateBar;
    TextView updateNote;
    LinearLayout updateActions;
    Runnable showSkipAction;
    volatile boolean destroyed;
    int updateGen;
    boolean updateRunning;
    boolean silentChecking;
    long lastCheckMs;
    volatile boolean pendingReloadReady;
    volatile String pendingReloadCommit = "";
    AtomicBoolean updateCancelled = new AtomicBoolean(false);
    final ExecutorService updateIo = Executors.newSingleThreadExecutor();
    final ExecutorService fileIo = Executors.newSingleThreadExecutor();

    volatile int cutLeft, cutTop, cutRight, cutBottom, imeBottom;
    ValueCallback<Uri[]> pendingImport;
    String pendingExportJson;

    static byte[] readAll(InputStream in) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[4096];
        for (int n; (n = in.read(buf)) >= 0; ) out.write(buf, 0, n);
        return out.toByteArray();
    }

    @Override protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        try (InputStream in = getAssets().open("site.txt")) {
            site = new String(readAll(in), StandardCharsets.UTF_8).trim();
        } catch (IOException e) {
            throw new RuntimeException(e);
        }
        if (BuildConfig.DEBUG) {
            WebView.setWebContentsDebuggingEnabled(true);
            String override = getIntent().getStringExtra("site");
            if (override != null && !override.isEmpty()) site = override;
        }
        getWindow().setDecorFitsSystemWindows(false);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        smooth();
        root = new FrameLayout(this);
        root.setBackgroundColor(getColor(R.color.void_bg));
        setContentView(root);
        root.setOnApplyWindowInsetsListener(new View.OnApplyWindowInsetsListener() {
            @Override public WindowInsets onApplyWindowInsets(View v, WindowInsets w) {
                Insets cut = w.getInsets(WindowInsets.Type.displayCutout());
                int keys = w.getInsets(WindowInsets.Type.ime()).bottom;
                cutLeft = cut.left;
                cutTop = cut.top;
                cutRight = cut.right;
                cutBottom = cut.bottom;
                imeBottom = keys;
                pushInsets();
                if (updateOverlay != null) {
                    Insets i = w.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
                    int pad = dp(24);
                    updateOverlay.setPadding(i.left + pad, i.top + pad, i.right + pad, i.bottom + pad);
                }
                // phone.js handles cutout and keyboard insets directly so the WebView does not double-shift
                return new WindowInsets.Builder(w).setInsets(WindowInsets.Type.ime(), Insets.NONE).build();
            }
        });
        updater = new WebUpdater(getAssets(), getFilesDir(), site, BuildConfig.VERSION_CODE, BuildConfig.SHELL_VERSION, BuildConfig.DEBUG);
        served = updater.snapshot();
        startTerminal();
        if (BuildConfig.OTA) {
            lastCheckMs = -60000L; // Force the first OTA check without delaying the bundled terminal.
            maybeCheckUpdateInBackground();
        }
    }

    void pushInsets() {
        if (appView == null) return;
        appView.evaluateJavascript(
                "window.orbitInsets && window.orbitInsets(" + cutLeft + "," + cutTop + "," + cutRight + "," + cutBottom + "," + imeBottom + ")",
                null);
    }

    int most = 60;         // frames a second the terminal asks for at most, 0 = full screen refresh rate
    /** Matches display refresh rate to target cadence; runs again when a foldable opens or closes. */
    void smooth() {
        Display d = getDisplay();
        if (d == null) return;
        Display.Mode now = d.getMode();
        float best = now.getRefreshRate();
        for (Display.Mode m : d.getSupportedModes()) {
            if (m.getPhysicalWidth() == now.getPhysicalWidth() && m.getPhysicalHeight() == now.getPhysicalHeight()) {
                float r = m.getRefreshRate();
                if (most == 0) best = Math.max(best, r);
                else if (Math.abs(r - most) < Math.abs(best - most)) best = r;
            }
        }
        WindowManager.LayoutParams p = getWindow().getAttributes();
        if (p.preferredRefreshRate == best) return;
        p.preferredRefreshRate = best;
        getWindow().setAttributes(p);
        if (appView != null && android.os.Build.VERSION.SDK_INT >= 35) {
            appView.setRequestedFrameRate(most == 0 ? View.REQUESTED_FRAME_RATE_CATEGORY_HIGH : most);
        }
    }

    @Override public void onConfigurationChanged(android.content.res.Configuration c) {
        super.onConfigurationChanged(c);
        smooth();
    }

    void startTerminal() {
        appView = new WebView(this);
        appView.setBackgroundColor(getColor(R.color.void_bg));
        WebSettings s = appView.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setMediaPlaybackRequiresUserGesture(false);
        s.setAllowFileAccess(false);
        s.setAllowContentAccess(false);
        s.setTextZoom(100);
        if (BuildConfig.DEBUG) s.setMixedContentMode(WebSettings.MIXED_CONTENT_ALWAYS_ALLOW);
        if (android.os.Build.VERSION.SDK_INT >= 35) {
            appView.setRequestedFrameRate(most == 0 ? View.REQUESTED_FRAME_RATE_CATEGORY_HIGH : most);
        }
        appView.setOverScrollMode(View.OVER_SCROLL_NEVER);
        appView.addJavascriptInterface(new Phone(), "Phone");
        appView.setWebChromeClient(new WebChromeClient() {
            @Override public boolean onShowFileChooser(WebView v, ValueCallback<Uri[]> cb, FileChooserParams params) {
                if (pendingImport != null) {
                    pendingImport.onReceiveValue(null);
                    pendingImport = null;
                }
                pendingImport = cb;
                Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
                intent.addCategory(Intent.CATEGORY_OPENABLE);
                intent.setType("*/*");
                intent.putExtra(Intent.EXTRA_MIME_TYPES, new String[] { "application/json", "text/plain" });
                try {
                    startActivityForResult(intent, REQ_IMPORT);
                    return true;
                } catch (android.content.ActivityNotFoundException e) {
                    pendingImport = null;
                    return false;
                }
            }
        });
        appView.setWebViewClient(new WebViewClient() {
            @Override public WebResourceResponse shouldInterceptRequest(WebView v, WebResourceRequest r) {
                return HOST.equals(r.getUrl().getHost()) ? serve(r.getUrl().getPath()) : null;
            }
            @Override public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest r) {
                if (HOST.equals(r.getUrl().getHost())) return false;
                outside(r.getUrl());
                return true;
            }
            @Override public void onPageFinished(WebView v, String url) {
                pushInsets();
            }
            // Android may reclaim WebView renderer memory while another app is in front
            @Override public boolean onRenderProcessGone(WebView v, RenderProcessGoneDetail d) {
                if (v == appView) {
                    root.removeView(v);
                    v.destroy();
                    appView = null;
                    startTerminal();
                }
                return true;
            }
        });
        root.addView(appView, 0, new FrameLayout.LayoutParams(-1, -1));
        appView.loadUrl(PAGE);
        appView.requestFocus();
    }

    void restartTerminal() {
        if (appView != null) {
            appView.clearCache(true);
            root.removeView(appView);
            appView.destroy();
            appView = null;
        }
        served = updater.snapshot();
        if (!updateIo.isShutdown()) {
            try {
                updateIo.execute(new Runnable() {
                    @Override public void run() { updater.gcUnused(); }
                });
            } catch (RejectedExecutionException ignored) { }
        }
        startTerminal();
    }

    static final Map<String, String> KINDS = createKinds();
    static Map<String, String> createKinds() {
        Map<String, String> m = new HashMap<>();
        m.put("html", "text/html");
        m.put("js", "text/javascript");
        m.put("css", "text/css");
        m.put("svg", "image/svg+xml");
        m.put("json", "application/json");
        m.put("png", "image/png");
        m.put("jpg", "image/jpeg");
        m.put("wasm", "application/wasm");
        m.put("mp3", "audio/mpeg");
        return Collections.unmodifiableMap(m);
    }

    WebResourceResponse serve(String path) {
        if (path == null || path.isEmpty() || path.equals("/")) path = "/index.html";
        String name = path.startsWith("/") ? path.substring(1) : path;
        int dot = name.lastIndexOf('.');
        String ext = dot >= 0 ? name.substring(dot + 1) : "";
        String kind = KINDS.containsKey(ext) ? KINDS.get(ext) : "application/octet-stream";
        try {
            InputStream in;
            if (name.equals("phone.js") || name.equals("site.txt") || name.equals("bundled-manifest.json")) {
                in = getAssets().open(name);
            } else {
                WebUpdater.Snapshot snap = served;
                in = snap != null ? snap.open(getAssets(), name) : getAssets().open(name);
                if (in == null) return answer(404, "Not Found", "");
            }
            if (name.equals("index.html")) {
                String html;
                try (InputStream s = in) { html = new String(readAll(s), StandardCharsets.UTF_8); }
                if (!html.contains("<script src=\"./phone.js\"></script>")) {
                    if (html.contains("<script type=\"module\" src=\"./app.js\"></script>")) {
                        html = html.replace("<script type=\"module\" src=\"./app.js\"></script>", "<script type=\"module\" src=\"./app.js\"></script>\n  <script src=\"./phone.js\"></script>");
                    } else {
                        html = html.replace("<script src=\"./app.js\"></script>", "<script src=\"./app.js\"></script>\n  <script src=\"./phone.js\"></script>");
                    }
                }
                return new WebResourceResponse("text/html", "utf-8", 200, "OK", NO_CACHE, new ByteArrayInputStream(html.getBytes(StandardCharsets.UTF_8)));
            }
            return new WebResourceResponse(kind, kind.startsWith("text/") || kind.equals("image/svg+xml") || kind.equals("application/json") ? "utf-8" : null, 200, "OK", NO_CACHE, in);
        } catch (IOException e) {
            return answer(404, "Not Found", "");
        }
    }

    static WebResourceResponse answer(int code, String why, String body) {
        return new WebResourceResponse("application/json", "utf-8", code, why, NO_CACHE, new ByteArrayInputStream(body.getBytes(StandardCharsets.UTF_8)));
    }

    class Phone {
        @JavascriptInterface public String site() { return site; }
        @JavascriptInterface public String commit() { WebUpdater.Snapshot snap = served; return snap != null ? snap.commit() : ""; }
        @JavascriptInterface public String version() { return BuildConfig.VERSION_NAME; }
        @JavascriptInterface public boolean otaEnabled() { return BuildConfig.OTA; }
        @JavascriptInterface public String insets() { return cutLeft + "," + cutTop + "," + cutRight + "," + cutBottom + "," + imeBottom; }
        @JavascriptInterface public String speed() {
            Display d = getDisplay();
            return d == null ? "" : Math.round(d.getRefreshRate()) + " of " + Math.round(getWindow().getAttributes().preferredRefreshRate) + " Hz";
        }
        @JavascriptInterface public void frames(final int n) {
            runOnUiThread(new Runnable() {
                @Override public void run() { most = n; smooth(); }
            });
        }
        @JavascriptInterface public void openExternal(final String url) {
            runOnUiThread(new Runnable() {
                @Override public void run() {
                    if (url != null && !url.isEmpty()) outside(Uri.parse(url));
                }
            });
        }
        @JavascriptInterface public void exportSave(final String filename, final String json) {
            runOnUiThread(new Runnable() {
                @Override public void run() {
                    if (destroyed || json == null) return;
                    String clean = filename == null ? "0rb1t_save.json" : filename.replaceAll("[^A-Za-z0-9._+-]", "_");
                    if (clean.isEmpty()) clean = "0rb1t_save.json";
                    pendingExportJson = json;
                    Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT);
                    intent.addCategory(Intent.CATEGORY_OPENABLE);
                    intent.setType("application/json");
                    intent.putExtra(Intent.EXTRA_TITLE, clean);
                    try {
                        startActivityForResult(intent, REQ_EXPORT);
                    } catch (android.content.ActivityNotFoundException e) {
                        pendingExportJson = null;
                        notifyExport(false, "No file saver app available on this device.");
                    }
                }
            });
        }
        @JavascriptInterface public void update() {
            runOnUiThread(new Runnable() {
                @Override public void run() {
                    if (destroyed) return;
                    if (!BuildConfig.OTA) { openApkDownload(); return; }
                    if (pendingReloadReady) {
                        saveAndRestartTerminal();
                        return;
                    }
                    runUpdate(false);
                }
            });
        }
        @JavascriptInterface public void reload() {
            runOnUiThread(new Runnable() {
                @Override public void run() {
                    if (destroyed) return;
                    saveAndRestartTerminal();
                }
            });
        }
    }

    void saveAndRestartTerminal() {
        pendingReloadReady = false;
        pendingReloadCommit = "";
        if (appView == null) {
            restartTerminal();
            return;
        }
        appView.evaluateJavascript("window.orbitAppPause && window.orbitAppPause(); true", new ValueCallback<String>() {
            @Override public void onReceiveValue(String value) {
                if (!destroyed) restartTerminal();
            }
        });
    }

    void notifyExport(final boolean ok, final String msg) {
        if (destroyed || appView == null) return;
        final String safe = msg.replace("\\", "\\\\").replace("\"", "\\\"");
        runOnUiThread(new Runnable() {
            @Override public void run() {
                if (appView != null) {
                    appView.evaluateJavascript("window.orbitExportDone && window.orbitExportDone(" + ok + ",\"" + safe + "\")", null);
                }
            }
        });
    }

    @Override protected void onActivityResult(int req, int res, Intent data) {
        super.onActivityResult(req, res, data);
        if (req == REQ_IMPORT) {
            ValueCallback<Uri[]> cb = pendingImport;
            pendingImport = null;
            if (cb != null) {
                Uri[] uris = (res == RESULT_OK && data != null && data.getData() != null) ? new Uri[] { data.getData() } : null;
                cb.onReceiveValue(uris);
            }
            return;
        }
        if (req == REQ_EXPORT) {
            final String payload = pendingExportJson;
            pendingExportJson = null;
            if (res != RESULT_OK || data == null || data.getData() == null || payload == null) return;
            final Uri uri = data.getData();
            if (!fileIo.isShutdown()) {
                fileIo.execute(new Runnable() {
                    @Override public void run() {
                        try (OutputStream out = getContentResolver().openOutputStream(uri, "wt")) {
                            if (out == null) throw new IOException("null stream");
                            byte[] bytes = payload.getBytes(StandardCharsets.UTF_8);
                            out.write(bytes);
                            out.flush();
                            notifyExport(true, "Saved snapshot (" + String.format(Locale.US, "%.1f KB", bytes.length / 1024.0) + ").");
                        } catch (IOException e) {
                            notifyExport(false, "Failed to write save snapshot.");
                        }
                    }
                });
            }
        }
    }

    int dp(int v) {
        return Math.round(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, getResources().getDisplayMetrics()));
    }

    void ensureUpdateOverlay() {
        if (updateOverlay != null) return;
        LinearLayout all = new LinearLayout(this);
        all.setOrientation(LinearLayout.VERTICAL);
        all.setGravity(Gravity.CENTER);
        all.setBackgroundColor(VOID_BG);
        all.setClickable(true);

        TextView kicker = new TextView(this);
        kicker.setText("0RB1T DSN // TERMINAL SYNC");
        kicker.setTextColor(SIGNAL);
        kicker.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11);
        kicker.setTypeface(Typeface.MONOSPACE);
        kicker.setLetterSpacing(0.14f);
        kicker.setGravity(Gravity.CENTER);
        all.addView(kicker, new LinearLayout.LayoutParams(-2, -2));

        TextView title = new TextView(this);
        title.setText("0RB1T");
        title.setTextColor(IVORY);
        title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 42);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        title.setLetterSpacing(0.16f);
        title.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams titleLp = new LinearLayout.LayoutParams(-2, -2);
        titleLp.topMargin = dp(6);
        all.addView(title, titleLp);

        updateBar = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
        updateBar.setMax(1000);
        updateBar.setProgress(0);
        updateBar.setProgressTintList(ColorStateList.valueOf(SIGNAL));
        updateBar.setProgressBackgroundTintList(ColorStateList.valueOf(TRACK_BG));
        updateBar.setVisibility(View.GONE);
        LinearLayout.LayoutParams barLp = new LinearLayout.LayoutParams(dp(240), -2);
        barLp.topMargin = dp(18);
        all.addView(updateBar, barLp);

        updateNote = new TextView(this);
        updateNote.setTextColor(INK_DIM);
        updateNote.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
        updateNote.setTypeface(Typeface.MONOSPACE);
        updateNote.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams noteLp = new LinearLayout.LayoutParams(-2, -2);
        noteLp.topMargin = dp(14);
        all.addView(updateNote, noteLp);

        updateActions = new LinearLayout(this);
        updateActions.setOrientation(LinearLayout.HORIZONTAL);
        updateActions.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams actLp = new LinearLayout.LayoutParams(-2, -2);
        actLp.topMargin = dp(18);
        all.addView(updateActions, actLp);

        updateOverlay = all;
        root.addView(all, new FrameLayout.LayoutParams(-1, -1));
        root.requestApplyInsets();
    }

    Button overlayButton(String label, boolean primary, View.OnClickListener click) {
        Button b = new Button(this);
        b.setText(label);
        b.setAllCaps(false);
        b.setTypeface(Typeface.MONOSPACE, primary ? Typeface.BOLD : Typeface.NORMAL);
        b.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        b.setPadding(dp(18), dp(10), dp(18), dp(10));
        if (primary) {
            b.setTextColor(VOID_BG);
            b.setBackgroundColor(IVORY);
        } else {
            b.setTextColor(IVORY);
            b.setBackgroundColor(SURFACE);
        }
        b.setOnClickListener(click);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
        lp.leftMargin = dp(6);
        lp.rightMargin = dp(6);
        b.setLayoutParams(lp);
        return b;
    }

    void closeUpdateOverlay() {
        cancelPendingSkip();
        if (updateOverlay != null) {
            root.removeView(updateOverlay);
            updateOverlay = null;
            updateBar = null;
            updateNote = null;
            updateActions = null;
        }
        if (appView != null) appView.requestFocus();
    }

    void cancelPendingSkip() {
        if (showSkipAction != null && root != null) {
            root.removeCallbacks(showSkipAction);
            showSkipAction = null;
        }
    }

    void openApkDownload() {
        outside(Uri.parse(site.startsWith("https://") ? site + "/0RB1T.apk" : "https://0rb1t.mr-y.dev/0RB1T.apk"));
    }

    static String formatBytes(long bytes) {
        if (bytes < 1024L * 1024L) {
            return String.format(Locale.US, "%d KB", Math.max(1L, (bytes + 512L) / 1024L));
        }
        return String.format(Locale.US, "%.1f MB", bytes / (1024.0 * 1024.0));
    }

    void runUpdate(final boolean onLaunch) {
        if (destroyed) return;
        if (updateRunning && !updateCancelled.get()) return;
        lastCheckMs = android.os.SystemClock.elapsedRealtime();
        updateCancelled.set(true);
        final int gen = ++updateGen;
        final AtomicBoolean cancelled = new AtomicBoolean(false);
        updateCancelled = cancelled;
        updateRunning = true;

        ensureUpdateOverlay();
        updateBar.setVisibility(View.GONE);
        updateBar.setProgress(0);
        updateNote.setText("Checking for terminal updates...");
        updateActions.removeAllViews();

        final Runnable cancelClick = new Runnable() {
            @Override public void run() {
                cancelled.set(true);
                if (gen == updateGen) updateRunning = false;
                closeUpdateOverlay();
                if (onLaunch && appView == null) startTerminal();
            }
        };

        if (onLaunch) {
            cancelPendingSkip();
            showSkipAction = new Runnable() {
                @Override public void run() {
                    if (destroyed || gen != updateGen || updateOverlay == null || !updateRunning) return;
                    if (updateActions.getChildCount() == 0) {
                        updateActions.addView(overlayButton("Skip", false, new View.OnClickListener() {
                            @Override public void onClick(View v) { cancelClick.run(); }
                        }));
                    }
                }
            };
            root.postDelayed(showSkipAction, 600);
        } else {
            updateActions.addView(overlayButton("Cancel", false, new View.OnClickListener() {
                @Override public void onClick(View v) { cancelClick.run(); }
            }));
        }

        try {
            updateIo.execute(new Runnable() {
                @Override public void run() {
                    final WebUpdater.Status status = updater.update(onLaunch, cancelled, new WebUpdater.ProgressListener() {
                        @Override public void onProgress(final long doneBytes, final long totalBytes) {
                            runOnUiThread(new Runnable() {
                                @Override public void run() {
                                    if (destroyed || gen != updateGen || updateOverlay == null || cancelled.get()) return;
                                    updateBar.setVisibility(View.VISIBLE);
                                    int pct = totalBytes > 0 ? (int) Math.min(1000, (doneBytes * 1000L) / totalBytes) : 1000;
                                    updateBar.setProgress(pct);
                                    updateNote.setText("Updating 0RB1T... " + formatBytes(doneBytes) + " / " + formatBytes(totalBytes));
                                    if (onLaunch && updateActions.getChildCount() == 0) {
                                        cancelPendingSkip();
                                        updateActions.addView(overlayButton("Skip", false, new View.OnClickListener() {
                                            @Override public void onClick(View v) { cancelClick.run(); }
                                        }));
                                    }
                                }
                            });
                        }
                    });
                    runOnUiThread(new Runnable() {
                        @Override public void run() {
                            if (destroyed || gen != updateGen) return;
                            updateRunning = false;
                            cancelPendingSkip();
                            if (cancelled.get()) return;
                            finishUpdate(onLaunch, status);
                        }
                    });
                }
            });
        } catch (RejectedExecutionException e) {
            if (gen == updateGen) updateRunning = false;
            closeUpdateOverlay();
            if (onLaunch && appView == null) startTerminal();
        }
    }

    void finishUpdate(final boolean onLaunch, WebUpdater.Status status) {
        if (status == WebUpdater.Status.UPDATED) {
            pendingReloadReady = false;
            pendingReloadCommit = "";
            closeUpdateOverlay();
            saveAndRestartTerminal();
            return;
        }
        if (status == WebUpdater.Status.NEEDS_APK) {
            if (!onLaunch) {
                closeUpdateOverlay();
                openApkDownload();
                return;
            }
            ensureUpdateOverlay();
            updateBar.setVisibility(View.GONE);
            updateNote.setText("A newer 0RB1T Android app is required.");
            updateActions.removeAllViews();
            updateActions.addView(overlayButton("Download app", true, new View.OnClickListener() {
                @Override public void onClick(View v) { openApkDownload(); }
            }));
            updateActions.addView(overlayButton("Continue", false, new View.OnClickListener() {
                @Override public void onClick(View v) { closeUpdateOverlay(); if (appView == null) startTerminal(); }
            }));
            return;
        }
        if (onLaunch) {
            closeUpdateOverlay();
            if (appView == null) startTerminal();
            return;
        }
        if (status == WebUpdater.Status.CANCELLED) {
            closeUpdateOverlay();
            return;
        }
        ensureUpdateOverlay();
        updateBar.setVisibility(View.GONE);
        updateActions.removeAllViews();
        if (status == WebUpdater.Status.UP_TO_DATE) {
            updateNote.setText("Already on the latest terminal update.");
            updateActions.addView(overlayButton("Retry", true, new View.OnClickListener() {
                @Override public void onClick(View v) { runUpdate(false); }
            }));
            updateActions.addView(overlayButton("Download APK", false, new View.OnClickListener() {
                @Override public void onClick(View v) { closeUpdateOverlay(); openApkDownload(); }
            }));
            updateActions.addView(overlayButton("Back", false, new View.OnClickListener() {
                @Override public void onClick(View v) { closeUpdateOverlay(); }
            }));
        } else {
            updateNote.setText(status == WebUpdater.Status.UNREACHABLE ? "Could not reach the update server." : "Update failed. Check your connection.");
            updateActions.addView(overlayButton("Retry", true, new View.OnClickListener() {
                @Override public void onClick(View v) { runUpdate(false); }
            }));
            updateActions.addView(overlayButton("Back", false, new View.OnClickListener() {
                @Override public void onClick(View v) { closeUpdateOverlay(); }
            }));
        }
    }

    void outside(Uri u) {
        if (u == null || !"https".equals(u.getScheme())) return;
        try {
            startActivity(new Intent(Intent.ACTION_VIEW, u));
        } catch (android.content.ActivityNotFoundException e) {
            /* no browser installed */
        }
    }

    @Override public void onBackPressed() {
        if (updateOverlay != null) {
            if (updateRunning) { updateCancelled.set(true); updateRunning = false; }
            closeUpdateOverlay();
            if (appView == null) startTerminal();
            return;
        }
        if (appView != null) {
            appView.evaluateJavascript("window.orbitBack ? window.orbitBack() : false", new ValueCallback<String>() {
                @Override public void onReceiveValue(String val) {
                    if (!"true".equals(val)) moveTaskToBack(true);
                }
            });
            return;
        }
        moveTaskToBack(true);
    }

    @Override public void onWindowFocusChanged(boolean has) {
        super.onWindowFocusChanged(has);
        if (!has) return;
        WindowInsetsController c = getWindow().getInsetsController();
        if (c == null) return;
        c.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
        c.hide(WindowInsets.Type.systemBars());
    }

    @Override protected void onPause() {
        super.onPause();
        if (appView != null) {
            appView.evaluateJavascript("window.orbitAppPause && window.orbitAppPause()", null);
            appView.onPause();
        }
    }

    @Override protected void onResume() {
        super.onResume();
        if (appView != null) {
            appView.onResume();
            maybeCheckUpdateInBackground();
        }
    }

    void maybeCheckUpdateInBackground() {
        if (!BuildConfig.OTA || destroyed || updateRunning || silentChecking || pendingReloadReady) return;
        long now = android.os.SystemClock.elapsedRealtime();
        long minInterval = BuildConfig.DEBUG ? 5000L : 60000L;
        if (now - lastCheckMs < minInterval) return;
        lastCheckMs = now;
        silentChecking = true;
        final AtomicBoolean bgCancel = new AtomicBoolean(false);
        try {
            updateIo.execute(new Runnable() {
                @Override public void run() {
                    final WebUpdater.Status status = updater.update(true, bgCancel, null);
                    final WebUpdater.Snapshot fresh = updater.snapshot();
                    runOnUiThread(new Runnable() {
                        @Override public void run() {
                            silentChecking = false;
                            if (destroyed || appView == null) return;
                            if (status == WebUpdater.Status.UPDATED) {
                                pendingReloadReady = true;
                                pendingReloadCommit = fresh != null ? fresh.commit() : "";
                                String safe = pendingReloadCommit.replaceAll("[^A-Za-z0-9._-]", "");
                                appView.evaluateJavascript("window.orbitUpdateReady && window.orbitUpdateReady(\"" + safe + "\")", null);
                            } else if (status == WebUpdater.Status.NEEDS_APK) {
                                appView.evaluateJavascript("window.orbitAppUpdateRequired && window.orbitAppUpdateRequired()", null);
                            }
                        }
                    });
                }
            });
        } catch (RejectedExecutionException e) {
            silentChecking = false;
        }
    }

    @Override protected void onDestroy() {
        destroyed = true;
        updateCancelled.set(true);
        cancelPendingSkip();
        if (pendingImport != null) {
            pendingImport.onReceiveValue(null);
            pendingImport = null;
        }
        if (appView != null) {
            root.removeView(appView);
            appView.destroy();
            appView = null;
        }
        updateIo.shutdownNow();
        fileIo.shutdownNow();
        super.onDestroy();
    }
}
