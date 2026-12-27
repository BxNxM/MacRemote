import UI from "./novnc/app/ui.js";
import "./arrows.js";
import "./finger.js";
import "./pointer.js";

// The QR code puts a one-time code after "#", which browsers never send to a server.
let code = location.hash.slice(1);
if (code) history.replaceState(null, "", "/");
// A new code may arrive while this page is already open.
addEventListener("hashchange", () => location.reload());
if (!/^[0-9a-f]{32}$/.test(code)) code = "";

// This device's own key. The Mac learns it together with a valid code, and keeps only its hash.
let deviceKey = localStorage.getItem("deviceKey");
let isKnown = deviceKey !== null;
if (!isKnown && code) {
    deviceKey = Array.from(crypto.getRandomValues(new Uint8Array(32)),
                           (byte) => byte.toString(16).padStart(2, "0")).join("");
}

function showMessage(text, canRetry) {
    const message = document.createElement("div");
    message.className = "macremote_message";
    message.append(Object.assign(document.createElement("p"), { textContent: text }));
    if (canRetry) {
        message.append(Object.assign(document.createElement("button"), {
            textContent: "Try Again",
            onclick: () => location.reload(),
        }));
    }
    document.body.append(message);
    document.documentElement.classList.remove("noVNC_loading");
}

// macOS reads VNC's Alt as Command, and Meta as Option. Only the toolbar's keys come through here.
const sendKey = UI.sendKey;
const metaLeft = 0xffe7;
UI.sendKey = (keysym, code, down) => sendKey(code === "AltLeft" ? metaLeft : keysym, code, down);

// noVNC's interface has no option for this, so add the secrets to the sockets it opens.
window.WebSocket = new Proxy(WebSocket, {
    construct: (Socket, [url]) => {
        const protocols = ["binary", `key.${deviceKey}`];
        if (code) protocols.push(`code.${code}`);
        const socket = new Socket(url, protocols);
        let wasOpen = false;
        socket.addEventListener("open", () => {
            wasOpen = true;
            code = "";
            isKnown = true;
            localStorage.setItem("deviceKey", deviceKey);
        });
        socket.addEventListener("close", () => {
            if (wasOpen) return;
            if (isKnown) {
                showMessage("Could not connect. Check that MacRemote is on. If this device was removed, "
                    + "choose Add a Device on your Mac and scan the new code.", true);
            } else {
                showMessage("This code no longer works. Scan the one that MacRemote shows now.", false);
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
    showMessage("On your Mac, open MacRemote and choose Add a Device. Then scan the code.", false);
}
