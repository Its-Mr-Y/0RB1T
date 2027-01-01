#!/usr/bin/env node
// ORB-098-3: zero-dependency ABI, module graph, and precache verification.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(fileURLToPath(new URL("..", import.meta.url)));
const web = path.join(root, "web");
const errors = [];
const check = (condition, message) => { if (!condition) throw new Error(message); };
const test = async (name, fn) => {
  try { await fn(); console.log(`PASS ${name}`); }
  catch (error) { errors.push(`${name}: ${error?.stack || error}`); console.error(`FAIL ${name}: ${error.message}`); }
};
const walk = dir => fs.readdirSync(dir, { withFileTypes: true }).flatMap(entry => {
  const file = path.join(dir, entry.name);
  return entry.isDirectory() ? walk(file) : [file];
});

await test("terminal ES module imports and exports", async () => {
  const files = walk(path.join(web, "terminal")).filter(file => file.endsWith(".js"));
  const exportsByFile = new Map();
  for (const file of files) {
    const source = fs.readFileSync(file, "utf8");
    const names = new Set();
    for (const match of source.matchAll(/\bexport\s+(?:async\s+)?(?:function|class|const|let|var)\s+([\w$]+)/g)) names.add(match[1]);
    for (const match of source.matchAll(/\bexport\s*\{([^}]+)\}(?:\s*from\s*["']([^"']+)["'])?/g)) {
      for (const item of match[1].split(",")) { const m = item.trim().match(/^(\w+)(?:\s+as\s+(\w+))?$/); if (m) names.add(m[2] || m[1]); }
    }
    exportsByFile.set(file, names);
    const { status, stderr } = await import("node:child_process").then(({ spawnSync }) => spawnSync(process.execPath, ["--check", file], { encoding: "utf8" }));
    check(status === 0, `${path.relative(root, file)} has invalid syntax: ${stderr}`);
  }
  for (const file of files) {
    const source = fs.readFileSync(file, "utf8");
    const specs = [...source.matchAll(/\b(?:import|export)\s+(?:[^"'\n]*?\s+from\s*)?["']([^"']+)["']/g)];
    for (const match of specs) {
      const spec = match[1];
      if (!spec.startsWith(".")) continue;
      const target = path.resolve(path.dirname(file), spec);
      check(fs.existsSync(target) && fs.statSync(target).isFile(), `${path.relative(root, file)} imports missing ${spec}`);
      const clause = match[0].replace(/^\s*(?:import|export)\s+/, "").split(/\s+from\s+["']/)[0].trim();
      if (clause.startsWith("{") && !clause.startsWith("{*")) {
        for (const item of clause.slice(1, clause.indexOf("}")).split(",")) {
          const imported = item.trim().split(/\s+as\s+/)[0];
          if (imported && imported !== "type") check(exportsByFile.get(target)?.has(imported), `${path.relative(root, file)} imports missing named export ${imported} from ${spec}`);
        }
      }
    }
  }
});

await test("service worker precache files exist", () => {
  const source = fs.readFileSync(path.join(web, "sw.js"), "utf8");
  const block = source.match(/const\s+SHELL_ASSETS\s*=\s*\[([\s\S]*?)\]/);
  check(block, "SHELL_ASSETS array not found");
  const assets = [...block[1].matchAll(/["']([^"']+)["']/g)].map(m => m[1]);
  check(assets.length > 0, "SHELL_ASSETS is empty");
  for (const asset of assets) {
    const target = path.resolve(web, `.${asset.startsWith("/") ? asset : `/${asset}`}`);
    check(target.startsWith(web + path.sep) || target === web, `precache path escapes web/: ${asset}`);
    check(fs.existsSync(target), `missing precache asset ${asset}`);
  }
});

await test("OrbitCore WASM ABI and behavior", async () => {
  const wasmPath = path.join(web, "terminal", "0rb1t-core.wasm");
  const bytes = fs.readFileSync(wasmPath);
  const nativeFetch = globalThis.fetch;
  globalThis.fetch = async input => String(input).includes("0rb1t-core.wasm")
    ? new Response(bytes, { status: 200, headers: { "content-type": "application/wasm" } })
    : nativeFetch(input);
  let core;
  try {
    const wrapperSource = fs.readFileSync(path.join(web, "terminal/src/wasm_core.js"), "utf8");
    const { OrbitCore } = await import(`data:text/javascript;base64,${Buffer.from(wrapperSource).toString("base64")}`);
    core = await OrbitCore.load("file:///0rb1t-core.wasm");
  } finally { globalThis.fetch = nativeFetch; }
  const required = ["memory", "wasm_init", "wasm_in_buf_ptr", "wasm_out_buf_ptr", "wasm_dispatch", "wasm_compute_frame", "wasm_state_rev", "wasm_body_pos_ptr", "wasm_obj_pos_ptr", "wasm_real_pos_ptr", "wasm_obj_count", "wasm_real_count", "wasm_sample_object_orbit", "wasm_sample_realsky_orbit", "wasm_sample_search_arc", "wasm_eval_object_optics"];
  for (const name of required) check(name in core.exp, `missing WASM export ${name}`);
  const nowS = Math.floor(Date.now() / 1000);
  const count = core.init(2026, 7, nowS);
  check(count >= 1500, `init seeded only ${count} objects`);
  // Exercise the raw length ABI with valid in-memory JSON for the oversized case.
  for (const length of [0, -1, 99_999_999]) {
    let result;
    try {
      if (length === 99_999_999) {
        const payload = new TextEncoder().encode('{}');
        const ptr = core.exp.wasm_in_buf_ptr(payload.length);
        new Uint8Array(core.mem.buffer, ptr, payload.length).set(payload);
        const outLen = core.exp.wasm_dispatch(length);
        check(Number.isInteger(outLen) && outLen >= 0, `invalid response length for ${length}`);
        result = JSON.parse(new TextDecoder().decode(new Uint8Array(core.mem.buffer, core.exp.wasm_out_buf_ptr(), outLen)));
      } else {
        const outLen = core.exp.wasm_dispatch(length);
        result = JSON.parse(new TextDecoder().decode(new Uint8Array(core.mem.buffer, core.exp.wasm_out_buf_ptr(), outLen)));
      }
    } catch (error) { throw new Error(`dispatch length ${length} trapped: ${error.message}`); }
    check(result?.ok === false, `dispatch length ${length} did not return {ok:false}`);
  }
  const unicode = core.dispatch({ cmd: "unknown_測試_🚀", note: "café 雪 🌌" });
  check(unicode?.ok === false, "non-ASCII UTF-8 dispatch did not return a clean error response");
  check(core.dispatch({ cmd: "queue_command", probeId: 1, kind: "NOT_A_COMMAND" }).ok === false, "unknown queue_command kind accepted");
  check(core.dispatch({ cmd: "import_save", schema: 99 }).ok === false, "unsupported save schema accepted");
  const saved = core.dispatch({ cmd: "export_save" });
  check(saved && typeof saved === "object", "export_save did not return a save object");
  check(core.dispatch({ cmd: "import_save", ...saved }).ok === true, "export/import save round-trip failed");
  const first = core.computeFrame(nowS, nowS, true);
  check(first.objCount >= 1500, `frame has ${first.objCount} objects`);
  check(first.realCount >= 60, `frame has ${first.realCount} real-sky targets`);
  check(core.computeFrame(nowS, nowS, true) === first, "unchanged timestamps did not return cached frame");
  const lab = core.dispatch({ cmd: "lab_simulate", parent: "Earth", altKm: 420, ecc: 0.001, incDeg: 51.6, massKg: 1200, areaM2: 18, powerSource: "Solar", powerW: 4200, batteryWh: 1200, radHardening: 0.35, heatShieldKg: 0, kp: 3, days: 30 });
  check(lab.ok === true && [lab.periodMin, lab.altLossKm, lab.batteryMinPct, lab.radTotalKrad].every(Number.isFinite), "lab_simulate returned invalid numeric values");
  const plan = core.dispatch({ cmd: "traject_plan", dest: "Mars", probeId: 0 });
  check(plan && [plan.dv1, plan.dv2, plan.totalDv, plan.tofS, plan.departS, plan.arriveS].every(Number.isFinite), "traject_plan returned invalid numbers or missing departS/arriveS");
  check(plan.arriveS > plan.departS, "trajectory arrival does not follow departure");

  // New-player zero-ship start + profanity filter parity + Spectral Assay labeling
  const snap = core.refreshSnapshot(true);
  check(snap.cashflow.probes === 0, `expected 0 starting probes, got ${snap.cashflow.probes}`);
  const { validateCraftDesignation } = await import(new URL("../web/terminal/src/profanity.js", import.meta.url));
  for (const okName of ["AURORA-1", "TITAN", "URANUS-ORB", "CASSINI-2", "SPICA", "ASSAY-1", "COCKPIT-1", "SEXTANT"]) {
    check(validateCraftDesignation(okName).ok, `JS profanity filter false-positived on ${okName}`);
  }
  for (const badName of ["", "A", "FUCK-1", "F.U.C.K", "F U C K", "SH1T-SAT", "A55H0LE", "B1TCH", "C O C K", "FUUUUCK"]) {
    check(!validateCraftDesignation(badName).ok, `JS profanity filter missed ${badName}`);
    const r = core.dispatch({ cmd: "deploy_blueprint", name: badName, bus: "MicroSat", prop: "HallIon", propKg: 200, powerSource: "Solar", launcher: "Small", targetBody: "Earth", instruments: "Optical,RelayDish" });
    check(r.ok === false, `WASM deploy_blueprint accepted invalid/profane name ${badName}`);
  }
  const okLaunch = core.dispatch({ cmd: "deploy_blueprint", name: "AURORA-1", bus: "MicroSat", prop: "HallIon", propKg: 200, powerSource: "Solar", launcher: "Small", targetBody: "Earth", instruments: ["Optical", "RelayDish"] });
  check(okLaunch.ok === true && okLaunch.objId > 0, `WASM deploy_blueprint failed on clean name: ${okLaunch.msg}`);
  const snapAfter = core.refreshSnapshot(true);
  const launched = core.getObjectById(okLaunch.objId);
  check(Boolean(launched) && launched.rel === true, "launched Relay Sat did not enable relay flag (instrument parsing bug)");
  check(snapAfter.cashflow.relays === 2 && snapAfter.cashflow.tollDaily === 44000, `expected 2 relays (+$44k/d tolls), got ${snapAfter.cashflow.relays} relays ($${snapAfter.cashflow.tollDaily}/d)`);
  const unid = snap.objects.find(o => o.alive && o.kind === "UNID" && o.parent === "Earth");
  check(Boolean(unid), "no Earth UNID found");
  const det = core.dispatch({ cmd: "get_object_detail", objId: unid.id });
  const surveyOp = (det.validOps || []).find(o => o.kind === "survey");
  check(Boolean(surveyOp) && surveyOp.title.includes("SPECTRAL ASSAY"), `expected SPECTRAL ASSAY title, got ${surveyOp?.title}`);

  // Strict 1:1 persistent real-time guard: manual warp/advance blocked; sync_realtime advances cleanly; no warp buttons in UI.
  check(snap.clockPolicy === "Multiplayer_Realtime", `expected Multiplayer_Realtime default, got ${snap.clockPolicy}`);
  check(core.dispatch({ cmd: "advance", dtS: 3600 }).ok === false, "manual advance warp must be blocked");
  core.dispatch({ cmd: "set_clock_policy", policy: "SOLO_SANDBOX" });
  check(core.dispatch({ cmd: "advance", dtS: 3600 }).ok === false, "set_clock_policy must not re-enable manual warp");
  const rtSync = core.dispatch({ cmd: "sync_realtime", nowS: nowS + 5 });
  check(rtSync.ok === true && rtSync.elapsedS === 5, `sync_realtime failed: ${JSON.stringify(rtSync)}`);
  const termHtml = fs.readFileSync(path.join(web, "terminal", "index.html"), "utf8");
  for (const forbidden of ['id="btn-next-op"', 'id="spd-60"', 'id="spd-1k"', 'id="spd-10k"', 'id="spd-0"', 'id="btn-step-90d"']) {
    check(!termHtml.includes(forbidden), `terminal/index.html still contains warp/skip control ${forbidden}`);
  }
});

if (errors.length) { console.error(`\n${errors.length} verification(s) failed.`); process.exitCode = 1; }
else console.log("\nAll WASM ABI checks passed.");
