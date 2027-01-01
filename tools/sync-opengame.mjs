#!/usr/bin/env node
// Syncs web/terminal/ (including 0rb1t-core.wasm and ES modules under src/) into standalone opengame_dist/.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const src = path.join(root, "web", "terminal");
const dst = path.join(root, "opengame_dist");

if (fs.existsSync(dst)) {
  const st = fs.lstatSync(dst);
  if (st.isDirectory()) fs.rmSync(dst, { recursive: true, force: true });
  else fs.unlinkSync(dst);
}
fs.mkdirSync(dst, { recursive: true });

function copyDir(fromDir, toDir) {
  fs.mkdirSync(toDir, { recursive: true });
  for (const entry of fs.readdirSync(fromDir, { withFileTypes: true })) {
    const srcPath = path.join(fromDir, entry.name);
    const dstPath = path.join(toDir, entry.name);
    if (entry.isDirectory()) {
      copyDir(srcPath, dstPath);
    } else if (entry.name.endsWith(".js") || entry.name.endsWith(".wasm") || entry.name.endsWith(".jpg") || entry.name.endsWith(".png") || entry.name.endsWith(".txt")) {
      fs.copyFileSync(srcPath, dstPath);
    }
  }
}

fs.copyFileSync(path.join(root, "web", "icon.svg"), path.join(dst, "icon.svg"));
copyDir(src, dst);

// OpenGame standalone builds run purely on local browser storage with no account/password UI.
fs.writeFileSync(
  path.join(dst, "src", "account.js"),
  [
    "// 0RB1T Standalone Build — local browser storage only (no account UI or network auth).",
    "export function createAccountClient() {",
    "  return {",
    "    getSession: () => null,",
    "    onLocalSave() {},",
    "    openModal() {},",
    "    closeModal() {},",
    "    hasActiveModal: () => false,",
    "    async refreshOnBoot() {},",
    "  };",
    "}",
    "",
  ].join("\n"),
  "utf8"
);

// Strip the unreachable sign-in copy from ORBI's post-milestone advisor block in standalone builds.
const compPath = path.join(dst, "src", "companion.js");
let compJs = fs.readFileSync(compPath, "utf8");
const compRe = /\s*const signedIn = Boolean\(hooks\.isSignedIn\?\.\(\)\);\r?\n\s*const showSignIn = !window\.ORBIT_STANDALONE && !signedIn;\r?\n\s*return \{\r?\n\s*\.\.\.base,\r?\n\s*stepIdx: 5,\r?\n\s*mood: celebrating \? "celebrating" : "idle",\r?\n\s*title: `ADVISOR MODE · \$\{pr\.rank\}`,\r?\n\s*body: showSignIn[\s\S]*?cta: showSignIn \? "SIGN IN TO CLOUD SYNC ▸" : "OPEN ORBIT LAB ▸",\r?\n\s*guide: \(\) => \{\r?\n\s*if \(showSignIn\) hooks\.openAccountModal\?\.\(\);\r?\n\s*else hooks\.navigateTo\("lab"\);\r?\n\s*\},\r?\n\s*\};/;
if (!compRe.test(compJs)) {
  throw new Error("sync-opengame.mjs: could not strip standalone sign-in block from src/companion.js");
}
compJs = compJs.replace(
  compRe,
  [
    "",
    "    return {",
    "      ...base,",
    "      stepIdx: 5,",
    "      mood: celebrating ? \"celebrating\" : \"idle\",",
    "      title: `ADVISOR MODE · ${pr.rank}`,",
    "      body: `All 5 milestones complete! Net passive cashflow <b>${cf.netDaily >= 0 ? \"+\" : \"\"}${fmtMoney(cf.netDaily)}/d</b>. Send probes beyond Luna to unlock deep-space ops, or tuck me away anytime.`,",
    "      cta: \"OPEN ORBIT LAB ▸\",",
    "      guide: () => {",
    "        hooks.navigateTo(\"lab\");",
    "      },",
    "    };",
  ].join("\n")
);
fs.writeFileSync(compPath, compJs, "utf8");

let html = fs.readFileSync(path.join(src, "index.html"), "utf8");
html = html.replace(/\s*<link rel="manifest" href="\.\.\/manifest\.json">\r?\n?/g, "\n");
html = html.replace(/href="\.\.\/icon\.svg"/g, 'href="./icon.svg"');
html = html.replace(/<script src="\.\/theme\.js"><\/script>/, '<script>window.ORBIT_STANDALONE = true;</script>\n  <script src="./theme.js"></script>');
html = html.replace(/\s*<button class="meta-btn" id="btn-sky-mode"[^>]*>[\s\S]*?<\/button>\r?\n?/g, "\n");
html = html.replace(/\s*<button class="btn sm" id="btn-clock-policy"[^>]*>[\s\S]*?<\/button>\r?\n?/g, "\n");
html = html.replace(/\s*<button class="meta-btn" id="btn-account"[^>]*>[\s\S]*?<\/button>\r?\n?/g, "\n");
html = html.replace(/<a class="brand" href="\.\.\/"[^>]*>/g, '<div class="brand">');
html = html.replace(/(<span class="brand-name">0RB1T<\/span>\s*)<\/a>/g, "$1</div>");
html = html.replace(/\s*<span class="hide-xs"><span class="sep">·<\/span><a href="\.\.\/">0RB1T\.MR-Y\.DEV<\/a><\/span>\r?\n?/g, "\n");
html = html.replace(/\s*<script>\s*if \("serviceWorker" in navigator\)[\s\S]*?<\/script>/g, "");

fs.writeFileSync(path.join(dst, "index.html"), html, "utf8");

let count = 0;
(function walk(dir) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    if (e.isDirectory()) walk(path.join(dir, e.name));
    else count++;
  }
})(dst);
console.log(`Synced opengame_dist (${count} files including 0rb1t-core.wasm + src/ ES modules).`);
