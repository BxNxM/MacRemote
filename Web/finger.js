import UI from "./novnc/app/ui.js";
import { createScroll } from "./scroll.js";
import { createZoom } from "./zoom.js";

// A tap clicks at the pointer. A second touch followed by a slide drags.
const slideDistance = 8;
const tapThenSlideTime = 250;
const slowest = 0.7, fastest = 3, acceleration = 1.5;

let screen = null;
let pointer = { x: 0.5, y: 0.5 }; // Relative to the canvas across rotations.
let pointerVisible = true;
let finger = null;
let action = null;
let lastTap = -Infinity;
let followsTap = false;
let isOwnEvent = false;
let touchCancelled = false;
let zoom, trackpad;

const position = ({ clientX, clientY }, time) => ({ x: clientX, y: clientY, time });
const limit = (value, low, high) => Math.min(high, Math.max(low, value));

function pointerPosition() {
    const { left, top, width, height } = screen.getBoundingClientRect();
    return { clientX: left + pointer.x * (width - 1), clientY: top + pointer.y * (height - 1) };
}

function sendPointerMove() {
    if (screen) screen.dispatchEvent(new MouseEvent("mousemove", pointerPosition()));
}

function sendGesture(type, gesture = "drag") {
    isOwnEvent = true;
    screen.dispatchEvent(new CustomEvent(type, { detail: { type: gesture, ...pointerPosition() } }));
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
    zoom.follow(pointerPosition());
}

// Rendering a host movement must never send a mouse event back to the Mac.
function drawPointer() {
    if (!isConnected || !screen) return;
    if (!pointerVisible) return UI.rfb._cursor._hideCursor();
    const { clientX, clientY } = pointerPosition();
    UI.rfb._cursor.move(clientX, clientY);
}

export function followPointer(location, region) {
    if (!screen || finger) return;
    if (location && region) {
        const x = location.x - region.x, y = location.y - region.y;
        pointerVisible = x >= 0 && x < region.width && y >= 0 && y < region.height;
        if (pointerVisible) {
            pointer = { x: x / region.width, y: y === region.height - 1 ? 1 : y / region.height };
        }
    } else {
        pointerVisible = true;
    }
    drawPointer();
}

export function resetZoom() {
    scroll.cancel();
    zoom?.reset();
}

const sizes = new ResizeObserver(entries => {
    if (entries?.some(entry => entry.target === container)) resetZoom();
    drawPointer();
});
const container = document.getElementById("noVNC_container");
const scroll = createScroll((axis, direction) => {
    if (!screen || !isActive()) return;
    // noVNC maps 50 wheel pixels to one step. Content follows the fingers.
    const delta = -direction * 50;
    screen.dispatchEvent(new WheelEvent("wheel", {
        ...pointerPosition(), deltaX: axis === "x" ? delta : 0, deltaY: axis === "y" ? delta : 0,
    }));
}, (start, ratio) => zoom.pinch(start, ratio, trackpad));
let isConnected = false;
new MutationObserver(() => {
    const wasConnected = isConnected;
    isConnected = document.documentElement.classList.contains("noVNC_connected");
    if (isConnected === wasConnected) return;
    resetZoom();
    sizes.disconnect();
    finger = action = null;
    lastTap = -Infinity;
    followsTap = false;
    if (!isConnected) {
        zoom = null;
        screen = null;
        return;
    }
    screen = container.querySelector("canvas");
    zoom = createZoom(screen, UI.rfb._display, drawPointer);
    pointerVisible = true;
    pointer = { x: 0.5, y: 0.5 };
    // The centered canvas can move without resizing when only the margins change.
    sizes.observe(container);
    sizes.observe(screen);
}).observe(document.documentElement, { attributes: true, attributeFilter: ["class"] });

const isActive = () => isConnected && !UI.rfb?.dragViewport;
const options = { capture: true, passive: true };
document.addEventListener("pointerdown", scroll.cancel, options);
document.addEventListener("visibilitychange", () => {
    scroll.cancel();
    zoom?.cancelTap();
});

function endDrag() {
    if (finger && action === "drag") sendGesture("gestureend");
    finger = null;
}

container.addEventListener("touchstart", ({ touches, timeStamp, trackpad: pad }) => {
    endDrag();
    if (!isActive()) return;
    if (touches.length > 2) zoom.cancelTap();
    touchCancelled = false;
    trackpad = pad;
    scroll.start(touches, timeStamp);
    pointerVisible = true;
    pointer = zoom.visiblePointer(pointer);
    drawPointer();
    if (touches.length !== 1) return;
    finger = position(touches[0], timeStamp);
    action = null;
    followsTap = timeStamp - lastTap < tapThenSlideTime;
}, options);

container.addEventListener("touchmove", ({ touches, timeStamp }) => {
    scroll.move(touches, timeStamp);
    if (scroll.claimed) zoom.cancelTap();
    if (!finger) return;
    const next = position(touches[0], timeStamp);
    if (!action) {
        if (Math.hypot(next.x - finger.x, next.y - finger.y) < slideDistance) return;
        action = followsTap ? "drag" : "move";
        if (action === "drag") sendGesture("gesturestart");
    } else {
        movePointer(next);
        if (action === "drag") sendGesture("gesturemove"); else sendPointerMove();
    }
    finger = next;
}, options);

container.addEventListener("touchend", ({ timeStamp }) => {
    scroll.end(timeStamp);
    if (scroll.claimed && zoom?.active) {
        pointer = zoom.visiblePointer(pointer);
        drawPointer();
    }
    endDrag();
}, options);
container.addEventListener("touchcancel", () => {
    touchCancelled = true;
    zoom?.cancelTap();
    scroll.cancel();
    endDrag();
}, options);

// noVNC reports the taps, scrolling and long presses that it recognised with these events.
// Let them happen at the pointer. Safari has events of its own with the same names: leave those alone.
function adjustGesture(event) {
    if (isOwnEvent || !(event instanceof CustomEvent) || !isActive()) return;
    const { type, detail, timeStamp } = event;
    if (touchCancelled && type === "gesturestart") {
        event.stopPropagation();
        return;
    }
    // Keep pinches local. noVNC otherwise sends Ctrl+wheel to the Mac.
    if (detail.type === "pinch" || detail.type === "twodrag" ||
        (detail.type === "twotap" && scroll.claimed)) {
        event.stopPropagation();
        return;
    }
    if (detail.type === "twotap" && zoom.active) {
        event.stopPropagation();
        if (type === "gesturestart") zoom.tap(() => sendGesture("gesturestart", "twotap"));
        return;
    }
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
