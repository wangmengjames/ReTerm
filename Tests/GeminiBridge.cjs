// Run with Node + playwright-core and its full Chromium build, on macOS.
// The fresh profile, host registration, app data and Swift executable are temporary.
const { chromium } = require("playwright-core");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const os = require("node:os");

const root = path.resolve(__dirname, "..");
const temp = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "reterm-bridge-")));
const profile = path.join(temp, "profile");
const bridge = path.join(root, "GeminiBridge");
const executable = path.join(temp, "GeminiNative");
const origin = "chrome-extension://laccofhfagccmbjikdaclmlnjhnhehag/";
const host = "io.github.reterm.gemini";
const url = "https://gemini.google.com/usage";
const snapshot = path.join(temp, "gemini-web.json");
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
const soon = new Date(Date.now() + 2 * 3600000);
const later = new Date(Date.now() + 3 * 86400000);
const clock = soon.getHours() + ":" + String(soon.getMinutes()).padStart(2, "0");
const weekly = (later.getMonth() + 1) + "月" + later.getDate() + "日 19:16";
const fixtures = [
    ["Usage windows", "Current usage\ninfo\n0% used\nResets at 8:16 pm\nWeekly limit\nResets on 24 Dec at 7:16 pm\n1% used", [100, 99]],
    ["用量窗口", "当前用量\n已使用 13%\n将于晚上 8:16 重置\n每周限额\n于 12 月 24 日下午 7:16 重置\n已用 22%", [87, 78]],
    ["使用量時段", "目前的使用量\n已使用 10％\n將於 " + clock + " 重設\n每週使用量上限\n已使用 100%\n" + weekly + " 重設", [90, 0]]
];

async function until(condition, message) {
    for (let i = 0; i < 120; ++i) {
        if (await condition()) return;
        await sleep(100);
    }
    throw Error(message);
}

async function test() {
    const sources = ["Usage.swift", "UsageCLI.swift", "Lang.swift", "GeminiWeb.swift"];
    execFileSync("swiftc", ["-swift-version", "5", "-o", executable,
        ...sources.map(f => path.join(root, "Sources", f)), path.join(__dirname, "GeminiNative.swift")]);
    const hosts = path.join(profile, "NativeMessagingHosts");
    fs.mkdirSync(hosts, { recursive: true });
    fs.writeFileSync(path.join(hosts, host + ".json"), JSON.stringify({
        name: host, description: "Offline Gemini fixture", type: "stdio", path: executable, allowed_origins: [origin]
    }));
    const key = path.join(temp, "key.pem"), cert = path.join(temp, "cert.pem");
    execFileSync("openssl", ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=gemini.google.com",
        "-days", "1", "-keyout", key, "-out", cert], { stdio: "ignore" });
    const crypto = require("node:crypto");
    const spki = crypto.createPublicKey(fs.readFileSync(cert)).export({ format: "der", type: "spki" });
    const fingerprint = crypto.createHash("sha256").update(spki).digest("base64");
    let fixture = fixtures[0], openings = 0;
    const server = require("node:https").createServer({ key: fs.readFileSync(key), cert: fs.readFileSync(cert) }, (req, res) => {
        if (req.url !== "/usage") { res.writeHead(404); return res.end(); }
        ++openings;
        const [name, text] = fixture;
        res.writeHead(200, { "Content-Type": "text/html;charset=utf-8", "Cache-Control": "no-store" });
        res.end('<meta charset="utf-8"><aside>99% used</aside><ul aria-label="' + name + '"><li>' +
                text.replaceAll("\n", "<br>") + "</li></ul>");
    });
    await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
    server.unref();
    // Playwright usually emulates foreground focus on every tab. That would
    // incorrectly trigger the extension's guard against closing user-owned tabs.
    const browserProcess = require("node:child_process").spawn(chromium.executablePath(), [
        "--headless=new", "--password-store=basic", "--use-mock-keychain", "--disable-component-extensions-with-background-pages", "--no-first-run", "--no-default-browser-check", "--user-data-dir=" + profile,
        "--remote-debugging-port=0", "--disable-extensions-except=" + bridge, "--load-extension=" + bridge,
        "--disable-background-networking", "--no-proxy-server", "--ignore-certificate-errors-spki-list=" + fingerprint,
        "--host-resolver-rules=MAP gemini.google.com 127.0.0.1:" + server.address().port + ",MAP * ~NOTFOUND",
        "about:blank"
    ], { env: { HOME: temp, CFFIXED_USER_HOME: temp, RETERM_HOME: temp, PATH: "/usr/bin:/bin" }, stdio: "ignore" });
    let browser;
    try {
        const portFile = path.join(profile, "DevToolsActivePort");
        await until(() => fs.existsSync(portFile), "Chromium startup");
        const port = Number(fs.readFileSync(portFile, "utf8").split("\n")[0]);
        browser = await chromium.connectOverCDP("http://127.0.0.1:" + port, { noDefaults: true });
        const context = browser.contexts()[0];
        const relevant = w => w.url() === origin + "worker.js";
        const worker = context.serviceWorkers().find(relevant) || await context.waitForEvent("serviceworker", { predicate: relevant, timeout: 6000 });
        assert.equal(worker.url(), origin + "worker.js");
        assert.deepEqual(await worker.evaluate(h => chrome.runtime.sendNativeMessage(h, {type:"invalid"}), host), { ok: false });
        const state = () => worker.evaluate(async () => (await chrome.storage.local.get("mode")).mode);
        await until(async () => await state() === "off", "Extension must start disabled");
        const manual = context.pages()[0];
        await manual.goto(url, { timeout: 5000 });
        await manual.waitForTimeout(200);
        assert(!fs.existsSync(snapshot));
        for (const sample of fixtures) {
            fixture = sample;
            if (fs.existsSync(snapshot)) fs.unlinkSync(snapshot);
            await worker.evaluate(async () => { if (await enabled()) await toggle(); await toggle(); });
            await until(() => fs.existsSync(snapshot), "Did not receive a native message for " + fixture[0]);
            const reading = JSON.parse(fs.readFileSync(snapshot, "utf8"));
            assert.deepEqual(reading.windows.map(w => w.remaining), fixture[2]);
            if (sample === fixtures[2]) {
                const [first, second] = reading.windows.map(w => new Date((w.reset + 978307200) * 1000));
                assert.equal(first.getHours(), soon.getHours());
                assert.equal(first.getMinutes(), soon.getMinutes());
                assert.equal(second.getDate(), later.getDate());
                assert.equal(second.getHours(), 19);
            }
            await until(async () => await worker.evaluate(async () => !!(await chrome.storage.session.get("lastOK")).lastOK),
                        "Host reply missing");
            assert.equal(await state(), "on");
            await until(() => context.pages().length === 1, "Unexpected leftover tab");
            assert(!manual.isClosed());
            const count = openings;
            await worker.evaluate(() => checkUsage());
            assert.equal(openings, count);
        }
        // Trigger the actual tab activation listener. Even if switched away,
        // this now belongs to the user and must survive the automatic check.
        await worker.evaluate(async () => {
            await chrome.storage.session.remove("lastOK");
            await checkUsage();
            await chrome.tabs.update(owned.tab.id, { active: true });
        });
        await until(async () => await state() === "error", "Interacted tab did not pause polling");
        assert.equal(context.pages().length, 2);
        await worker.evaluate(() => setMode("on"));
        // Only recover automatically from a failure that left no unwanted tabs.
        await worker.evaluate(async () => { await failed(true); await failed(true); });
        assert.equal(await state(), "on");
        await worker.evaluate(() => failed(true));
        assert.equal(await state(), "error");
        assert.equal(await worker.evaluate(() => chrome.alarms.get("reterm-gemini")), undefined);
        await worker.evaluate(async () => { await setMode("on"); await failed(false); });
        assert.equal(await state(), "error");
        console.log("PASS Chromium → content script → MV3 worker → native Swift host → snapshot and acknowledgment");
    } finally {
        await browser?.close();
        if (browserProcess.exitCode == null && !browserProcess.signalCode) {
            const stopped = new Promise(resolve => browserProcess.once("exit", resolve));
            browserProcess.kill();
            const timer = setTimeout(() => browserProcess.kill("SIGKILL"), 2000);
            await stopped;
            clearTimeout(timer);
        }
        server.close();
    }
}
test().catch(error => { console.error(error); process.exitCode = 1; })
    .finally(() => fs.rmSync(temp, { recursive: true, force: true }));
