import RFB from "./novnc/core/rfb.js";

// When the Mac sends no pointer image, noVNC can show a stand-in (its "show_dot" setting).
// That is a dot of 3 pixels, too small for a phone, so draw an arrow instead.
const width = 16, height = 24;
const context = Object.assign(document.createElement("canvas"), { width, height }).getContext("2d");
const arrow = new Path2D("M1 1 V19 L5.5 15 L8.5 22 L11.5 20.7 L8.6 14 H14.5 Z");
context.fillStyle = "black";
context.fill(arrow);
context.strokeStyle = "white";
context.lineWidth = 1.5;
context.lineJoin = "round";
context.stroke(arrow);

RFB.cursors.dot = {
    rgbaPixels: context.getImageData(0, 0, width, height).data,
    w: width, h: height,
    hotx: 0, hoty: 0,
};
