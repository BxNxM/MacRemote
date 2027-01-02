// Convert parallel two-finger movement to discrete VNC wheel steps.
const threshold = 8;
const pixelsPerStep = { x: 12, y: 6 };
const maxDistance = 48;

function pair(touches, time) {
    const [a, b] = touches;
    return {
        x: (a.clientX + b.clientX) / 2,
        y: (a.clientY + b.clientY) / 2,
        span: Math.hypot(a.clientX - b.clientX, a.clientY - b.clientY),
        first: { id: a.identifier, x: a.clientX, y: a.clientY },
        second: { x: b.clientX, y: b.clientY },
        time,
    };
}

export function createScroll(sendStep, zoom) {
    let previous, axis, frame, pinching;
    let velocity = 0, remainder = 0;

    function cancel() {
        if (frame !== undefined) cancelAnimationFrame(frame);
        frame = previous = axis = undefined;
        pinching = false;
        velocity = remainder = 0;
    }

    function start(touches, time) {
        cancel();
        if (touches.length === 2) previous = pair(touches, time);
    }

    function advance(distance) {
        // Bound bursts after delayed events and keep fractional motion between frames.
        const step = pixelsPerStep[axis];
        remainder += Math.max(-maxDistance, Math.min(maxDistance, distance));
        while (Math.abs(remainder) >= step) {
            const direction = Math.sign(remainder);
            sendStep(axis, direction);
            remainder -= direction * step;
        }
    }

    function move(touches, time) {
        if (!previous || touches.length !== 2) return;
        const next = pair(touches, time);
        if (!axis) {
            const a = touches[0].identifier === previous.first.id ? touches[0] : touches[1];
            const b = a === touches[0] ? touches[1] : touches[0];
            const parallel = (a.clientX - previous.first.x) * (b.clientX - previous.second.x)
                           + (a.clientY - previous.first.y) * (b.clientY - previous.second.y);
            const dx = Math.abs(next.x - previous.x), dy = Math.abs(next.y - previous.y);
            const distance = Math.max(dx, dy);
            const spread = Math.abs(next.span - previous.span);
            if (pinching || (spread >= threshold && (parallel <= 0 || spread >= distance))) {
                pinching = true;
                zoom(previous, next.span / Math.max(1, previous.span));
                return;
            }
            // Wait for both fingers before treating a staggered pinch as scrolling.
            if (parallel <= 0 || distance < threshold) return;
            axis = dx > dy ? "x" : "y";
            // Both axes still start with one step at the same touch threshold.
            remainder = Math.sign(next[axis] - previous[axis]) * (pixelsPerStep[axis] - threshold);
        }
        const delta = next[axis] - previous[axis];
        const elapsed = Math.max(8, time - previous.time);
        previous = next;
        const speed = delta / elapsed;
        if (velocity * speed < 0) velocity = remainder = 0;
        velocity += (speed - velocity) * Math.min(1, elapsed / 40);
        const gain = Math.min(1.75, 1 + Math.max(0, Math.abs(velocity) - 0.3) * 0.6);
        advance(delta * gain);
    }

    function end(time) {
        if (!previous) return;
        const released = previous.time;
        previous = undefined;
        if (!axis || time - released > 70 || Math.abs(velocity) < 0.35 ||
            window.matchMedia?.("(prefers-reduced-motion: reduce)").matches) return;

        let last = time;
        velocity = Math.max(-1.5, Math.min(1.5, velocity));
        function glide(now) {
            frame = undefined;
            if (now - last > 80 || document.hidden) return;
            const elapsed = Math.max(0, now - last);
            last = now;
            const decay = Math.exp(-elapsed / 110);
            advance(velocity * 110 * (1 - decay));
            velocity *= decay;
            if (Math.abs(velocity) > 0.08) frame = requestAnimationFrame(glide);
        }
        frame = requestAnimationFrame(glide);
    }

    return { start, move, end, cancel, get claimed() { return !!axis || pinching; } };
}
