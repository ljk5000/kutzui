// Offline performance & allocation benchmark for KutzUI using Fengari (zero extra deps).
// Instruments Fengari's table, closure, and string allocators + high-res wall time.
// Usage: node tools/bench.js KutzUI
const fs = require("fs");
const path = require("path");

// Monkey-patch Fengari internals BEFORE requiring fengari (and in dependency order!)
// lstring has no internal deps -> patch first so lobject/lvm/lstrlib capture our wrappers.
const lstring = require("fengari/src/lstring.js");

let paused = true;
let allocTables = 0;
let allocClosures = 0;
let allocStrings = 0;
let elapsedNs = 0n;
let resumeNs = 0n;

const origBless = lstring.luaS_bless;
lstring.luaS_bless = function (L, str) {
    if (!paused) allocStrings++;
    return origBless(L, str);
};

const origNewStr = lstring.luaS_new;
lstring.luaS_new = function (L, str) {
    if (!paused) allocStrings++;
    return origNewStr(L, str);
};

const origNewLit = lstring.luaS_newliteral;
lstring.luaS_newliteral = function (L, str) {
    if (!paused) allocStrings++;
    return origNewLit(L, str);
};

const { lua, lauxlib, lualib, to_luastring, to_jsstring } = require("fengari");

// lvm.js accesses lobject.LClosure and ltable.luaH_new through the module objects,
// so patching them after fengari loads avoids circular-require issues.
const lobject = require("fengari/src/lobject.js");
const OrigLClosure = lobject.LClosure;
lobject.LClosure = class CountedLClosure extends OrigLClosure {
    constructor(L, n) {
        if (!paused) allocClosures++;
        super(L, n);
    }
};

const ltable = require("fengari/src/ltable.js");
const origNewTable = ltable.luaH_new;
ltable.luaH_new = function (L) {
    if (!paused) allocTables++;
    return origNewTable(L);
};

const dir = process.argv[2] || path.join(__dirname, "..", "KutzUI");
const toc = fs.readFileSync(path.join(dir, "KutzUI.toc"), "utf8")
    .split(/\r?\n/)
    .filter(l => /\.lua$/.test(l.trim()))
    .map(l => l.trim());

let filesLua = "local FILES = {\n";
for (const f of toc) {
    filesLua += `  { name = ${JSON.stringify(f)}, src = [=====[${fs.readFileSync(path.join(dir, f), "utf8")}]=====] },\n`;
}
filesLua += "}\n";

filesLua += "local MONITOR_FILES = {\n";
const monDir = path.join(dir, "..", "KutzUI_Monitor");
if (fs.existsSync(path.join(monDir, "KutzUI_Monitor.toc"))) {
    const monToc = fs.readFileSync(path.join(monDir, "KutzUI_Monitor.toc"), "utf8")
        .split(/\r?\n/)
        .map(s => s.trim())
        .filter(s => s.endsWith(".lua"));
    for (const f of monToc) {
        filesLua += `  { name = ${JSON.stringify("KutzUI_Monitor/" + f)}, src = [=====[${fs.readFileSync(path.join(monDir, f), "utf8")}]=====] },\n`;
    }
}
filesLua += "}\n";

const driver = fs.readFileSync(path.join(__dirname, "bench_driver.lua"), "utf8");

const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);

lua.lua_register(L, to_luastring("__bench_reset"), function () {
    allocTables = 0;
    allocClosures = 0;
    allocStrings = 0;
    elapsedNs = 0n;
    resumeNs = paused ? 0n : process.hrtime.bigint();
    return 0;
});

lua.lua_register(L, to_luastring("__bench_pause"), function (state) {
    const wantPause = lua.lua_toboolean(state, 1) ? true : false;
    if (wantPause && !paused) {
        elapsedNs += process.hrtime.bigint() - resumeNs;
        paused = true;
    } else if (!wantPause && paused) {
        resumeNs = process.hrtime.bigint();
        paused = false;
    }
    return 0;
});

lua.lua_register(L, to_luastring("__bench_read"), function (state) {
    let totalNs = elapsedNs;
    if (!paused) totalNs += process.hrtime.bigint() - resumeNs;
    lua.lua_pushinteger(state, allocTables);
    lua.lua_pushinteger(state, allocClosures);
    lua.lua_pushinteger(state, allocStrings);
    lua.lua_pushnumber(state, Number(totalNs) / 1e6);
    return 4;
});

const status = lauxlib.luaL_dostring(L, to_luastring(filesLua + driver));
if (status !== 0) {
    console.error("BENCH ERROR:", to_jsstring(lua.lua_tostring(L, -1)));
    process.exit(1);
}
