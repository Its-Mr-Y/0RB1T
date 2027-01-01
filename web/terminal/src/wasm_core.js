// 0RB1T v6 — Zero-Dependency Odin WebAssembly Core Bridge
// Single authoritative physics & agency engine (`0rb1t-core.wasm`) with
// zero-copy Float64Array linear-memory frame buffers for 60 FPS rendering.

const encoder = new TextEncoder();
let encodeScratch = new Uint8Array(1024);
const decoder = new TextDecoder();

export const AU_KM  = 149_597_870.7;
export const C_KM_S = 299_792.458;
export const DAY_S  = 86_400;

export const BODY_ORDER = [
  "Sun", "Mercury", "Venus", "Earth", "Moon", "Mars", "Phobos", "Deimos",
  "Ceres", "Jupiter", "Io", "Europa", "Ganymede", "Callisto",
  "Saturn", "Titan", "Enceladus", "Uranus", "Neptune",
];

export const BODY_INDEX = Object.fromEntries(BODY_ORDER.map((k, i) => [k, i]));

export class OrbitCore {
  constructor(instance) {
    this.inst = instance;
    this.exp = instance.exports;
    this.mem = this.exp.memory;
    this._bodies = null;
    this._dossiers = null;
    this._realskyCatalog = null;
    this._snapshot = null;
    this._snapshotRev = -1;
    this._objById = new Map();
    this._realById = new Map();
    this._realCatalogKey = "";
    this._frameCache = null;
    this._frameViews = null;
  }

  static async load(wasmUrl = "./0rb1t-core.wasm") {
    let memRef = null;
    const imports = {
      odin_env: {
        write: (_fd, ptr, len) => {
          if (!memRef || !len) return;
          const msg = decoder.decode(new Uint8Array(memRef.buffer, Number(ptr), Number(len)));
          if (msg.trim()) console.warn("[0rb1t-wasm]", msg.trim());
        },
        trap: () => { throw new Error("0RB1T WASM runtime trap"); },
        abort: () => { throw new Error("0RB1T WASM runtime abort"); },
        time_now: () => BigInt(Date.now()),
        tick_now: () => (globalThis.performance?.now ? performance.now() : Date.now()),
        time_sleep: () => {},
        sqrt: Math.sqrt,
        sin: Math.sin,
        cos: Math.cos,
        pow: Math.pow,
        fmuladd: (a, b, c) => a * b + c,
        ln: Math.log,
        exp: Math.exp,
        rand_bytes: (ptr, len) => {
          if (!memRef || !len) return;
          const view = new Uint8Array(memRef.buffer, Number(ptr), Number(len));
          if (globalThis.crypto?.getRandomValues) {
            globalThis.crypto.getRandomValues(view);
          } else {
            for (let i = 0; i < view.length; i++) view[i] = (Math.random() * 256) | 0;
          }
        },
      },
    };

    let instantiated;
    if (typeof WebAssembly.instantiateStreaming === "function") {
      try {
        instantiated = await WebAssembly.instantiateStreaming(fetch(wasmUrl), imports);
      } catch (_) {
        const res = await fetch(wasmUrl);
        if (!res.ok) throw new Error(`Failed to fetch ${wasmUrl} (${res.status})`);
        instantiated = await WebAssembly.instantiate(await res.arrayBuffer(), imports);
      }
    } else {
      const res = await fetch(wasmUrl);
      if (!res.ok) throw new Error(`Failed to fetch ${wasmUrl} (${res.status})`);
      instantiated = await WebAssembly.instantiate(await res.arrayBuffer(), imports);
    }

    const inst = instantiated.instance;
    memRef = inst.exports.memory;
    if (typeof inst.exports._start === "function") {
      inst.exports._start();
    }
    return new OrbitCore(inst);
  }

  init(seed = 2026, warmupDays = 7, nowUnixS = Math.floor(Date.now() / 1000)) {
    const count = this.exp.wasm_init(BigInt(seed), warmupDays | 0, BigInt(Math.floor(nowUnixS)));
    this._snapshotRev = -1;
    this._realskyCatalog = null;
    this.refreshSnapshot(true);
    return count;
  }

  dispatch(payload) {
    const jsonStr = typeof payload === "string" ? payload : JSON.stringify(payload);
    let capacity = Math.max(encodeScratch.length, 1);
    let encoded;
    while (true) {
      if (encodeScratch.length < capacity) encodeScratch = new Uint8Array(capacity);
      encoded = encoder.encodeInto(jsonStr, encodeScratch);
      if (encoded.read === jsonStr.length) break;
      capacity *= 2;
    }
    const byteLength = encoded.written;
    const inPtr = this.exp.wasm_in_buf_ptr(byteLength);
    const target = new Uint8Array(this.mem.buffer, inPtr, byteLength);
    const written = encoder.encodeInto(jsonStr, target);
    if (written.read !== jsonStr.length || written.written !== byteLength) throw new Error("WASM input UTF-8 encoding was truncated");
    const outLen = this.exp.wasm_dispatch(byteLength);
    const outPtr = this.exp.wasm_out_buf_ptr();
    const outStr = decoder.decode(new Uint8Array(this.mem.buffer, outPtr, outLen));
    return JSON.parse(outStr);
  }

  get stateRev() {
    return this.exp.wasm_state_rev();
  }

  getBodies() {
    if (!this._bodies) this._bodies = this.dispatch({ cmd: "get_bodies" });
    return this._bodies;
  }

  getDossiers() {
    if (!this._dossiers) this._dossiers = this.dispatch({ cmd: "get_dossiers" });
    return this._dossiers;
  }

  getRealSkyCatalog(force = false) {
    if (force || !this._realskyCatalog) {
      const catalog = this.dispatch({ cmd: "get_realsky_catalog" });
      const key = JSON.stringify(catalog.objects || []);
      if (key !== this._realCatalogKey) {
        this._realById = new Map();
        for (const o of (catalog.objects || [])) this._realById.set(o.id, o);
        this._realCatalogKey = key;
      }
      this._realskyCatalog = catalog;
    }
    return this._realskyCatalog;
  }

  getRealSkyById(id) {
    if (!this._realskyCatalog) this.getRealSkyCatalog();
    return this._realById.get(id) || null;
  }

  refreshSnapshot(force = false) {
    const rev = this.stateRev;
    if (!force && this._snapshot && this._snapshotRev === rev) return this._snapshot;
    this._snapshot = this.dispatch({ cmd: "get_snapshot" });
    this._snapshotRev = this._snapshot.rev ?? rev;
    this._objById = new Map();
    for (const o of (this._snapshot.objects || [])) this._objById.set(o.id, o);
    return this._snapshot;
  }

  getSnapshot() {
    return this.refreshSnapshot(false);
  }

  // Lightweight 1 Hz clock sync when no ops, events, or cashflow mutated structural state.
  syncClock(nowS, rev) {
    if (this._snapshot) {
      this._snapshot.nowS = nowS;
      this._snapshot.rev = rev;
      this._snapshotRev = rev;
    }
  }

  getObjectById(id) {
    this.refreshSnapshot(false);
    return this._objById.get(id) || null;
  }

  // Hot 60 FPS zero-copy linear-memory views (single WASM call computes all 1,600+ bodies!)
  computeFrame(simNowS, utcNowS, includeRealSky = false) {
    const rev = this.stateRev;
    if (this._frameCache && this._frameCache.rev === rev && this._frameCache.simNowS === simNowS && this._frameCache.utcNowS === utcNowS && this._frameCache.includeRealSky === !!includeRealSky && this._frameCache.buffer === this.mem.buffer) return this._frameCache.frame;
    this.exp.wasm_compute_frame(simNowS, utcNowS, includeRealSky ? 1 : 0);
    const buf = this.mem.buffer;
    const objCount = this.exp.wasm_obj_count();
    const realCount = this.exp.wasm_real_count();
    const bodyPtr = this.exp.wasm_body_pos_ptr(), objPtr = this.exp.wasm_obj_pos_ptr(), realPtr = this.exp.wasm_real_pos_ptr();
    if (!this._frameViews || this._frameViews.buffer !== buf || this._frameViews.objCount !== objCount || this._frameViews.realCount !== realCount) {
      this._frameViews = { buffer: buf, objCount, realCount,
        bodyPos: new Float64Array(buf, bodyPtr, BODY_ORDER.length * 3),
        objPos: new Float64Array(buf, objPtr, objCount * 3),
        realPos: new Float64Array(buf, realPtr, realCount * 6) };
    }
    const frame = { bodyPos: this._frameViews.bodyPos, objPos: this._frameViews.objPos, realPos: this._frameViews.realPos, objCount, realCount };
    this._frameCache = { rev, simNowS, utcNowS, includeRealSky: !!includeRealSky, buffer: buf, frame };
    return frame;
  }

  sampleObjectOrbit(objIdx, nowS, samples = 96) {
    const count = this.exp.wasm_sample_object_orbit(objIdx | 0, nowS, samples | 0);
    if (count <= 0) return null;
    return new Float64Array(this.mem.buffer, this.exp.wasm_curve_pos_ptr(), count * 3);
  }

  sampleRealSkyOrbit(realIdx, simNowS, utcNowS, samples = 96) {
    const count = this.exp.wasm_sample_realsky_orbit(realIdx | 0, simNowS, utcNowS, samples | 0);
    if (count <= 0) return null;
    return new Float64Array(this.mem.buffer, this.exp.wasm_curve_pos_ptr(), count * 3);
  }

  sampleSearchArc(objIdx, nowS) {
    const count = this.exp.wasm_sample_search_arc(objIdx | 0, nowS);
    if (count <= 0) return null;
    return new Float64Array(this.mem.buffer, this.exp.wasm_curve_pos_ptr(), count * 3);
  }

  evalObjectOptics(objIdx, nowS) {
    if (!this.exp.wasm_eval_object_optics(objIdx | 0, nowS)) return null;
    const f = new Float64Array(this.mem.buffer, this.exp.wasm_aux_f64_ptr(), 16);
    return {
      objHelio:   [f[0], f[1], f[2]],
      linkTarget: [f[3], f[4], f[5]],
      relPos:     [f[6], f[7], f[8]],
      relVel:     [f[9], f[10], f[11]],
      inEclipse:  f[12] > 0.5,
      linkOk:     f[13] > 0.5,
      viaRelay:   f[14] > 0.5,
      ltS:        f[15],
    };
  }
}
