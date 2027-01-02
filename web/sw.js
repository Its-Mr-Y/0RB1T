// 0RB1T (0RB1T.MR-Y.DEV) -- Network-first Service Worker for offline-ready PWA launches
const CACHE_NAME = "0rb1t-v10";
const SHELL_ASSETS = [
  "/",
  "/index.html",
  "/manifest.json",
  "/icon.svg",
  "/terminal/",
  "/terminal/index.html",
  "/terminal/0rb1t-core.wasm",
  "/terminal/theme.js",
  "/terminal/audio.js",
  "/terminal/app.js",
  "/terminal/src/wasm_core.js",
  "/terminal/src/format.js",
  "/terminal/src/viewport3d.js",
  "/terminal/src/planets3d.js",
  "/terminal/src/profanity.js",
  "/terminal/src/companion.js",
  "/terminal/src/account.js",
  "/terminal/src/shared_sky.js",
  "/terminal/src/modals.js",
  "/terminal/assets/planets/earth_day.jpg",
  "/terminal/assets/planets/earth_night.jpg",
  "/terminal/assets/planets/earth_clouds.jpg",
  "/terminal/assets/planets/moon.jpg",
  "/terminal/assets/planets/mars.jpg",
  "/terminal/assets/planets/mercury.jpg",
  "/terminal/assets/planets/venus.jpg",
  "/terminal/assets/planets/jupiter.jpg",
  "/terminal/assets/planets/saturn.jpg",
  "/terminal/assets/planets/uranus.jpg",
  "/terminal/assets/planets/neptune.jpg",
  "/terminal/assets/planets/sun.jpg",
  "/terminal/assets/planets/ceres.jpg",
  "/terminal/src/views/track.js",
  "/terminal/src/views/lab.js",
  "/terminal/src/views/catlog.js",
  "/terminal/src/views/flight.js",
  "/terminal/src/views/traject.js",
  "/terminal/src/views/spectra.js",
  "/terminal/src/views/launch.js",
  "/terminal/src/views/network.js",
  "/terminal/src/views/agency.js",
  "/terminal/src/views/archive.js",
  "/terminal/src/views/mission_ctrl.js",
];

self.addEventListener("install", event => {
  event.waitUntil(
    caches.open(CACHE_NAME).then(cache => cache.addAll(SHELL_ASSETS)).then(() => self.skipWaiting())
  );
});

self.addEventListener("activate", event => {
  event.waitUntil(
    caches.keys()
      .then(keys => Promise.all(keys.filter(k => k.startsWith("0rb1t-") && k !== CACHE_NAME).map(k => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener("fetch", event => {
  const req = event.request;
  if (req.method !== "GET") return;
  const url = new URL(req.url);
  if (url.origin !== self.location.origin) return;
  if (url.pathname.startsWith("/api/") || url.pathname.startsWith("/v1/")) return;

  const navigation = req.mode === "navigate";
  event.respondWith((async () => {
    try {
      const res = await fetch(req);
      if (res && res.ok && res.status === 200) {
        const copy = res.clone();
        event.waitUntil(caches.open(CACHE_NAME).then(cache => cache.put(req, copy)).catch(() => {}));
        return res;
      }
      const fallback = await caches.match(req);
      if (fallback) return fallback;
      if (navigation) return (await caches.match("/terminal/index.html")) || res;
      return res;
    } catch (_) {
      const fallback = await caches.match(req);
      if (fallback) return fallback;
      return (await caches.match("/terminal/index.html")) || Response.error();
    }
  })());
});
