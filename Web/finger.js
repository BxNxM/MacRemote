import UI from "./novnc/app/ui.js";

// One finger works like a trackpad: sliding anywhere moves the pointer, and a tap clicks at the
// pointer, not under the finger. So small things on a small screen are easy to hit.
// A tap followed at once by a slide holds the button, to select or drag.
const slideDistance = 8;
const tapThenSlideTime = 250;
const slowest = 0.7, fastest = 3, acceleration = 1.5;

let screen = null;                  // noVNC's picture of the Mac
let pointer = { x: 0.5, y: 0.5 };   // as a part of the screen, so that turning the phone keeps it in place
let finger = null;                  // the last position of a single finger
let action = null;                  // what that finger does: "move" or "drag"
let lastTap = -Infinity;
let followsTap = false;
let isOwnEvent = false;

const position = ({ clientX, clientY }, time) => ({ x: clientX, y: clientY, time });
const limit = (value, low, high) => Math.min(high, Math.max(low, value));

function pointerPosition() {
    const { left, top, width, height } = screen.getBoundingClientRect();
    return { clientX: left + pointer.x * (width - 1), clientY: top + pointer.y * (height - 1) };
}

function showPointer() {
    screen.dispatchEvent(new MouseEvent("mousemove", pointerPosition()));
}

// The same event that noVNC makes for a drag of its own.
function sendDrag(type) {
    isOwnEvent = true;
    screen.dispatchEvent(new CustomEvent(type, { detail: { type: "drag", ...pointerPosition() } }));
    isOwnEvent = false;
}

// Faster fingers move the pointer further, so it is both precise and quick to cross the screen.
function movePointer(next) {
    const dx = next.x - finger.x, dy = next.y - finger.y;
    const velocity = Math.hypot(dx, dy) / Math.max(1, next.time - finger.time);
    const speed = limit(slowest + acceleration * velocity, slowest, fastest);
    const { width, height } = screen.getBoundingClientRect();
    pointer = {
        x: limit(pointer.x + dx * speed / width, 0, 1),
        y: limit(pointer.y + dy * speed / height, 0, 1),
    };
}

// Show the pointer in the middle after connecting, and keep it in place when the size changes.
const sizes = new ResizeObserver(showPointer);
const container = document.getElementById("noVNC_container");
let isConnected = false;
new MutationObserver(() => {
    const wasConnected = isConnected;
    isConnected = document.documentElement.classList.contains("noVNC_connected");
    if (!isConnected || wasConnected) return;
    screen = container.querySelector("canvas");
    pointer = { x: 0.5, y: 0.5 };
    sizes.disconnect();
    sizes.observe(screen);
}).observe(document.documentElement, { attributes: true, attributeFilter: ["class"] });

const isActive = () => isConnected && !UI.rfb?.dragViewport;
const options = { capture: true, passive: true };

function endDrag() {
    if (finger && action === "drag") sendDrag("gestureend");
    finger = null;
}

container.addEventListener("touchstart", ({ touches, timeStamp }) => {
    endDrag();
    if (touches.length !== 1 || !isActive()) return;
    finger = position(touches[0], timeStamp);
    action = null;
    followsTap = timeStamp - lastTap < tapThenSlideTime;
}, options);

container.addEventListener("touchmove", ({ touches, timeStamp }) => {
    if (!finger) return;
    const next = position(touches[0], timeStamp);
    if (!action) {
        if (Math.hypot(next.x - finger.x, next.y - finger.y) < slideDistance) return;
        action = followsTap ? "drag" : "move";
        if (action === "drag") sendDrag("gesturestart");
    } else {
        movePointer(next);
        if (action === "drag") sendDrag("gesturemove"); else showPointer();
    }
    finger = next;
}, options);

container.addEventListener("touchend", endDrag, options);
container.addEventListener("touchcancel", endDrag, options);

// noVNC reports the taps, scrolling and long presses that it recognised with these events.
// Let them happen at the pointer. Safari has events of its own with the same names: leave those alone.
function adjustGesture(event) {
    if (isOwnEvent || !(event instanceof CustomEvent) || !isActive()) return;
    const { type, detail, timeStamp } = event;
    const isDone = action && ["onetap", "drag", "longpress"].includes(detail.type);
    if (isDone || (followsTap && detail.type === "longpress")) {
        event.stopPropagation();
        return;
    }
    if (type === "gesturestart") {
        finger = null;
        lastTap = detail.type === "onetap" ? timeStamp : -Infinity;
    }
    // Always the present position: noVNC uses that of an earlier tap again if two taps are close.
    for (const key of ["clientX", "clientY"]) {
        Object.defineProperty(detail, key, { get: () => pointerPosition()[key] });
    }
}
for (const type of ["gesturestart", "gesturemove", "gestureend"]) {
    container.addEventListener(type, adjustGesture, { capture: true });
}
