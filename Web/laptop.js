import UI from "./novnc/app/ui.js";

function laptopLayout(posture, segments, visibleHeight) {
    if (posture === "continuous" || segments?.length !== 2) return null;
    const [upper, lower] = [...segments].sort((a, b) => a.top - b.top);
    const hinge = upper.top + upper.height;
    const stacked = upper.height > 0 && lower.top >= hinge - 1 && lower.height > 0;
    if (!stacked || !(upper.width > 0) || Math.abs(upper.left - lower.left) > 1) return null;

    // A tall system keyboard can extend above the hinge.
    const bottom = visibleHeight > 0 ? visibleHeight : lower.top + lower.height;
    return {
        screen: Math.min(hinge, bottom),
        padTop: lower.top,
        padHeight: Math.max(0, Math.min(lower.height, bottom - lower.top)),
    };
}

// Without fold APIs, only the Duo's full-width inner Home Screen gets a typing fallback.
function duoKeyboardLayout(screen, width, height, visibleHeight) {
    const short = Math.min(screen.width, screen.height);
    const long = Math.max(screen.width, screen.height);
    if (Math.abs(short - 669) > 1 || Math.abs(long - 951) > 1 ||
        Math.abs(width - short) > 1 || height <= width) return null;

    // The standalone app can keep reporting the full viewport behind the keyboard.
    const middle = Math.floor(height / 2);
    return { screen: Math.min(middle, visibleHeight || middle), padTop: middle, padHeight: 0 };
}

// Route the lower surface through the same gesture recognizers as the desktop.
function connectTrackpad(pad, canvas, signal) {
    let active = [];
    function send(type, touches, changedTouches) {
        const event = new Event(type, { bubbles: true, cancelable: true });
        canvas.dispatchEvent(Object.assign(event, { touches, changedTouches, trackpad: pad }));
    }
    for (const type of ["touchstart", "touchmove", "touchend", "touchcancel"]) {
        pad.addEventListener(type, event => {
            event.preventDefault();
            active = event.targetTouches;
            send(type, active, event.changedTouches);
        }, { passive: false, signal });
    }
    return () => {
        if (active.length) send("touchcancel", [], active);
        active = [];
    };
}

export function attachLaptop(container) {
    const nav = window.navigator;
    const posture = nav?.devicePosture;
    const standalone = nav?.standalone || window.matchMedia?.("(display-mode: standalone)").matches;
    const keyboardFallback = standalone && nav?.maxTouchPoints > 0;
    if (!keyboardFallback && !posture && !(window.viewport && "segments" in window.viewport)) return;

    const root = document.documentElement;
    const panel = document.getElementById("laptop_panel");
    const keyboard = document.getElementById("laptop_keyboard");
    const input = document.getElementById("noVNC_keyboardinput");
    const controller = new AbortController();
    const { signal } = controller;
    const pad = document.getElementById("laptop_pad");
    const cancelTouches = connectTrackpad(pad, container.querySelector("canvas"), signal);

    function reset() {
        if (!root.hasAttribute("data-laptop")) return;
        cancelTouches();
        root.removeAttribute("data-laptop");
        root.style.removeProperty("--laptop-screen");
        panel.style.removeProperty("top");
        panel.style.removeProperty("height");
        panel.hidden = true;
    }

    function update() {
        const typing = document.activeElement === input;
        const visible = window.visualViewport?.height;
        const segments = window.viewport?.segments;
        let layout = laptopLayout(posture?.type, segments, visible);
        if (!layout && keyboardFallback && typing && posture?.type !== "continuous" && !(segments?.length > 1)) {
            layout = duoKeyboardLayout(window.screen, root.clientWidth, root.clientHeight, visible);
        }
        if (!layout) return reset();
        root.style.setProperty("--laptop-screen", layout.screen + "px");
        panel.style.top = layout.padTop + "px";
        panel.style.height = layout.padHeight + "px";
        panel.hidden = layout.padHeight < 68;
        pad.hidden = layout.padHeight < 180;
        if (pad.hidden) cancelTouches();
        root.setAttribute("data-laptop", "");
        keyboard.textContent = typing ? "Hide keyboard" : "Keyboard";
    }

    keyboard.addEventListener("click", UI.toggleVirtualKeyboard, { signal });
    document.getElementById("laptop_keys").addEventListener("click", UI.toggleExtraKeys, { signal });
    input.addEventListener("focus", update, { signal });
    input.addEventListener("blur", update, { signal });
    posture?.addEventListener("change", update, { signal });
    window.matchMedia("(vertical-viewport-segments: 2)").addEventListener("change", update, { signal });
    window.addEventListener("resize", update, { signal });
    window.addEventListener("pageshow", update, { signal });
    window.visualViewport?.addEventListener("resize", update, { signal });
    window.visualViewport?.addEventListener("scroll", update, { signal });
    update();
    return () => {
        controller.abort();
        reset();
    };
}
