import { dismissUnavailable, serverAvailable, showUnavailable } from "./offline.js";
import UI from "./novnc/app/ui.js";
import "./arrows.js";
import "./finger.js";
import "./pointer.js";
import "./toolbar.js";
import "./display.js";

if (window.navigator?.serviceWorker) {
    navigator.serviceWorker.register("/service-worker.js").catch(error => {
        console.warn("Offline screen unavailable", error);
    });
}

const standalone = window.navigator?.standalone || window.matchMedia?.("(display-mode: standalone)").matches;
// iPadOS can use the same desktop user agent as Safari on a Mac.
const desktopMac = window.navigator?.userAgent?.includes("Macintosh") && navigator.maxTouchPoints === 0;
const canPasteLink = standalone || desktopMac;
if (desktopMac) document.getElementById("noVNC_mobile_buttons").hidden = true;

const validCode = /^[0-9a-f]{32}$/;

// Remove the one-time fragment before noVNC reads its settings.
let code = location.hash.slice(1);
if (code) history.replaceState(null, "", "/");
// A new code may arrive while this page is already open.
addEventListener("hashchange", () => location.reload());
if (!validCode.test(code)) code = "";

// Save a new key only after the Mac accepts it.
let deviceKey = localStorage.getItem("deviceKey");
let isKnown = deviceKey !== null;
if (!isKnown && code) {
    deviceKey = Array.from(crypto.getRandomValues(new Uint8Array(32)),
                           (byte) => byte.toString(16).padStart(2, "0")).join("");
}

function pairingCode(link) {
    const [address, candidate, extra] = link.trim().split("#");
    if (extra !== undefined || address.toLowerCase() !== location.origin + "/") return null;
    return validCode.test(candidate) ? candidate : null;
}

// Standalone web apps can have a separate device key from the browser.
function offerPairing(message) {
    const form = document.getElementById("pair_device");
    const input = document.getElementById("pair_link");
    form.hidden = false;
    input.setCustomValidity("");
    input.oninput = () => input.setCustomValidity("");
    form.onsubmit = (event) => {
        event.preventDefault();
        const candidate = pairingCode(input.value);
        input.value = "";
        if (!candidate) {
            input.setCustomValidity("Use a pairing link for " + location.host + ".");
            input.reportValidity();
            return;
        }
        history.replaceState(null, "", "/#" + candidate);
        location.reload();
    };
    message.append(form);
}

let overlay;
function clearMessage() {
    if (!overlay) return;
    if (canPasteLink) {
        const form = document.getElementById("pair_device");
        form.hidden = true;
        form.reset();
        document.body.append(form);
    }
    overlay.remove();
    overlay = null;
    for (const layer of document.querySelectorAll(".noVNC_center, #noVNC_container")) layer.inert = false;
}

function showMessage(text) {
    if (overlay) return;
    const message = document.createElement("div");
    message.className = "macremote_message";
    message.append(Object.assign(document.createElement("p"), { textContent: text }));
    if (canPasteLink) offerPairing(message);
    overlay = message;
    document.body.append(message);
    for (const layer of document.querySelectorAll(".noVNC_center, #noVNC_container")) layer.inert = true;
    document.documentElement.classList.remove("noVNC_loading");
}

// macOS reads VNC's Alt as Command, and Meta as Option. Only the toolbar's keys come through here.
const sendKey = UI.sendKey;
const metaLeft = 0xffe7;
UI.sendKey = (keysym, code, down) => sendKey(code === "AltLeft" ? metaLeft : keysym, code, down);

document.getElementById("send_enter").onclick = () => UI.sendKey(0xff0d, "Enter");
document.getElementById("toggle_shift").onclick = ({ currentTarget }) => {
    const held = currentTarget.classList.toggle("noVNC_selected");
    currentTarget.setAttribute("aria-pressed", String(held));
    UI.sendKey(0xffe1, "ShiftLeft", held);
};

// A rejected upgrade looks like a network failure to the WebSocket API.
let currentSocket;
let loginRejected = false;

async function connectionFailed(socket, ended = false) {
    UI.showStatus("Checking MacRemote…", "info", 5000);
    const reachable = await serverAvailable();
    if (currentSocket !== socket) return;
    UI.hideStatus();
    if (reachable && !isKnown) {
        showMessage(canPasteLink ? "Pairing failed. Copy a fresh link from your Mac."
            : "This code no longer works. Scan the one that MacRemote shows now.");
        return;
    }
    const pairAgain = () => showMessage(canPasteLink ? "Pair this device again."
        : "Choose Add a Device on your Mac and scan the new code.");
    showUnavailable({
        retry: () => UI.connect(),
        pairAgain: reachable && !ended ? pairAgain : null,
        ended: reachable && ended,
    });
}

const securityFailed = UI.securityFailed;
UI.securityFailed = event => {
    loginRejected = true;
    securityFailed(event);
};

const disconnectFinished = UI.disconnectFinished;
UI.disconnectFinished = event => {
    const ended = UI.connected;
    disconnectFinished(event);
    if (loginRejected || UI.reconnectCallback || (!ended && event.detail.clean)) return;
    UI.hideStatus();
    UI.closeConnectPanel();
    connectionFailed(currentSocket, ended);
};

// noVNC cannot set the pairing subprotocols itself.
window.WebSocket = new Proxy(WebSocket, {
    construct: (Socket, [url]) => {
        const protocols = ["binary", `key.${deviceKey}`];
        if (code) protocols.push(`code.${code}`);
        if (standalone) protocols.push("home-screen");
        if (desktopMac) protocols.push("mac-desktop");
        const socket = new Socket(url, protocols);
        currentSocket = socket;
        loginRejected = false;
        socket.addEventListener("open", () => {
            if (socket !== currentSocket) return;
            dismissUnavailable();
            clearMessage();
            code = "";
            isKnown = true;
            localStorage.setItem("deviceKey", deviceKey);
        });
        return socket;
    },
});

if (deviceKey) {
    UI.start({ settings: {
        defaults: { autoconnect: true, show_dot: true },
        // Not changeable by a link, which could otherwise point noVNC at another server.
        mandatory: { host: "", port: 0, path: "ws", encrypt: true, resize: "scale", view_clip: false },
    } });
} else {
    showMessage(canPasteLink ? "MacRemote" : "On your Mac, open MacRemote and choose Add a Device. Then scan the code.");
}
