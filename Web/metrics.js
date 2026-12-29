// noVNC can split one update across many messages and queue image decoding.
export function monitorStream(rfb, socket) {
    const dataRect = rfb._handleDataRect;
    const update = rfb._framebufferUpdate;
    const display = rfb._display;
    let start = performance.now();
    let bytes = 0, frames = 0, visible = false;

    function receive(event) {
        if (typeof event.data !== "string") bytes += event.data.byteLength;
    }

    rfb._handleDataRect = function () {
        const done = dataRect.call(this);
        if (done && !visible) {
            const { x, y, width, height } = this._FBU;
            const view = display._viewportLoc;
            visible = x < view.x + view.w && x + width > view.x &&
                      y < view.y + view.h && y + height > view.y;
        }
        return done;
    };

    rfb._framebufferUpdate = function () {
        if (!update.call(this)) return false;
        if (visible) {
            visible = false;
            if (display.pending()) display.flush().then(() => frames++);
            else frames++;
        }
        return true;
    };

    function report() {
        const now = performance.now();
        const seconds = (now - start) / 1000;
        const { w, h } = display._viewportLoc;
        const active = !document.hidden && socket.readyState === 1 && socket.bufferedAmount < 4096;
        if (active && seconds > 0 && seconds < 3 && w && h) {
            const fps = frames ? Math.max(1, Math.round(frames / seconds)) : 0;
            const bps = Math.round(bytes * 8 / seconds);
            socket.send(JSON.stringify({ stats: { fps, bps } }));
        }
        start = now;
        bytes = frames = 0;
    }

    socket.addEventListener("message", receive, true);
    const timer = setInterval(report, 1000);
    return () => {
        clearInterval(timer);
        socket.removeEventListener("message", receive, true);
        rfb._handleDataRect = dataRect;
        rfb._framebufferUpdate = update;
    };
}
