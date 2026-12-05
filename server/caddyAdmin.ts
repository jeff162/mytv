/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Requests to a Caddy admin interface on this machine: the bundled Caddy's
// (`bundledAdmin`), or a household's own Caddy on CADDY_ADMIN_ADDRESS.
//
// Through node:http rather than fetch: fetch sends `Sec-Fetch-Mode: cors`, as a browser would,
// and Caddy refuses any admin request that carries it (403, "client is not allowed to access from
// origin"), which is how it keeps web pages from reaching its admin interface.

import http from "http";

import { CADDY_ADMIN_ADDRESS, type CaddyAdminAddress } from "./caddy";

const TIMEOUT_MS = 1000;

export type AdminAnswer = { status: number; body: string };

/**
 * Caddy's answer, or undefined when nothing answers. Without `admin` the
 * request goes to CADDY_ADMIN_ADDRESS.
 */
export function caddyAdmin(
  method: "GET" | "POST",
  path: string,
  admin: CaddyAdminAddress = { host: CADDY_ADMIN_ADDRESS },
): Promise<AdminAnswer | undefined> {
  return new Promise((resolve) => {
    const request = http.request(
      "socketPath" in admin ? `http://localhost${path}` : `http://${admin.host}${path}`,
      {
        method,
        timeout: TIMEOUT_MS,
        ...("socketPath" in admin ? { socketPath: admin.socketPath } : {}),
      },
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
