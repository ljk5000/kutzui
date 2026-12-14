// Checks KutzKit.lua (the shared, copyable widget kit) stays standalone and in step with the icon atlas:
// - it reads nothing from KutzUI except the optional ns.StyleText / ns.SetIcon hooks (and publishes ns.Kit)
// - its fallback icon cells match tools/lucide/manifest.json (an addon that vendors it uses those cells)
// - KutzUI.toc loads it right after Common.lua and Icons.lua, and the switch masks it uses exist
// Usage: node check_kit.js <KutzUI dir>
const fs = require("fs");
const path = require("path");

const dir = process.argv[2];
if (!dir) { console.log("usage: node check_kit.js <KutzUI dir>"); process.exit(2); }
const problems = [];
const src = fs.readFileSync(path.join(dir, "KutzKit.lua"), "utf8");

const ALLOWED_NS = new Set(["Kit", "StyleText", "SetIcon"]);
for (const m of src.matchAll(/\bns\.([A-Za-z_][A-Za-z0-9_]*)/g)) {
  if (!ALLOWED_NS.has(m[1])) problems.push(`KutzKit.lua uses ns.${m[1]}: the kit must not depend on KutzUI internals`);
}
if (/\bKutzUIDB\b/.test(src)) problems.push("KutzKit.lua reads KutzUIDB: the kit must not depend on KutzUI settings");

const manifest = JSON.parse(fs.readFileSync(path.join(__dirname, "lucide", "manifest.json"), "utf8"));
if (manifest.columns !== 8) problems.push("KutzKit.lua assumes an 8-column atlas; manifest has " + manifest.columns);
const rows = 2 ** Math.ceil(Math.log2(Math.ceil(manifest.icons.length / manifest.columns)));
if (rows !== 8) problems.push("KutzKit.lua assumes 8 atlas rows; the manifest now makes " + rows);
const block = /local FALLBACK_ICONS = \{([\s\S]*?)\n\}/.exec(src);
if (!block) problems.push("KutzKit.lua: FALLBACK_ICONS table not found");
else {
  let count = 0;
  for (const m of block[1].matchAll(/\["([^"]+)"\]\s*=\s*(\d+)/g)) {
    count++;
    const name = (manifest.aliases && manifest.aliases[m[1]]) || m[1];
    const want = manifest.icons.indexOf(name);
    if (want < 0) problems.push(`KutzKit.lua fallback icon "${m[1]}" is not in the atlas`);
    else if (want !== Number(m[2])) problems.push(`KutzKit.lua fallback icon "${m[1]}" is cell ${m[2]}, the atlas has it at ${want}`);
  }
  if (count < 10) problems.push("KutzKit.lua: FALLBACK_ICONS looks empty");
}
for (const m of src.matchAll(/Kit\.Icon\([^,]+,\s*"([^"]+)"/g)) {
  if (!manifest.icons.includes(m[1]) && !(manifest.aliases && manifest.aliases[m[1]])) problems.push(`KutzKit.lua draws icon "${m[1]}", which is not in the atlas`);
}

const toc = fs.readFileSync(path.join(dir, "KutzUI.toc"), "utf8").split(/\r?\n/).map((l) => l.trim()).filter((l) => l.endsWith(".lua"));
const at = toc.indexOf("KutzKit.lua");
if (at < 0) problems.push("KutzUI.toc does not load KutzKit.lua");
else if (toc[at - 1] !== "Icons.lua" || toc.indexOf("Common.lua") > at) problems.push("KutzUI.toc must load KutzKit.lua right after Common.lua and Icons.lua");
for (const f of ["kutz_mask_pill_1.tga", "kutz_mask_pill_2.tga"]) {
  if (!fs.existsSync(path.join(dir, "Media", "Textures", f))) problems.push("missing switch mask Media/Textures/" + f);
}

if (problems.length) { for (const p of problems) console.log("FAIL " + p); process.exit(1); }
console.log("OK kit: standalone, icon cells match the atlas, loaded after Common.lua and Icons.lua");
