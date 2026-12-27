import UI from "./novnc/app/ui.js";

// noVNC holds the mouse button while one finger moves, which selects text. Here, one finger
// only moves the pointer, above and to the left of the finger so that it stays visible.
// After that, a tap in the same place clicks at the pointer. A tap elsewhere clicks where it lands.
// Tapping and then dragging holds the button, as on a trackpad.
const offset = { x: 36, y: 48 };
const moveDistance = 10;
const samePlace = 50;
const tapThenDragTime = 300;

let start = null;       // where one finger landed
let isMoving = false;   // it moves the pointer, so noVNC must not click or drag
let isHolding = false;  // it landed right after a tap
let lastTap = null;
let pointer = null;
let anchor = null;      // where the finger was when it left the pointer behind
let shift = { x: 0, y: 0 };

const position = ({ clientX, clientY }) => ({ x: clientX, y: clientY });
const isNear = (a, b, distance) => a && b && Math.hypot(a.x - b.x, a.y - b.y) < distance;

// The offset shrinks at the right and bottom edges, so that the pointer reaches the Dock and the corners.
function besideFinger(finger, screen) {
    const { right, bottom } = screen.getBoundingClientRect();
    const beside = (value, edge, distance) => value - Math.max(0, Math.min(distance, (edge - value) / 2));
    return { x: beside(finger.x, right, offset.x), y: beside(finger.y, bottom, offset.y) };
}

const container = document.getElementById("noVNC_container");
const options = { capture: true, passive: true };

container.addEventListener("touchstart", ({ touches, timeStamp }) => {
    start = touches.length === 1 ? position(touches[0]) : null;
    if (!start) return;
    isMoving = false;
    isHolding = lastTap !== null && timeStamp - lastTap.time < tapThenDragTime && isNear(start, lastTap.finger, samePlace);
}, options);

container.addEventListener("touchmove", ({ touches, target }) => {
    if (!start || isHolding || UI.rfb?.dragViewport) return;
    const finger = position(touches[0]);
    if (!isMoving && isNear(finger, start, moveDistance)) return;
    isMoving = true;
    anchor = finger;
    pointer = besideFinger(finger, target);
    target.dispatchEvent(new MouseEvent("mousemove", { clientX: pointer.x, clientY: pointer.y }));
}, options);

// noVNC reports what it recognised with these events. Change them before it acts on them.
// Safari has events of its own with the same names, for two or more fingers. Leave those alone.
function adjustGesture(event) {
    if (!(event instanceof CustomEvent)) return;
    const { type, detail, timeStamp } = event;
    if (UI.rfb?.dragViewport) return;
    if (isMoving && ["onetap", "drag", "longpress"].includes(detail.type)) {
        event.stopPropagation();
        return;
    }
    const finger = position(detail);
    if (type === "gesturestart") {
        start = null;  // noVNC has this touch now, and must also see it end
        const canClick = ["onetap", "twotap", "drag", "longpress"].includes(detail.type);
        const usesPointer = canClick && pointer && (isHolding || isNear(finger, anchor, samePlace));
        shift = usesPointer ? { x: pointer.x - finger.x, y: pointer.y - finger.y } : { x: 0, y: 0 };
        if (!usesPointer) anchor = null;
        lastTap = detail.type === "onetap" ? { finger, time: timeStamp } : null;
    }
    if (anchor) anchor = finger;
    pointer = { x: finger.x + shift.x, y: finger.y + shift.y };
    detail.clientX = pointer.x;
    detail.clientY = pointer.y;
}
for (const type of ["gesturestart", "gesturemove", "gestureend"]) {
    container.addEventListener(type, adjustGesture, { capture: true });
}
