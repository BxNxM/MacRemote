let dialog;
let retryOnResume = false;

export async function serverAvailable() {
    try {
        const response = await fetch("/manifest.webmanifest", {
            cache: "no-store", signal: AbortSignal.timeout(5000),
        });
        return response.ok && (await response.json()).name === "MacRemote";
    } catch {
        return false;
    }
}

export function dismissUnavailable() {
    dialog?.remove();
    dialog = null;
}

export function showUnavailable({ retry = () => location.reload(), pairAgain, ended = false } = {}) {
    if (dialog) return;
    const panel = document.createElement("dialog");
    panel.id = "unavailable";
    panel.setAttribute("aria-labelledby", "unavailable-title");
    panel.innerHTML = `
        <svg viewBox="0 0 48 48" fill="none" stroke="currentColor" stroke-width="2.6"
             stroke-linejoin="round" stroke-linecap="round" aria-hidden="true">
            <rect x="4" y="7" width="40" height="27" rx="5"/>
            <path d="M24 34v7m-8 0h16M24 14v12m-5-5 5 5 5-5"/>
        </svg>
        <h1 id="unavailable-title">MacRemote unavailable</h1>
        <p role="status">Make sure your Mac is awake and MacRemote is switched on.</p>
        <button type="button">Try Again</button>`;
    // A Mac-side disconnect or device switch must not reclaim the session on resume.
    if (ended) {
        panel.querySelector("h1").textContent = "Session ended";
        panel.querySelector("p").textContent = "Reconnect to use this Mac again.";
    }
    panel.oncancel = event => event.preventDefault();
    const button = panel.querySelector("button");
    button.onclick = async () => {
        if (button.disabled) return;
        button.disabled = true;
        button.textContent = "Connecting…";
        const available = await serverAvailable();
        if (dialog !== panel) return;
        if (available) {
            dismissUnavailable();
            retry();
            return;
        }
        panel.querySelector("p").textContent = "Still unavailable. Check your network and try again.";
        button.disabled = false;
        button.textContent = "Try Again";
    };
    if (pairAgain) {
        const pair = document.createElement("button");
        pair.className = "pair-again";
        pair.textContent = "Pair Again";
        pair.onclick = () => {
            dismissUnavailable();
            pairAgain();
        };
        panel.append(pair);
    }
    document.body.append(panel);
    dialog = panel;
    retryOnResume = !ended;
    panel.showModal();
}

document.addEventListener("visibilitychange", () => {
    if (!document.hidden && retryOnResume) dialog?.querySelector("button").click();
});

if (document.body.classList.contains("offline-page")) showUnavailable();
