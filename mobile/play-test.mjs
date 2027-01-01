// Drives the installed 0RB1T test app on a simulated folding phone: node mobile/play-test.mjs OUT "steps".
// Env: ADB (path to adb), PKG (default dev.mry.orbit.test), PORT (default 9334).
// Steps: wait S, tap FX,FY (0..1), text T, key NAME, fold closed|half|open, size WxH|reset, js CODE, shot NAME
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

const [out, script] = process.argv.slice(2);
if (!out || !script) {
  console.error('usage: node mobile/play-test.mjs OUT "steps"');
  process.exit(1);
}
const pkg = process.env.PKG || "dev.mry.orbit.test";
const port = process.env.PORT || "9334";
const adb = (...a) => execFileSync(process.env.ADB || "adb", a, { maxBuffer: 1 << 26 });
const sh = (...a) => adb("shell", ...a).toString();
const sleep = s => new Promise(r => setTimeout(r, s * 1000));
fs.mkdirSync(out, { recursive: true });

const pid = sh("pidof", pkg).trim().split(/\s+/)[0];
if (!pid) throw new Error("app not running: " + pkg);
const door = "webview_devtools_remote_" + pid;
adb("forward", `tcp:${port}`, "localabstract:" + door);

const pages = await (await fetch(`http://127.0.0.1:${port}/json`)).json();
const page = pages.find(t => t.type === "page" && t.url.startsWith("https://app.0rb1t.mr-y.dev"));
if (!page) throw new Error("no 0RB1T WebView page found: " + JSON.stringify(pages));

const ws = new WebSocket(page.webSocketDebuggerUrl);
await new Promise((r, no) => { ws.onopen = r; ws.onerror = no; });

let id = 0;
let pageErrors = 0;
const waiting = new Map();
const states = sh("cmd", "device_state", "print-states");
ws.onmessage = e => {
  const m = JSON.parse(e.data);
  if (m.id) waiting.get(m.id)?.(m.result);
  else if (m.method === "Runtime.exceptionThrown") {
    pageErrors++;
    console.log("PAGE ERROR", m.params.exceptionDetails.exception?.description || JSON.stringify(m.params));
  }
};
const js = expression =>
  new Promise(r => {
    waiting.set(++id, r);
    ws.send(JSON.stringify({ id, method: "Runtime.evaluate", params: { expression, awaitPromise: true, returnByValue: true } }));
  }).then(r => r?.result?.value);

ws.send(JSON.stringify({ id: ++id, method: "Runtime.enable" }));
waiting.set(id, () => {});

for (const step of script.split(";").map(s => s.trim()).filter(Boolean)) {
  const [cmd, ...rest] = step.split(" "), arg = rest.join(" ");
  if (cmd === "wait") await sleep(+arg);
  else if (cmd === "text") sh("input", "text", arg);
  else if (cmd === "key") sh("input", "keyevent", arg);
  else if (cmd === "tap") {
    const [w, h] = await js("[innerWidth*devicePixelRatio, innerHeight*devicePixelRatio]");
    const [x, y] = arg.split(",").map(Number);
    sh("input", "tap", String(Math.round(x * w)), String(Math.round(y * h)));
  } else if (cmd === "fold") {
    const n = { closed: "CLOSED", half: "HALF_OPENED", open: "OPENED" }[arg];
    const m = new RegExp(`identifier=(\\d+), name='${n}'`).exec(states);
    if (!m) throw new Error("fold state not found: " + arg);
    sh("cmd", "device_state", "state", m[1]);
    await sleep(2);
    sh("input", "keyevent", "WAKEUP");
    sh("wm", "dismiss-keyguard");
    await sleep(2);
  } else if (cmd === "size") {
    sh("wm", "size", arg);
    await sleep(2);
  } else if (cmd === "js") {
    console.log("js", JSON.stringify(await js(arg)));
  } else if (cmd === "shot") {
    fs.writeFileSync(path.join(out, arg + ".png"), adb("exec-out", "screencap", "-p"));
    console.log(
      arg,
      JSON.stringify(
        await js(`({
          app: (location.hash || "#track").slice(1),
          commit: window.Phone ? Phone.commit().slice(0, 7) : "",
          ver: window.Phone ? Phone.version() : "",
          w: innerWidth, h: innerHeight, dpr: devicePixelRatio,
          meta: document.getElementById("meta-stats")?.textContent || "",
          v6Selectors: { handoverModal: !!document.querySelector("#handover-modal"), exitFocus: !!document.querySelector("#vp-exit-focus") },
          time: document.getElementById("tape-time")?.textContent || "",
          canvas: (() => { const c = document.getElementById("track-canvas"); return c ? [c.width, c.height] : null; })()
        })`)
      )
    );
  } else {
    throw new Error("unknown step " + cmd);
  }
}

ws.close();
if (pageErrors > 0) process.exit(2);
