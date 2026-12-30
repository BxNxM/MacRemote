const clamp = (value, min, max) => Math.min(max, Math.max(min, value));

export function createZoom(canvas, display, redraw) {
    const frame = canvas.parentElement;
    const badge = document.getElementById("zoom_level");
    let factor = 1, hideBadge, pendingTap, origin, anchor;

    function announce() {
        badge.textContent = Math.round(factor * 100) + "%";
        badge.hidden = false;
        clearTimeout(hideBadge);
        hideBadge = setTimeout(() => { badge.hidden = true; }, 800);
    }

    function cancelTap() {
        if (pendingTap !== undefined) clearTimeout(pendingTap);
        pendingTap = undefined;
    }

    function reset() {
        cancelTap();
        origin = anchor = undefined;
        if (hideBadge !== undefined) clearTimeout(hideBadge);
        badge.hidden = true;
        if (factor === 1) return;
        factor = 1;
        frame.classList.remove("desktop-zoom");
        display.autoscale(frame.clientWidth, frame.clientHeight);
        redraw();
    }

    // Keep the same desktop point under the pinch as the canvas grows.
    function pinch(start, ratio, pad) {
        if (!display.scale || !frame.clientWidth || !frame.clientHeight) return;
        if (start !== origin) {
            origin = start;
            const bounds = frame.getBoundingClientRect();
            const rect = canvas.getBoundingClientRect();
            let { x, y } = start;
            if (pad) {
                const area = pad.getBoundingClientRect();
                x = bounds.left + (x - area.left) * bounds.width / area.width;
                y = bounds.top + (y - area.top) * bounds.height / area.height;
            }
            x = clamp(x, rect.left, rect.right);
            y = clamp(y, rect.top, rect.bottom);
            anchor = {
                factor, scale: display.scale / factor,
                x: x - bounds.left, y: y - bounds.top,
                u: (x - rect.left) / rect.width, v: (y - rect.top) / rect.height,
            };
        }
        factor = clamp(anchor.factor * ratio, 1, 3);
        frame.classList.toggle("desktop-zoom", factor > 1);
        display.scale = anchor.scale * factor;
        const rect = canvas.getBoundingClientRect();
        frame.scrollLeft = anchor.u * rect.width - anchor.x;
        frame.scrollTop = anchor.v * rect.height - anchor.y;
        announce();
        redraw();
    }

    // A pinch away from the cursor must not leave the next tap targeting a hidden window.
    function visiblePointer(pointer) {
        if (factor === 1) return pointer;
        const bounds = frame.getBoundingClientRect();
        const rect = canvas.getBoundingClientRect();
        const x = rect.left + pointer.x * (rect.width - 1);
        const y = rect.top + pointer.y * (rect.height - 1);
        if (x >= bounds.left && x < bounds.right && y >= bounds.top && y < bounds.bottom) return pointer;
        return {
            x: (bounds.left + bounds.width / 2 - rect.left) / rect.width,
            y: (bounds.top + bounds.height / 2 - rect.top) / rect.height,
        };
    }

    function follow({ clientX, clientY }) {
        if (factor === 1) return;
        const bounds = frame.getBoundingClientRect();
        const margin = 32;
        frame.scrollLeft += clientX - clamp(clientX, bounds.left + margin, bounds.right - margin);
        frame.scrollTop += clientY - clamp(clientY, bounds.top + margin, bounds.bottom - margin);
    }

    // Delay only a zoomed two-finger right-click so a reset never clicks the Mac.
    function tap(rightClick) {
        if (pendingTap !== undefined) {
            reset();
            announce();
        } else {
            pendingTap = setTimeout(() => {
                pendingTap = undefined;
                rightClick();
            }, 300);
        }
    }

    return { pinch, visiblePointer, follow, tap, reset, cancelTap, get active() { return factor > 1; } };
}
