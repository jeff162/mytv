/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Travel mode (MYTV_TRAVEL_MODE=true) keeps MyTV off the network it is on, for a laptop that runs the
// household's server and is taken away from home. There is no login, so on someone else's Wi-Fi
// anyone could otherwise open the library and change it. The server answers only on 127.0.0.1, is
// not announced over mDNS, does not start the bundled Caddy (which would pass requests from the
// network on to it), and offers no address for setting up a device. TMDB and the browser on this
// computer work as usual. It is read at startup, like the settings it overrides.

export function isTravelMode(env: NodeJS.ProcessEnv = process.env): boolean {
  return env.MYTV_TRAVEL_MODE?.trim().toLowerCase() === "true";
}
