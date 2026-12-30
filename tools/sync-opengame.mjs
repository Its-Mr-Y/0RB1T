#!/usr/bin/env node
// Syncs web/terminal/ into standalone opengame_dist/ for OpenGame deployment (zero parent links or SW).
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const src = path.join(root, "web", "terminal");
const dst = path.join(root, "opengame_dist");

if (fs.existsSync(dst)) {
  const st = fs.lstatSync(dst);
  if (st.isDirectory()) {
    fs.rmSync(dst, { recursive: true, force: true });
  } else {
    fs.unlinkSync(dst);
  }
}
fs.mkdirSync(dst, { recursive: true });

fs.copyFileSync(path.join(root, "web", "icon.svg"), path.join(dst, "icon.svg"));
for (const entry of fs.readdirSync(src)) {
  if (entry.endsWith(".js") && entry !== "account.js") {
    fs.copyFileSync(path.join(src, entry), path.join(dst, entry));
  }
}

let html = fs.readFileSync(path.join(src, "index.html"), "utf8");
html = html.replace(/\s*<link rel="manifest" href="\.\.\/manifest\.json">\r?\n?/g, "\n");
html = html.replace(/href="\.\.\/icon\.svg"/g, 'href="./icon.svg"');
html = html.replace(/<script src="\.\/theme\.js"><\/script>/, '<script>window.ORBIT_STANDALONE = true;</script>\n  <script src="./theme.js"></script>');
html = html.replace(/\s*<button class="meta-btn" id="btn-sky-mode"[^>]*>[\s\S]*?<\/button>\r?\n?/g, "\n");
html = html.replace(/\s*<button class="meta-btn" id="btn-account"[^>]*>[\s\S]*?<\/button>\r?\n?/g, "\n");
html = html.replace(/\s*<script src="\.\/account\.js"><\/script>\r?\n?/g, "\n");
html = html.replace(/<a class="brand" href="\.\.\/"[^>]*>/g, '<div class="brand">');
html = html.replace(/(<span class="brand-name">0RB1T<\/span>\s*)<\/a>/g, "$1</div>");
html = html.replace(/\s*<span class="hide-xs"><span class="sep">·<\/span><a href="\.\.\/">0RB1T\.MR-Y\.DEV<\/a><\/span>\r?\n?/g, "\n");
html = html.replace(/\s*<script>\s*if \("serviceWorker" in navigator\)[\s\S]*?<\/script>/g, "");

fs.writeFileSync(path.join(dst, "index.html"), html, "utf8");

const files = fs.readdirSync(dst).sort();
console.log(`Synced opengame_dist (${files.length} files): ${files.join(", ")}`);
