#!/usr/bin/gjs
// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510
//
// Where exactly is this colour in this frame? tools/nested.sh uses it for the
// one thing a whole-window sha cannot say: the workspace pill that carries the
// accent colour moved to another slot. The colour is not invented here — it is
// the `accent` token of shell/Theme.qml, the design's own source of truth,
// and the region is the bar band the nested compositor reported for itself.
//
// GdkPixbuf is the image reader the UI already paints with, so this adds no
// dependency to the repo, and gjs is already a
// prerequisite of the gate.
//
// argv: <png> <6 hex digits> [x y width height] — the region is in pixels of
// the file, and an absent region means the whole frame.
const { GdkPixbuf } = imports.gi;

const [path, hex, rx, ry, rw, rh] = ARGV;
if (!path || !/^[0-9a-fA-F]{6}$/.test(hex || "")) {
    printerr("usage: pill-scan.gjs <png> <rrggbb> [x y w h]");
    imports.system.exit(2);
}
const want = [
    parseInt(hex.slice(0, 2), 16),
    parseInt(hex.slice(2, 4), 16),
    parseInt(hex.slice(4, 6), 16),
];

let pb;
try {
    pb = GdkPixbuf.Pixbuf.new_from_file(path);
} catch (e) {
    printerr(`cannot read ${path}: ${e.message}`);
    imports.system.exit(2);
}

const channels = pb.get_n_channels();
const stride = pb.get_rowstride();
const px = pb.get_pixels();
const x0 = rx === undefined ? 0 : Math.max(0, parseInt(rx, 10));
const y0 = ry === undefined ? 0 : Math.max(0, parseInt(ry, 10));
const x1 = rw === undefined ? pb.get_width() : Math.min(pb.get_width(), x0 + parseInt(rw, 10));
const y1 = rh === undefined ? pb.get_height() : Math.min(pb.get_height(), y0 + parseInt(rh, 10));

let count = 0;
let minx = 0;
let miny = 0;
let maxx = -1;
let maxy = -1;
for (let y = y0; y < y1; y++) {
    const row = y * stride;
    for (let x = x0; x < x1; x++) {
        const i = row + x * channels;
        if (px[i] === want[0] && px[i + 1] === want[1] && px[i + 2] === want[2]) {
            count++;
            if (count === 1) {
                minx = maxx = x;
                miny = maxy = y;
            } else {
                if (x < minx) minx = x;
                if (x > maxx) maxx = x;
                if (y < miny) miny = y;
                if (y > maxy) maxy = y;
            }
        }
    }
}

const box = count ? `${minx},${miny} ${maxx - minx + 1}x${maxy - miny + 1}` : "none";
print(`count=${count} bbox=${box}`);
