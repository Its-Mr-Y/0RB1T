// Only in trial builds (COUNTER=1 tools/app-local.sh): frames per second, slowest frame, and screen rate.
(function () {
  const count = document.createElement("div");
  count.style.cssText =
    "position:fixed;left:50%;top:6px;transform:translateX(-50%);z-index:99;padding:2px 8px;font:11px monospace;white-space:pre;color:#88b594;background:rgba(10,12,13,0.85);border:1px solid #4b5054;pointer-events:none";
  document.body.appendChild(count);
  const phone = (/Android [\d.]+/.exec(navigator.userAgent)?.[0] || "Android") +
    ", WebView " + (/Chrome\/(\d+)/.exec(navigator.userAgent)?.[1] || "?");
  let since = performance.now(), last = since, frames = 0, slow = 0;
  requestAnimationFrame(function each(t) {
    frames++;
    slow = Math.max(slow, t - last);
    last = t;
    if (t - since >= 1000) {
      const c = document.getElementById("track-canvas");
      const dim = c ? `${c.width}x${c.height}` : `${innerWidth}x${innerHeight}`;
      count.textContent = `${Math.round(frames * 1000 / (t - since))} fps  slowest ${slow.toFixed(0)} ms  ${dim}  screen ${Phone.speed()}\n${phone}`;
      since = t; frames = 0; slow = 0;
    }
    requestAnimationFrame(each);
  });
})();
