/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The QR code for the Flutter build's HTTPS address, so a phone scans it rather than typing it
// (docs/backlog/https-setup.md → "Getting to the app: a QR code"). One encoding for the web app's
// Settings, the desktop app's window and the server's `--qr-code`; Flutter draws its own with
// Dart's `qr` package (clients/flutter/lib/src/https/qr_code_view.dart). Here rather than under
// server/ because the desktop app's main process draws it too, and must not load server modules
// before the server starts (electron/main.ts → `startApp`).

import qrcode from "qrcode-generator";

// The light border readers need around a code, in modules. The standard asks for four.
const QUIET_ZONE = 4;

function darkModules(text: string): boolean[][] {
  // Medium error correction, which most generators default to: a smudged or glaring screen still
  // scans, and an address stays a small code.
  const code = qrcode(0, "M");
  code.addData(text);
  code.make();
  const count = code.getModuleCount();
  return Array.from({ length: count }, (_, row) =>
    Array.from({ length: count }, (_, col) => code.isDark(row, col)),
  );
}

/** The code's dark modules as SVG path data, in a square `size` units across, quiet zone included. */
export function qrCodePath(text: string): { size: number; d: string } {
  const modules = darkModules(text);
  let d = "";
  modules.forEach((cells, row) =>
    cells.forEach((dark, col) => {
      if (dark) d += `M${col + QUIET_ZONE} ${row + QUIET_ZONE}h1v1h-1z`;
    }),
  );
  return { size: modules.length + 2 * QUIET_ZONE, d };
}

/** A standalone SVG of the code: dark on white whatever the page's theme, as readers expect. */
export function qrCodeSvg(text: string): string {
  const { size, d } = qrCodePath(text);
  return (
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${size} ${size}" shape-rendering="crispEdges">` +
    `<rect width="${size}" height="${size}" fill="#fff"/><path d="${d}" fill="#000"/></svg>`
  );
}

/**
 * The code for a terminal, two rows of modules to a line in half blocks, so it is about square.
 * The colors are set rather than left to the terminal: on a dark terminal, blocks drawn in its
 * own text color would make a light-on-dark code, which many phone cameras do not read.
 */
export function qrCodeForTerminal(text: string): string {
  const modules = darkModules(text);
  const width = modules.length + 2 * QUIET_ZONE;
  const light = Array<boolean>(width).fill(false);
  const rows = [
    ...Array.from({ length: QUIET_ZONE }, () => light),
    ...modules.map((cells) => [
      ...light.slice(0, QUIET_ZONE),
      ...cells,
      ...light.slice(0, QUIET_ZONE),
    ]),
    ...Array.from({ length: QUIET_ZONE }, () => light),
  ];
  const lines: string[] = [];
  for (let row = 0; row < rows.length; row += 2) {
    const top = rows[row];
    const bottom = rows[row + 1] ?? light;
    const cells = top.map((dark, col) =>
      dark ? (bottom[col] ? "█" : "▀") : bottom[col] ? "▄" : " ",
    );
    // Black on bright white.
    lines.push(`\x1b[30;107m${cells.join("")}\x1b[0m`);
  }
  return lines.join("\n") + "\n";
}
