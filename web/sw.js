// 0RB1T (0RB1T.MR-Y.DEV) -- Network-first Service Worker for offline-ready mobile PWA launches
const CACHE_NAME = "0rb1t-v5";
const SHELL_ASSETS = [
  "/",
  "/index.html",
  "/manifest.json",
  "/icon.svg",
  "/terminal/",
  "/terminal/index.html",
  "/terminal/theme.js",
  "/terminal/dossiers.js",
  "/terminal/engine.js",
  "/terminal/physics.js",
  "/terminal/realsky_data.js",
  "/terminal/realsky.js",
  "/terminal/viewport3d.js",
  "/terminal/audio.js",
  "/terminal/account.js",
  "/terminal/companion.js",
  "/terminal/app.js",
];

self.addEventListener("install", event => {
  event.waitUntil(
    caches.open(CACHE_NAME).then(cache => cache.addAll(SHELL_ASSETS)).then(() => self.skipWaiting())
  );
});

self.addEventListener("activate", event => {
  event.waitUntil(
    caches.keys()
      .then(keys => Promise.all(keys.filter(k => k !== CACHE_NAME).map(k => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener("fetch", event => {
  const req = event.request;
  if (req.method !== "GET") return;
  const url = new URL(req.url);
  if (url.origin !== self.location.origin) return;
  if (url.pathname.startsWith("/api/") || url.pathname.startsWith("/v1/")) return;

  // Network-first with offline cache fallback so pushes to 0rb1t.mr-y.dev take effect immediately
  event.respondWith(
    fetch(req)
      .then(res => {
        if (res && res.ok) {
          const copy = res.clone();
          caches.open(CACHE_NAME).then(c => c.put(req, copy)).catch(() => {});
        }
        return res;
      })
      .catch(() => caches.match(req).then(hit => hit || caches.match("/terminal/index.html")))
  );
});
