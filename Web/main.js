import UI from "./novnc/app/ui.js";
import "./arrows.js";
import "./finger.js";
import "./pointer.js";
import "./toolbar.js";
import "./display.js";

const standalone = window.navigator?.standalone || window.matchMedia?.("(display-mode: standalone)").matches;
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

// A Home Screen app can have a separate device key from Safari.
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
    if (standalone) {
        const form = document.getElementById("pair_device");
        form.hidden = true;
        form.reset();
        document.body.append(form);
    }
    overlay.remove();
    overlay = null;
    for (const layer of document.querySelectorAll(".noVNC_center, #noVNC_container")) layer.inert = false;
}

function showMessage(text, canRetry) {
    if (overlay) return;
    const message = document.createElement("div");
    message.className = "macremote_message";
    message.append(Object.assign(document.createElement("p"), { textContent: text }));
    if (canRetry) {
        message.append(Object.assign(document.createElement("button"), {
            textContent: "Try Again",
            onclick: () => location.reload(),
        }));
    }
    if (standalone) offerPairing(message);
    overlay = message;
    document.body.append(message);
    for (const layer of document.querySelectorAll(".noVNC_center, #noVNC_container")) layer.inert = true;
    document.documentElement.classList.remove("noVNC_loading");
}

// macOS reads VNC's Alt as Command, and Meta as Option. Only the toolbar's keys come through here.
const sendKey = UI.sendKey;
const metaLeft = 0xffe7;
UI.sendKey = (keysym, code, down) => sendKey(code === "AltLeft" ? metaLeft : keysym, code, down);

// noVNC cannot set the pairing subprotocols itself.
window.WebSocket = new Proxy(WebSocket, {
    construct: (Socket, [url]) => {
        const protocols = ["binary", `key.${deviceKey}`];
        if (code) protocols.push(`code.${code}`);
        if (standalone) protocols.push("home-screen");
        const socket = new Socket(url, protocols);
        let wasOpen = false;
        socket.addEventListener("open", () => {
            wasOpen = true;
            clearMessage();
            code = "";
            isKnown = true;
            localStorage.setItem("deviceKey", deviceKey);
        });
        socket.addEventListener("close", () => {
            if (wasOpen) return;
            if (isKnown) {
                const recovery = standalone ? "pair again below." : "choose Add a Device on your Mac and scan the new code.";
                showMessage("Could not connect. Check that MacRemote is on. If this device was removed, " + recovery, true);
            } else {
                showMessage(standalone ? "Pairing failed. Copy a fresh link from your Mac."
                    : "This code no longer works. Scan the one that MacRemote shows now.", false);
            }
        });
        return socket;
    },
});

if (deviceKey) {
    UI.start({ settings: {
        defaults: { autoconnect: true, resize: "scale", show_dot: true },
        // Not changeable by a link, which could otherwise point noVNC at another server.
        mandatory: { host: "", port: 0, path: "ws", encrypt: true },
    } });
} else {
    showMessage(standalone ? "MacRemote" : "On your Mac, open MacRemote and choose Add a Device. Then scan the code.", false);
}
