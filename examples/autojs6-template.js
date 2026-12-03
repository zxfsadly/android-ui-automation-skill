/**
 * AutoJs6 脚本模板（手机端执行）
 *
 * 适用: 纯逻辑、文件操作、Toast、设备信息、剪贴板/文本输入、需要 AutoJs6 API 的场景。
 * 不适用: 微信/支付宝小程序里的点按 —— 合成手势会被过滤，见 docs/pitfalls.md #1。
 *         那种场景请用 scripts/adb-ui.ps1 在 PC 端驱动。
 *
 * 部署: adb push 到 AutoJs6 工作目录（默认 /sdcard/Scripts），
 *       或用 MCP: pwsh -File .\scripts\mcp-client.ps1 -Tool script_run_file -ToolArgs '{"path":"xxx.js"}'
 */

var CFG = {
    DETECT_TIMEOUT_MS: 10 * 60 * 1000,   // 等入口出现的最长时间
    POLL_INTERVAL_MS: 700
};

function log(m) { console.log("[APP] " + m); }
function say(m) { log(m); try { toast(m); } catch (e) {} }

/* ---------- 读屏工具 ---------- */

// text 与 desc 都取，小程序/WebView 常把文案放在 desc 里
function txt(n) {
    try {
        var t = n.text(); if (t) return t;
        var d = n.desc(); if (d) return d;
    } catch (e) {}
    return "";
}

function nodeKey(n) {
    try {
        var b = n.bounds();
        return b.left + "," + b.top + "," + b.right + "," + b.bottom + "|" + txt(n);
    } catch (e) {
        return "";
    }
}

// 注意: textMatches / descMatches 是整串匹配，正则两端记得补 .*
function findNodes(re) {
    var out = [];
    var seen = {};
    function pushList(list) {
        for (var i = 0; list && i < list.length; i++) {
            var k = nodeKey(list[i]);
            if (k && seen[k]) continue;
            if (k) seen[k] = true;
            out.push(list[i]);
        }
    }
    try { pushList(textMatches(re).find()); } catch (e) {}
    try { pushList(descMatches(re).find()); } catch (e) {}
    return out;
}

function exists(re) { return findNodes(re).length > 0; }

function screenTexts(limit) {
    var out = [];
    try {
        var ns = classNameMatches(/.*/).find();
        for (var i = 0; i < ns.length && out.length < (limit || 60); i++) {
            var t = txt(ns[i]); if (t) out.push(t);
        }
    } catch (e) {}
    return out;
}

function dump(tag) { log(tag + " → " + screenTexts(60).join(" | ")); }

/* ---------- 入口等待 ---------- */

function waitForEntry() {
    say("等待目标界面…");
    var t0 = Date.now(), last = "";
    while (Date.now() - t0 < CFG.DETECT_TIMEOUT_MS) {
        var p = "";
        try { p = currentPackage(); } catch (e) {}
        if (p !== last) { log("前台: " + p); last = p; }
        // TODO: 换成该界面独有的锚点文案
        if (exists(/^你的锚点文案$/)) { say("★ 已就绪"); return true; }
        sleep(CFG.POLL_INTERVAL_MS);
    }
    return false;
}

/* ---------- 主流程 ---------- */

function main() {
    log("等待无障碍服务就绪…");
    auto.waitFor();

    try {
        try { device.keepScreenOn(30 * 60 * 1000); } catch (e) {}

        if (!waitForEntry()) {
            log("等待入口超时，退出");
            return;
        }

        // TODO: 你的业务步骤。每一步都要校验下一步特征，失败就 dump 现场。
        dump("当前界面");

        // 示例: 取一个数值并回传（配合 script_run 的返回值看控制台）
        log("完成");
    } finally {
        try { device.cancelKeepingAwake(); } catch (e) {}
    }
}

main();
