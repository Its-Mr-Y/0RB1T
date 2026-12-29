package dev.mry.orbit;

import android.content.res.AssetManager;
import org.json.JSONException;
import org.json.JSONObject;
import java.io.*;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.*;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Downloads verified web-bundle deltas from site/terminal/ into app-private content-addressed storage.
 * Unchanged files stay served straight from the APK's bundled assets so updates stay tiny.
 */
class WebUpdater {
    static final int SCHEMA = 1;
    static final int MAX_FILES = 200;
    static final int MAX_MANIFEST_BYTES = 256 * 1024;
    static final long MAX_FILE_BYTES = 32L * 1024 * 1024;
    static final String[] CORE_FILES = { "index.html", "dossiers.js", "engine.js", "viewport3d.js", "audio.js", "app.js" };
    static final Set<String> FORBIDDEN_PATHS = new HashSet<>(Arrays.asList(
            "site.txt", "phone.js", "bundled-manifest.json", "ota-manifest.json", "manifest.json", "sw.js", "commit.txt"));

    enum Status { UP_TO_DATE, UPDATED, NEEDS_APK, UNREACHABLE, CANCELLED, FAILED }

    interface ProgressListener {
        void onProgress(long doneBytes, long totalBytes);
    }

    static final class Entry {
        final String sha256;
        final long size;
        Entry(String sha256, long size) { this.sha256 = sha256; this.size = size; }
    }

    static final class Manifest {
        final String commit;
        final int minShell;
        final Map<String, Entry> files;
        final String rawJson;

        Manifest(String commit, int minShell, Map<String, Entry> files, String rawJson) {
            this.commit = commit;
            this.minShell = minShell;
            this.files = Collections.unmodifiableMap(files);
            this.rawJson = rawJson;
        }

        boolean sameFiles(Manifest other) {
            if (other == null || files.size() != other.files.size()) return false;
            for (Map.Entry<String, Entry> kv : files.entrySet()) {
                Entry o = other.files.get(kv.getKey());
                if (o == null || o.size != kv.getValue().size || !o.sha256.equals(kv.getValue().sha256)) return false;
            }
            return true;
        }

        static Manifest parse(String json) {
            if (json == null || json.length() > MAX_MANIFEST_BYTES) return null;
            try {
                JSONObject root = new JSONObject(json);
                if (root.optInt("schema", -1) != SCHEMA) return null;
                String commit = root.optString("commit", "");
                if (!isSafeCommit(commit)) return null;
                int minShell = root.optInt("minShell", -1);
                if (minShell < 1) return null;
                JSONObject obj = root.optJSONObject("files");
                if (obj == null || obj.length() > MAX_FILES) return null;
                Map<String, Entry> map = new LinkedHashMap<>();
                Iterator<String> it = obj.keys();
                while (it.hasNext()) {
                    String path = it.next();
                    if (!isSafePath(path)) return null;
                    JSONObject item = obj.optJSONObject(path);
                    if (item == null) return null;
                    String sha = item.optString("sha256", "");
                    long size = item.optLong("size", -1);
                    if (!isHexSha256(sha) || size < 0 || size > MAX_FILE_BYTES) return null;
                    map.put(path, new Entry(sha, size));
                }
                for (String core : CORE_FILES) {
                    if (!map.containsKey(core)) return null;
                }
                return new Manifest(commit, minShell, map, json);
            } catch (JSONException e) {
                return null;
            }
        }
    }

    /** Frozen view of the active bundle for one WebView load, so a running session never mixes two versions. */
    final class Snapshot {
        final Manifest active;
        Snapshot(Manifest active) { this.active = active; }

        String commit() { return active != null ? active.commit : ""; }

        InputStream open(AssetManager assets, String name) throws IOException {
            if (active == null || active == bundled) {
                return assets.open(name);
            }
            Entry e = active.files.get(name);
            if (e == null) return null;
            Entry b = bundled != null ? bundled.files.get(name) : null;
            if (b != null && b.sha256.equals(e.sha256)) {
                return assets.open(name);
            }
            File f = blobFile(e.sha256);
            if (!f.isFile()) return null;
            return new FileInputStream(f);
        }
    }

    private final AssetManager assets;
    private final File otaDir;
    private final File blobsDir;
    private final File activeFile;
    private final File apkVerFile;
    private final String site;
    private final int apkVersionCode;
    private final int shellVersion;
    private final boolean allowCleartext;
    private final Manifest bundled;
    private volatile Manifest active;

    WebUpdater(AssetManager assets, File filesDir, String site, int apkVersionCode, int shellVersion, boolean allowCleartext) {
        this.assets = assets;
        this.otaDir = new File(filesDir, "ota");
        this.blobsDir = new File(otaDir, "blobs");
        this.activeFile = new File(otaDir, "active.json");
        this.apkVerFile = new File(otaDir, "apk_version.txt");
        this.site = site.endsWith("/") ? site.substring(0, site.length() - 1) : site;
        this.apkVersionCode = apkVersionCode;
        this.shellVersion = shellVersion;
        this.allowCleartext = allowCleartext;
        this.bundled = loadBundled();
        this.active = loadInitialActive();
    }

    synchronized Snapshot snapshot() {
        return new Snapshot(active);
    }

    private Manifest loadBundled() {
        try (InputStream in = assets.open("bundled-manifest.json")) {
            return Manifest.parse(new String(readAll(in, MAX_MANIFEST_BYTES), StandardCharsets.UTF_8));
        } catch (IOException e) {
            return null;
        }
    }

    private Manifest loadInitialActive() {
        int savedApkVer = readIntFile(apkVerFile, -1);
        if (savedApkVer < apkVersionCode) {
            // Fresh install or upgraded APK: drop any older OTA overlay so the newer APK starts clean.
            deleteQuietly(activeFile);
            clearDirectory(blobsDir);
            if (otaDir.exists() || otaDir.mkdirs()) {
                writeStringAtomic(apkVerFile, Integer.toString(apkVersionCode));
            }
            return bundled;
        }
        if (!activeFile.isFile()) return bundled;
        try {
            String raw = readFileString(activeFile, MAX_MANIFEST_BYTES);
            Manifest candidate = Manifest.parse(raw);
            if (candidate != null && candidate.minShell <= shellVersion && isLocallyComplete(candidate, false)) {
                gcBlobs(candidate);
                return candidate;
            }
        } catch (IOException e) {
            // Fall through to bundled assets.
        }
        deleteQuietly(activeFile);
        gcBlobs(null);
        return bundled;
    }

    Status update(boolean onLaunch, AtomicBoolean cancelled, ProgressListener listener) {
        if (!allowCleartext && !site.startsWith("https://")) return Status.FAILED;
        if (cancelled.get()) return Status.CANCELLED;
        cleanTemps();

        String manifestJson;
        try {
            manifestJson = fetchText(site + "/terminal/ota-manifest.json", onLaunch ? 2500 : 5000, onLaunch ? 3500 : 8000, cancelled);
        } catch (CancelledException e) {
            return Status.CANCELLED;
        } catch (IOException e) {
            if (allowCleartext) android.util.Log.w("0RB1T-OTA", "manifest fetch failed: " + e);
            return Status.UNREACHABLE;
        }

        Manifest remote = Manifest.parse(manifestJson);
        if (remote == null) {
            if (allowCleartext) android.util.Log.w("0RB1T-OTA", "manifest parse failed");
            return Status.FAILED;
        }
        if (remote.minShell > shellVersion) return Status.NEEDS_APK;

        Manifest current = this.active;
        if (current != null && remote.commit.equals(current.commit) && remote.sameFiles(current)) {
            return Status.UP_TO_DATE;
        }

        // Server rolled back to the exact bundle baked into this APK.
        if (bundled != null && remote.commit.equals(bundled.commit) && remote.sameFiles(bundled)) {
            synchronized (this) {
                if (cancelled.get()) return Status.CANCELLED;
                deleteQuietly(activeFile);
                this.active = bundled;
            }
            return Status.UPDATED;
        }

        if (!blobsDir.exists() && !blobsDir.mkdirs()) return Status.FAILED;

        List<String> pathsToDownload = new ArrayList<>();
        Set<String> seenShas = new HashSet<>();
        long totalBytes = 0;
        for (Map.Entry<String, Entry> kv : remote.files.entrySet()) {
            if (cancelled.get()) return Status.CANCELLED;
            String path = kv.getKey();
            Entry entry = kv.getValue();
            if (matchesBundled(path, entry)) continue;
            File blob = blobFile(entry.sha256);
            if (blob.isFile() && blob.length() == entry.size && verifyFileSha256(blob, entry.sha256)) {
                if ("index.html".equals(path) && !hasAppInjectionAnchor(blob)) {
                    deleteQuietly(blob);
                } else {
                    continue;
                }
            } else if (blob.exists()) {
                deleteQuietly(blob);
            }
            if (seenShas.add(entry.sha256)) {
                pathsToDownload.add(path);
                totalBytes += entry.size;
            }
        }

        if (!pathsToDownload.isEmpty() && listener != null) {
            listener.onProgress(0, totalBytes);
        }

        long doneBytes = 0;
        for (String path : pathsToDownload) {
            if (cancelled.get()) return Status.CANCELLED;
            Entry entry = remote.files.get(path);
            try {
                downloadBlob(path, entry, doneBytes, totalBytes, cancelled, listener);
                doneBytes += entry.size;
                if (listener != null) listener.onProgress(doneBytes, totalBytes);
            } catch (CancelledException e) {
                return Status.CANCELLED;
            } catch (IOException e) {
                if (allowCleartext) android.util.Log.w("0RB1T-OTA", "blob download failed (" + path + "): " + e);
                return Status.FAILED;
            }
        }

        if (cancelled.get()) return Status.CANCELLED;
        if (!isLocallyComplete(remote, false)) return Status.FAILED;

        // Verify index.html injection point when served from OTA blob.
        Entry idx = remote.files.get("index.html");
        if (idx != null && !matchesBundled("index.html", idx) && !hasAppInjectionAnchor(blobFile(idx.sha256))) {
            return Status.FAILED;
        }

        synchronized (this) {
            if (cancelled.get()) return Status.CANCELLED;
            if (!writeStringAtomic(activeFile, remote.rawJson)) return Status.FAILED;
            writeStringAtomic(apkVerFile, Integer.toString(apkVersionCode));
            this.active = remote;
        }
        return Status.UPDATED;
    }

    /** Deletes unreferenced blobs; call only after any previous WebView snapshot has been destroyed. */
    synchronized void gcUnused() {
        gcBlobs(this.active == bundled ? null : this.active);
    }

    private boolean matchesBundled(String path, Entry entry) {
        if (bundled == null) return false;
        Entry b = bundled.files.get(path);
        return b != null && b.sha256.equals(entry.sha256) && b.size == entry.size;
    }

    private boolean isLocallyComplete(Manifest m, boolean verifyHashes) {
        for (Map.Entry<String, Entry> kv : m.files.entrySet()) {
            String path = kv.getKey();
            Entry entry = kv.getValue();
            if (matchesBundled(path, entry)) continue;
            File f = blobFile(entry.sha256);
            if (!f.isFile() || f.length() != entry.size) return false;
            if (verifyHashes && !verifyFileSha256(f, entry.sha256)) return false;
        }
        return true;
    }

    private File blobFile(String sha256) {
        return new File(blobsDir, sha256);
    }

    private void downloadBlob(String path, Entry entry, long doneBefore, long totalBytes,
                              AtomicBoolean cancelled, ProgressListener listener) throws IOException {
        HttpURLConnection c = openGet(site + "/terminal/" + path, 10000, 30000);
        File tmp = new File(blobsDir, entry.sha256 + ".tmp");
        try {
            int code = c.getResponseCode();
            if (code != 200) throw new IOException("HTTP " + code + " for " + path);
            MessageDigest md = sha256Digest();
            long read = 0;
            long lastReport = 0;
            byte[] buf = new byte[16384];
            try (InputStream in = c.getInputStream(); FileOutputStream out = new FileOutputStream(tmp)) {
                for (int n; (n = in.read(buf)) >= 0; ) {
                    if (cancelled.get()) throw new CancelledException();
                    read += n;
                    if (read > entry.size) throw new IOException("oversized file " + path);
                    md.update(buf, 0, n);
                    out.write(buf, 0, n);
                    if (listener != null && (read - lastReport >= 32768 || read == entry.size)) {
                        lastReport = read;
                        listener.onProgress(doneBefore + read, totalBytes);
                    }
                }
                out.flush();
                out.getFD().sync();
            }
            if (read != entry.size) throw new IOException("truncated file " + path);
            String actual = toHex(md.digest());
            if (!entry.sha256.equals(actual)) throw new IOException("hash mismatch for " + path);
            if ("index.html".equals(path) && !hasAppInjectionAnchor(tmp)) {
                throw new IOException("index.html missing app.js anchor");
            }
            File dst = blobFile(entry.sha256);
            if (!tmp.renameTo(dst)) {
                if (dst.isFile() && dst.length() == entry.size && verifyFileSha256(dst, entry.sha256)) {
                    deleteQuietly(tmp);
                } else {
                    throw new IOException("failed to commit blob for " + path);
                }
            }
        } catch (IOException e) {
            deleteQuietly(tmp);
            throw e;
        } finally {
            c.disconnect();
        }
    }

    private String fetchText(String url, int connectMs, int readMs, AtomicBoolean cancelled) throws IOException {
        HttpURLConnection c = openGet(url, connectMs, readMs);
        try {
            if (cancelled.get()) throw new CancelledException();
            int code = c.getResponseCode();
            if (code != 200) throw new IOException("HTTP " + code);
            try (InputStream in = c.getInputStream()) {
                return new String(readAllCancelable(in, MAX_MANIFEST_BYTES, cancelled), StandardCharsets.UTF_8);
            }
        } finally {
            c.disconnect();
        }
    }

    private HttpURLConnection openGet(String url, int connectMs, int readMs) throws IOException {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(connectMs);
        c.setReadTimeout(readMs);
        c.setInstanceFollowRedirects(false);
        c.setUseCaches(false);
        c.setRequestMethod("GET");
        c.setRequestProperty("Cache-Control", "no-cache");
        c.setRequestProperty("Pragma", "no-cache");
        return c;
    }

    private void gcBlobs(Manifest keepManifest) {
        File[] list = blobsDir.listFiles();
        if (list == null) return;
        Set<String> keep = new HashSet<>();
        if (keepManifest != null) {
            for (Map.Entry<String, Entry> kv : keepManifest.files.entrySet()) {
                if (!matchesBundled(kv.getKey(), kv.getValue())) {
                    keep.add(kv.getValue().sha256);
                }
            }
        }
        for (File f : list) {
            if (!keep.contains(f.getName())) deleteQuietly(f);
        }
    }

    private void cleanTemps() {
        cleanTempsIn(otaDir);
        cleanTempsIn(blobsDir);
    }

    private static void cleanTempsIn(File dir) {
        File[] list = dir.listFiles();
        if (list == null) return;
        for (File f : list) {
            if (f.isFile() && f.getName().endsWith(".tmp")) deleteQuietly(f);
        }
    }

    private static void clearDirectory(File dir) {
        File[] list = dir.listFiles();
        if (list == null) return;
        for (File f : list) deleteQuietly(f);
    }

    private static boolean hasAppInjectionAnchor(File htmlFile) {
        try {
            String html = readFileString(htmlFile, MAX_MANIFEST_BYTES);
            return html.contains("<script src=\"./phone.js\"></script>") || html.contains("<script src=\"./app.js\"></script>");
        } catch (IOException e) {
            return false;
        }
    }

    private static boolean verifyFileSha256(File f, String expectedHex) {
        try (InputStream in = new FileInputStream(f)) {
            MessageDigest md = sha256Digest();
            byte[] buf = new byte[16384];
            for (int n; (n = in.read(buf)) >= 0; ) md.update(buf, 0, n);
            return expectedHex.equals(toHex(md.digest()));
        } catch (IOException e) {
            return false;
        }
    }

    private static boolean writeStringAtomic(File dst, String content) {
        File parent = dst.getParentFile();
        if (parent != null && !parent.exists() && !parent.mkdirs()) return false;
        File tmp = new File(parent, dst.getName() + ".tmp");
        try (FileOutputStream out = new FileOutputStream(tmp)) {
            out.write(content.getBytes(StandardCharsets.UTF_8));
            out.flush();
            out.getFD().sync();
        } catch (IOException e) {
            deleteQuietly(tmp);
            return false;
        }
        if (tmp.renameTo(dst)) return true;
        deleteQuietly(tmp);
        return false;
    }

    private static int readIntFile(File f, int fallback) {
        if (!f.isFile()) return fallback;
        try {
            return Integer.parseInt(readFileString(f, 64).trim());
        } catch (IOException | NumberFormatException e) {
            return fallback;
        }
    }

    private static String readFileString(File f, int maxBytes) throws IOException {
        try (InputStream in = new FileInputStream(f)) {
            return new String(readAll(in, maxBytes), StandardCharsets.UTF_8);
        }
    }

    private static byte[] readAll(InputStream in, int maxBytes) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[4096];
        int total = 0;
        for (int n; (n = in.read(buf)) >= 0; ) {
            total += n;
            if (total > maxBytes) throw new IOException("response too large");
            out.write(buf, 0, n);
        }
        return out.toByteArray();
    }

    private static byte[] readAllCancelable(InputStream in, int maxBytes, AtomicBoolean cancelled) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[4096];
        int total = 0;
        for (int n; (n = in.read(buf)) >= 0; ) {
            if (cancelled.get()) throw new CancelledException();
            total += n;
            if (total > maxBytes) throw new IOException("response too large");
            out.write(buf, 0, n);
        }
        return out.toByteArray();
    }

    private static MessageDigest sha256Digest() {
        try { return MessageDigest.getInstance("SHA-256"); }
        catch (NoSuchAlgorithmException e) { throw new RuntimeException(e); }
    }

    private static String toHex(byte[] bytes) {
        char[] hex = new char[bytes.length * 2];
        final char[] digits = "0123456789abcdef".toCharArray();
        for (int i = 0; i < bytes.length; i++) {
            int v = bytes[i] & 0xFF;
            hex[i * 2] = digits[v >>> 4];
            hex[i * 2 + 1] = digits[v & 0x0F];
        }
        return new String(hex);
    }

    private static boolean isHexSha256(String s) {
        if (s == null || s.length() != 64) return false;
        for (int i = 0; i < 64; i++) {
            char c = s.charAt(i);
            if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
        }
        return true;
    }

    private static boolean isSafeCommit(String s) {
        if (s == null || s.isEmpty() || s.length() > 64) return false;
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '.' || c == '_' || c == '-')) {
                return false;
            }
        }
        return true;
    }

    private static boolean isSafePath(String p) {
        if (p == null || p.isEmpty() || p.length() > 200) return false;
        if (p.startsWith("/") || p.endsWith("/") || p.contains("..") || p.contains("//")) return false;
        if (FORBIDDEN_PATHS.contains(p)) return false;
        for (int i = 0; i < p.length(); i++) {
            char c = p.charAt(i);
            if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '.' || c == '_' || c == '-' || c == '/')) {
                return false;
            }
        }
        return true;
    }

    private static void deleteQuietly(File f) {
        if (f != null && f.exists()) f.delete();
    }

    private static final class CancelledException extends IOException { }
}
