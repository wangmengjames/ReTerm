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

    function readWindow(label, text) {
        const percent = text.match(/(?:^| )(\d{1,3})\s*%\s*used\b/i);
        const reset = text.match(/\bResets (?:on [a-z0-9, ]{3,24} )?at \d{1,2}:\d{2}(?: [ap]m)?\b/i);
        if (!percent || Number(percent[1]) > 100 || !reset) return null;
        return { label, used: Number(percent[1]), reset: reset[0] };
    }

    function readUsage() {
        // Only this named list. Never read the page body, sidebar, or chat history.
        const list = document.querySelector('ul[aria-label="Usage windows" i]');
        if (!list) return null;
        const parts = list.innerText.replace(/\s+/g, " ").match(/Current usage (.+?) Weekly limit (.+)/i);
        if (!parts) return null;
        const windows = [readWindow("5h", parts[1]), readWindow("7d", parts[2])];
        return windows.every(Boolean) ? { type: "gemini-web", windows } : null;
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
