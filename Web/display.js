import { attachLaptop } from "./laptop.js";
import { monitorStream } from "./metrics.js";
import { followPointer, resetZoom } from "./finger.js";
import RFB from "./novnc/core/rfb.js";
import UI from "./novnc/app/ui.js";

// Match the Mac’s resolution limits without stretching the image.
function resolution(w, h, density) {
    if (w <= 0 || h <= 0) return null;
    const min = Math.max(480 / w, 480 / h);
    const max = Math.min(4096 / w, 4096 / h, Math.sqrt(8294400 / (w * h)));
    if (min > max) return null;
    const factor = Math.min(max, Math.max(min, density));
    return { width: Math.max(480, Math.floor(w * factor)),
             height: Math.max(480, Math.floor(h * factor)) };
}

// A mixed-DPI desktop can use panel pixels, logical points, or a uniform Retina scale.
function viewportFor(display, region, pixelRegion) {
    for (const layout of [region, pixelRegion]) {
        if (layout && layout.desktopWidth === display.width && layout.desktopHeight === display.height) {
            return layout;
        }
    }
    if (display.width === 2 * region.desktopWidth && display.height === 2 * region.desktopHeight) {
        return { x: 2 * region.x, y: 2 * region.y, width: 2 * region.width, height: 2 * region.height };
    }
    return null;
}

// noVNC uses the same viewport for rendering and pointer coordinates.
function selectRegion(display, region, pixelRegion) {
    const viewport = viewportFor(display, region, pixelRegion);
    if (!viewport) return false;
    if (!display.clipViewport) display.clipViewport = true;
    display.viewportChangeSize(viewport.width, viewport.height);
    const current = display._viewportLoc;
    display.viewportChangePos(viewport.x - current.x, viewport.y - current.y);
    return true;
}

const container = document.getElementById("noVNC_container");
const status = document.getElementById("display_status");
const switcher = document.getElementById("display_switch");
const retry = document.getElementById("display_retry");

function showDisplayState(message, canRetry = false) {
    status.textContent = message;
    retry.hidden = !canRetry;
    document.getElementById("display_options").hidden = !message;
}

// The last CSS pixel can be several framebuffer rows above the Dock.
function viewportY(display, y, originalY) {
    const { scale, _viewportLoc: viewport } = display;
    if (scale > 0 && y >= Math.floor(viewport.h * scale) - 1) {
        return viewport.y + viewport.h - 1;
    }
    return originalY.call(display, y);
}

function requestDock(rfb, lastMotion) {
    if (document.hidden || rfb.viewOnly || rfb.dragViewport || rfb._mouseButtonMask ||
        rfb._mouseMoveTimer || lastMotion == null || Date.now() - lastMotion < 500) return;

    // One downward stroke only. Never chase the local mouse or click a Dock item.
    const { scale, _viewportLoc: { w, h } } = rfb._display;
    if (scale <= 0) return;
    const center = w * scale / 2;
    rfb._sendMouse(center, Math.max(0, h * scale - 12), 0);
    rfb._sendMouse(center, h * scale - 1, 0);
}

function attach(rfb) {
    const socket = rfb._sock._websocket;
    const originalClip = rfb._updateClip;
    const display = rfb._display;
    const originalY = display.absY;
    let lastMotion, stopMetrics;
    let extended = false;
    let viewingMain = false;
    let location, visibleRegion;
    let sequence = 0;
    let target, layout, resizeTimer, timeout;
    const detachLaptop = attachLaptop(container);
    let wasLaptop = false;

    display.absY = y => visibleRegion ? viewportY(display, y, originalY) : originalY.call(display, y);

    function reset() {
        clearTimeout(timeout);
        clearTimeout(resizeTimer);
        layout = target = location = visibleRegion = null;
        switcher.hidden = true;
        viewingMain = false;
        rfb._updateClip = originalClip;
        showDisplayState("");
    }

    function showDesktop(error = "") {
        resetZoom();
        reset();
        rfb._display.clipViewport = false;
        UI.applyResizeMode();
        UI.updateViewClip();
        followPointer(null);
        if (error) {
            showDisplayState(error, extended);
            UI.showStatus(error, "info", 5000);
        }
    }

    function waitForDesktop() {
        clearTimeout(timeout);
        timeout = setTimeout(() => {
            const { width, height } = rfb._display;
            showDesktop(`Showing all displays (${width} × ${height}). Retry Extended Desktop in Settings.`);
        }, 6000);
    }

    // The VNC frame and the Mac's display bounds can arrive in either order.
    function updateClip(refresh = false) {
        if (!layout) return;
        const region = viewingMain ? layout.mainRegion : layout.region;
        const pixelRegion = viewingMain ? layout.mainPixelRegion : layout.pixelRegion;
        if (selectRegion(rfb._display, region, pixelRegion)) {
            if (timeout || refresh) {
                // A resize can leave the newly exposed area blank until the next repaint.
                const { x, y, w, h } = rfb._display._viewportLoc;
                RFB.messages.fbUpdateRequest(rfb._sock, false, x, y, w, h);
            }
            clearTimeout(timeout);
            timeout = null;
            visibleRegion = region;
            switcher.hidden = !layout.mainRegion;
            switcher.title = viewingMain ? "Show Extended Desktop" : "Show Main Display";
            switcher.setAttribute("aria-label", switcher.title);
            switcher.classList.toggle("showing-main", viewingMain);
            status.textContent = (viewingMain ? "Main Display · " : "") + region.width + " × " + region.height;
            if (location) followPointer(location, region);
        } else {
            visibleRegion = null;
            switcher.hidden = true;
            if (!timeout) waitForDesktop();
        }
    }

    function request() {
        if (!extended || socket.readyState !== 1 || document.hidden) return;
        const laptop = document.documentElement.hasAttribute("data-laptop");
        // Allow both fold transitions even when the keyboard stays open.
        const typing = document.activeElement?.matches("textarea, input:not([type=button]), [contenteditable=true]");
        if (typing && !laptop && !wasLaptop) return;
        const size = resolution(container.clientWidth, container.clientHeight, 2);
        if (!container.clientWidth || !container.clientHeight) return;
        if (!size) return showDesktop("Resize the window to use Extended Desktop.");
        wasLaptop = laptop;
        if (target?.width === size.width && target?.height === size.height) return;
        resetZoom();
        target = size;
        layout = visibleRegion = location = null;
        switcher.hidden = true;
        showDisplayState("Setting up " + size.width + " × " + size.height + "…");
        rfb.dragViewport = false;
        rfb.clipViewport = false;
        rfb.scaleViewport = true;
        rfb._updateClip = updateClip;
        UI.updateViewDrag();
        socket.send(JSON.stringify({ id: ++sequence, ...size, trackPointer: true }));
        waitForDesktop();
    }

    function receive(event) {
        if (typeof event.data !== "string") return;
        event.stopImmediatePropagation(); // Keep text controls out of the VNC decoder.
        const response = JSON.parse(event.data);
        if (response.id === 0) {
            extended = response.extended === true;
            if (response.error) {
                UI.showStatus(response.error, "info", 5000);
                return;
            }
            if (response.metrics && !stopMetrics) stopMetrics = monitorStream(rfb, socket);
            if (extended) request();
            else if (target || status.textContent) showDesktop();
            return;
        }
        if (!target || response.id !== sequence) return;
        if (response.pointer) {
            lastMotion = Date.now();
            location = response.pointer;
            if (visibleRegion) followPointer(location, visibleRegion);
            return;
        }
        if (!response.region) return showDesktop(response.error || "Extended Desktop is unavailable.");
        layout = response;
        if (!layout.mainRegion) viewingMain = false;
        updateClip();
        rfb._updateScale();
    }

    function schedule() {
        clearTimeout(resizeTimer);
        if (extended) resizeTimer = setTimeout(request, 450);
    }

    switcher.onclick = () => {
        if (!visibleRegion || !layout?.mainRegion) return;
        resetZoom();
        viewingMain = !viewingMain;
        updateClip(true);
        rfb._updateScale();
        if (visibleRegion && location) requestDock(rfb, lastMotion);
        UI.showStatus(viewingMain ? "Main Display" : "Extended Desktop", "info", 1200);
    };
    retry.onclick = request;
    socket.addEventListener("message", receive, true);
    socket.send(JSON.stringify({ id: 0, width: 0, height: 0 }));
    const observer = new ResizeObserver(schedule);
    observer.observe(container);
    document.addEventListener("focusout", schedule);
    document.addEventListener("visibilitychange", schedule);
    window.addEventListener("resize", schedule);
    return () => {
        stopMetrics?.();
        detachLaptop?.();
        observer.disconnect();
        document.removeEventListener("focusout", schedule);
        document.removeEventListener("visibilitychange", schedule);
        window.removeEventListener("resize", schedule);
        socket.removeEventListener("message", receive, true);
        switcher.onclick = retry.onclick = null;
        display.absY = originalY;
        reset();
    };
}

let detach;
new MutationObserver(() => {
    const connected = document.documentElement.classList.contains("noVNC_connected");
    if (connected && !detach) detach = attach(UI.rfb);
    if (!connected && detach) {
        detach();
        detach = null;
    }
}).observe(document.documentElement, { attributes: true, attributeFilter: ["class"] });
