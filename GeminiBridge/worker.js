const page = "https://gemini.google.com/usage";
const alarm = "reterm-gemini";
const host = "io.github.reterm.gemini";
let owned = null;

// Serialize toolbar clicks, alarm ticks and page results so a late reply cannot
// restart a stopped monitor. No tab is opened until the first explicit click.
let tasks = Promise.resolve();
function enqueue(operation) {
    tasks = tasks.then(operation).catch(() => setMode("error")).catch(() => {});
}

async function enabled() {
    return (await chrome.storage.local.get("mode")).mode === "on";
}

async function setMode(mode) {
    const on = mode === "on";
    await chrome.storage.local.set({ mode });
    if (!on) await chrome.alarms.clear(alarm);
    else if (!await chrome.alarms.get(alarm)) await chrome.alarms.create(alarm, { periodInMinutes: 5 });
    await chrome.action.setBadgeBackgroundColor({ color: on ? "#147153" : "#AD4B17" });
    await chrome.action.setBadgeText({ text: on ? "ON" : mode === "error" ? "!" : "" });
    await chrome.action.setTitle({ title: on ? "Click to stop Gemini usage reports to ReTerm"
        : mode === "error" ? "Paused. Check the Gemini tab, English usage page and ReTerm. Click to retry."
        : "Click to enable Gemini usage in ReTerm (background tab every 5 minutes)" });
}

function watch(tab) {
    const check = { tab, touched: false };
    owned = check;
    const touch = id => { if (id === tab.id) check.touched = true; };
    const activate = event => touch(event.tabId);
    chrome.tabs.onActivated.addListener(activate);
    chrome.tabs.onMoved.addListener(touch);
    chrome.tabs.onDetached.addListener(touch);
    const timer = setTimeout(() => enqueue(async () => {
        if (owned !== check) return;
        // A redirect or blocked content script must not create a new tab every five minutes.
        await release(check);
        if (await enabled()) await setMode("error");
    }), 22000);
    check.stop = () => {
        clearTimeout(timer);
        chrome.tabs.onActivated.removeListener(activate);
        chrome.tabs.onMoved.removeListener(touch);
        chrome.tabs.onDetached.removeListener(touch);
    };
}

async function release(check, documentId) {
    const { tab } = check;
    try {
        // URLs aren't available via tabs.get without broad permissions. Ask the
        // exact content script to reconfirm its URL and visibility before removal.
        if (check.touched) return false;
        const target = documentId ? { documentId } : { frameId: 0 };
        const safe = await chrome.tabs.sendMessage(tab.id, "safe-to-close", target);
        if (safe !== true) return false;
        const live = await chrome.tabs.get(tab.id);
        if (check.touched || live.active || live.highlighted || live.pinned || live.audible ||
            live.windowId !== tab.windowId || live.groupId !== -1 || live.status !== "complete" ||
            live.lastAccessed !== tab.lastAccessed) return false;
        await chrome.tabs.remove(tab.id);
        return true;
    } catch { return false; } // Closed, moved or navigated by the user.
    finally {
        check.stop();
        owned = null;
        await chrome.storage.session.remove("pending");
    }
}

async function checkUsage() {
    if (owned || !await enabled()) return;
    const { lastOK, pending } = await chrome.storage.session.get(["lastOK", "pending"]);
    if (pending) return setMode("error"); // Previous worker ended without a confirmed result.
    if (lastOK && Date.now() - lastOK < 275000) return;
    const windows = (await chrome.windows.getAll({ windowTypes: ["normal"] })).filter(w => !w.incognito);
    const window = windows.find(w => w.focused) || windows[0];
    if (!window) return; // Never create a browser window or take focus.
    await chrome.storage.session.set({ pending: true });
    watch(await chrome.tabs.create({ windowId: window.id, active: false, url: page }));
}

// Rebuild a fixed payload instead of relaying arbitrary content-script data.
function clean(message) {
    if (message.type !== "gemini-web" || !Array.isArray(message.windows) || message.windows.length !== 2) return null;
    const windows = [];
    for (const label of ["5h", "7d"]) {
        const row = message.windows[windows.length];
        if (row?.label !== label || !Number.isInteger(row.used) || row.used < 0 || row.used > 100 ||
            typeof row.reset !== "string" || !validReset(row.reset)) return null;
        windows.push({ label, used: row.used, reset: row.reset });
    }
    return { type: "gemini-web", windows };
}

function validReset(text) {
    const month = "(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)";
    const day = "(?:0?[1-9]|[12][0-9]|3[01])";
    const date = "(?:" + day + " " + month + "|" + month + " " + day + ")(?:,? [0-9]{4})?";
    return text.length <= 48 && new RegExp("^Resets (?:on " + date + " )?at (?:[01]?[0-9]|2[0-3]):[0-5][0-9](?: [ap]m)?$", "i").test(text);
}

chrome.runtime.onMessage.addListener((message, sender) => {
    if (sender.id !== chrome.runtime.id || sender.url !== page || sender.frameId !== 0 ||
        !sender.tab || sender.tab.incognito || !sender.documentId || !message) return;
    enqueue(async () => {
        const automatic = owned?.tab.id === sender.tab.id;
        const closed = automatic && await release(owned, sender.documentId);
        if (!await enabled()) return;
        const report = clean(message);
        if (!report) {
            if (automatic) await setMode("error");
            return;
        }
        const reply = await Promise.race([
            chrome.runtime.sendNativeMessage(host, report),
            new Promise(resolve => setTimeout(() => resolve(null), 8000))
        ]);
        if (reply?.ok === true) await chrome.storage.session.set({ lastOK: Date.now() });
        // If tab ownership changed, keep the reading but require a click to resume polling.
        if (reply?.ok !== true || (automatic && !closed)) await setMode("error");
    });
});

chrome.action.onClicked.addListener(() => enqueue(async () => {
    if (await enabled()) return setMode("off");
    if (!owned) await chrome.storage.session.remove(["lastOK", "pending"]);
    await setMode("on");
    await checkUsage();
}));
chrome.alarms.onAlarm.addListener(event => {
    if (event.name === alarm) enqueue(checkUsage);
});
async function restore() {
    await setMode((await chrome.storage.local.get("mode")).mode || "off");
}
chrome.runtime.onStartup.addListener(() => enqueue(restore));
chrome.runtime.onInstalled.addListener(() => enqueue(restore));
