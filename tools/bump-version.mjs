#!/usr/bin/env node
// Bumps 0RB1T monotonic integer version: v1 -> v2 -> v3 ... ad infinitum.
// Usage: node tools/bump-version.mjs [targetNumber]
import fs from "node:fs";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const verFile = path.join(root, "VERSION");
const curRaw = fs.existsSync(verFile) ? fs.readFileSync(verFile, "utf8").trim() : "v1";
const curNum = parseInt(curRaw.replace(/^v/i, ""), 10) || 1;
const targetArg = process.argv[2];
const argTo = targetArg ? parseInt(targetArg.replace(/^v/i, ""), 10) : 0;
if (targetArg && (!/^v?\d+$/i.test(targetArg) || !Number.isInteger(argTo) || argTo <= curNum)) {
  console.error(`Target version must be an integer greater than the current version (${curNum}).`);
  process.exit(1);
}
const nextNum = targetArg ? argTo : curNum + 1;
const curTag = `v${curNum}`;
const nextTag = `v${nextNum}`;

fs.writeFileSync(verFile, `${nextTag}\n`, "utf8");

const odinVer = `package sim

// 0RB1T monotonic integer version system: v1 -> v2 -> v3 ... ad infinitum.
ORBIT_VERSION     :: "${nextTag}"
ORBIT_VERSION_NUM :: ${nextNum}
`;
fs.writeFileSync(path.join(root, "src", "sim", "version.odin"), odinVer, "utf8");

const replacements = [
  ["README.md", /# 0RB1T `v\d+`/g, `# 0RB1T \`${nextTag}\``],
  ["web/sw.js", /const CACHE_NAME = "0rb1t-v\d+";/g, `const CACHE_NAME = "0rb1t-${nextTag}";`],
  ["web/index.html", /OPERATIONS · v\d+/g, `OPERATIONS · ${nextTag}`],
  ["web/index.html", /RELEASE v\d+/g, `RELEASE ${nextTag}`],
  ["web/index.html", /0RB1T <code>v\d+<\/code>/g, `0RB1T <code>${nextTag}</code>`],
  ["web/index.html", /0RB1T-v\d+\.apk/g, `0RB1T-${nextTag}.apk`],
  ["web/index.html", /ANDROID APK \(v\d+\)/gi, m => m[0] === "A" && m[1] === "N" ? `ANDROID APK (${nextTag})` : `Android APK (${nextTag})`],
  ["web/index.html", /og-card\.jpg\?v=\d+/g, `og-card.jpg?v=${nextNum}`],
  ["web/terminal/index.html", /0RB1T v\d+/g, `0RB1T ${nextTag}`],
  ["web/terminal/index.html", /id="ver-pill">v\d+</g, `id="ver-pill">${nextTag}<`],
  ["web/terminal/index.html", /RELEASE v\d+/g, `RELEASE ${nextTag}`],
  ["web/terminal/index.html", /og-card\.jpg\?v=\d+/g, `og-card.jpg?v=${nextNum}`]
];

for (const [rel, rx, rep] of replacements) {
  const full = path.join(root, rel);
  if (fs.existsSync(full)) {
    const before = fs.readFileSync(full, "utf8");
    const after = before.replace(rx, rep);
    fs.writeFileSync(full, after, "utf8");
  }
}

execFileSync(process.execPath, [path.join(root, "tools", "sync-opengame.mjs")], { stdio: "inherit" });
console.log(`Bumped 0RB1T: ${curTag} -> ${nextTag} (Android versionCode -> ${1000 + nextNum})`);
