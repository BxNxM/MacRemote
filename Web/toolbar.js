import UI from "./novnc/app/ui.js";

const bar = document.getElementById("noVNC_control_bar");
const handle = document.getElementById("noVNC_control_bar_handle");
const anchor = document.getElementById("noVNC_control_bar_anchor");
const actions = document.getElementById("toolbar_actions");

// Store drag position as a fraction so it survives rotation.
UI.moveControlbarHandle = (top) => {
    if (!UI.controlbarGrabbed) return;
    const bounds = anchor.getBoundingClientRect();
    if (!bounds.height) return;
    const fraction = Math.max(0, Math.min(1, (top - bounds.top) / bounds.height));
    anchor.style.setProperty("--handle-top", fraction * 100 + "%");
};

// noVNC already handles pointer releases. Only handle keyboard-style clicks here.
handle.addEventListener("click", (event) => {
    if (event.detail === 0) UI.toggleControlbar();
});

function syncToolbar() {
    const open = bar.classList.contains("noVNC_open");
    handle.setAttribute("aria-expanded", String(open));
    actions.inert = !open;
    if (!open) actions.scrollTop = 0;
}
new MutationObserver(syncToolbar).observe(bar, { attributes: true, attributeFilter: ["class"] });
syncToolbar();

// Start each session collapsed, without noVNC's two-second preview.
new MutationObserver(() => {
    document.title = "MacRemote";
    if (!document.documentElement.classList.contains("noVNC_connected")) return;
    UI.keepControlbar();
    bar.classList.remove("noVNC_open");
}).observe(document.documentElement, { attributes: true, attributeFilter: ["class"] });
