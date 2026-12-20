// Runs in an isolated world, only in the top frame of the exact usage page.
(() => {
    const page = "https://gemini.google.com/usage";
    if (location.href !== page) return;

    // A visit to the tab, even if the user switches away again, vetoes closing it.
    let touched = !document.hidden;
    document.addEventListener("visibilitychange", () => { if (!document.hidden) touched = true; });
    window.addEventListener("pagehide", () => { touched = true; });
    chrome.runtime.onMessage.addListener((message, sender, reply) => {
        if (sender.id === chrome.runtime.id && message === "safe-to-close") {
            reply(!touched && document.hidden && location.href === page);
        }
    });

    // Translate only structured dates, never forward arbitrary UI text. A missing
    // reset is allowed when the page discloses a percentage but no reliable time.
    function resetTime(text) {
        const english = text.match(/\bResets (?:on [a-z0-9, ]{3,24} )?at \d{1,2}:\d{2}(?: ?[ap]m)?\b/i);
        if (english) return english[0].replace(/(\d)([ap]m)$/i, "$1 $2");
        if (!/重[置設设]/.test(text)) return null;
        const date = text.match(/(\d{1,2})\s*月\s*(\d{1,2})\s*[日号號]/);
        const clock = text.match(/(凌晨|上午|早上|中午|下午|晚上)?\s*(\d{1,2}):([0-5]\d)/);
        if (!clock || /明天|明日|昨天/.test(text)) return null;
        let hour = Number(clock[2]);
        if (clock[1]) {
            if (hour > 12 || hour === 0) return null;
            hour = hour % 12 + (/下午|晚上|中午/.test(clock[1]) ? 12 : 0);
        }
        if (hour > 23) return null;
        const months = "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".split(" ");
        const month = date && months[Number(date[1]) - 1];
        if (date && (!month || Number(date[2]) < 1 || Number(date[2]) > 31)) return null;
        return "Resets " + (date ? "on " + Number(date[2]) + " " + month + " " : "") +
            "at " + hour + ":" + clock[3];
    }

    function readWindow(label, text) {
        const percent = text.match(/(?:^| )(\d{1,3})\s*%\s*(?:used\b|已使用|已用)/i)
            || text.match(/已(?:使用|用|消耗)(?:了|量)?\s*:?\s*(\d{1,3})\s*%/);
        if (!percent || Number(percent[1]) > 100) return null;
        return { label, used: Number(percent[1]), reset: resetTime(text) };
    }

    function readUsage() {
        // Only named usage lists. Do not read the body, sidebar or chat text.
        const name = /^(?:Usage windows|(?:使用量?|用量|用量限制|使用情[况況])(?:窗口|視窗|视窗|時段|时段|時間範圍|时间范围|時間區間|时间段|限制|上限))$/i;
        for (const list of document.querySelectorAll('ul[aria-label], [role="list"][aria-label]')) {
            if (!name.test(list.getAttribute("aria-label").trim()) || !list.getClientRects().length) continue;
            const text = list.innerText.normalize("NFKC").replace(/\s+/g, " ");
            const parts = text.match(/(?:Current usage|(?:当前|當前|目前|本次)(?:的)?(?:使用量|用量|使用情[况況]))\s*(.+?)\s*(?:Weekly limit|(?:每[周週]|本[周週]|[周週])(?:的)?(?:使用量|用量)?(?:限[额額]|上限|限制|配[额額]))\s*(.+)/i);
            if (!parts) continue;
            const windows = [readWindow("5h", parts[1]), readWindow("7d", parts[2])];
            if (windows.every(Boolean)) return { type: "gemini-web", windows };
        }
        return null;
    }

    async function report() {
        if ((await chrome.storage.local.get("mode")).mode !== "on") return;
        // Gemini renders its quota asynchronously. Stop if the SPA navigates away.
        const deadline = Date.now() + 14000;
        while (location.href === page) {
            const data = readUsage();
            if ((data && document.readyState === "complete") || Date.now() >= deadline) {
                await chrome.runtime.sendMessage(data || { type: "unavailable" });
                return;
            }
            await new Promise(resolve => setTimeout(resolve, 800));
        }
    }
    report().catch(() => {}); // Extension reloaded or document closed.
})();
