/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Requests to a Caddy admin interface on this machine: the bundled Caddy's
// socket (`bundledAdminSocket`), or a household's own Caddy on
// CADDY_ADMIN_ADDRESS.
//
// Through node:http rather than fetch: fetch sends `Sec-Fetch-Mode: cors`, as a browser would,
// and Caddy refuses any admin request that carries it (403, "client is not allowed to access from
// origin"), which is how it keeps web pages from reaching its admin interface.

import http from "http";

import { CADDY_ADMIN_ADDRESS } from "./caddy";

const TIMEOUT_MS = 1000;

export type AdminAnswer = { status: number; body: string };

/**
 * Caddy's answer, or undefined when nothing answers. `socket` is the bundled
 * Caddy's admin socket; without it the request goes to CADDY_ADMIN_ADDRESS.
 */
export function caddyAdmin(
  method: "GET" | "POST",
  path: string,
  socket?: string,
): Promise<AdminAnswer | undefined> {
  return new Promise((resolve) => {
    const request = http.request(
      socket ? `http://localhost${path}` : `http://${CADDY_ADMIN_ADDRESS}${path}`,
      { method, timeout: TIMEOUT_MS, ...(socket ? { socketPath: socket } : {}) },
      (response) => {
        let body = "";
        response.setEncoding("utf8");
        response.on("data", (chunk: string) => (body += chunk));
        response.on("end", () => resolve({ status: response.statusCode ?? 0, body }));
        response.on("error", () => resolve(undefined));
      },
    );
    request.on("timeout", () => request.destroy());
    request.on("error", () => resolve(undefined));
    request.end();
  });
}
