import UI from "./novnc/app/ui.js";

// The arrow keys: buttons in the toolbar, and three-finger swipes.
// VNC cannot send a trackpad swipe, so press the Mac's own shortcut for it: Control and an arrow.
const arrows = {
    left: [0xff51, "ArrowLeft"],
    up: [0xff52, "ArrowUp"],
    right: [0xff53, "ArrowRight"],
    down: [0xff54, "ArrowDown"],
};
const control = [0xffe3, "ControlLeft"];

for (const button of document.querySelectorAll("[data-arrow]")) {
    button.addEventListener("click", () => UI.sendKey(...arrows[button.dataset.arrow]));
}

const swipeLength = 60;
const landingTime = 250;  // the same as noVNC: slower fingers are not one gesture
let firstTouch = 0;
let start = null;

function center(touches) {
    const average = (key) => Array.from(touches).reduce((sum, touch) => sum + touch[key], 0) / touches.length;
    return { x: average("clientX"), y: average("clientY") };
}

// noVNC ignores three-finger swipes, and stops these events after its own handlers, so listen first.
const screen = document.getElementById("noVNC_container");
const options = { capture: true, passive: true };
screen.addEventListener("touchstart", ({ touches, changedTouches, timeStamp }) => {
    if (touches.length === changedTouches.length) firstTouch = timeStamp;
    start = touches.length === 3 && timeStamp - firstTouch <= landingTime ? center(touches) : null;
}, options);
screen.addEventListener("touchmove", ({ touches }) => {
    if (!start) return;
    const { x, y } = center(touches);
    const dx = x - start.x, dy = y - start.y;
    if (Math.max(Math.abs(dx), Math.abs(dy)) < swipeLength) return;
    start = null;  // once per swipe

    // As on a trackpad, the desktops follow the fingers: swiping left shows the one on the right.
    const arrow = Math.abs(dx) > Math.abs(dy) ? (dx < 0 ? "right" : "left") : (dy < 0 ? "up" : "down");
    UI.rfb?.sendKey(...control, true);
    UI.rfb?.sendKey(...arrows[arrow]);
    UI.rfb?.sendKey(...control, false);
}, options);
for (const end of ["touchend", "touchcancel"]) {
    screen.addEventListener(end, () => { start = null; }, options);
}
