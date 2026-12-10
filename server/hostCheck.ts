/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Answers only requests made to one of this server's own names (DNS
// rebinding). There is no login, so the household network is the boundary
// (docs/architecture.md → "Trust Model"), but a browser inside the network
// can be turned against it: a web page someone opens can point its own
// domain name at the server's address, and the browser then treats the page
// and the server as one site, letting the page read every answer. The only
// thing such a request cannot fake is the name it was made to, which arrives
// as `Host`.
//
// - An IP address is always answered: rebinding needs a domain name the
//   attacker controls, and a page loaded from an address is the server's own.
// - The names are the ones the server knows it has: `localhost`, its mDNS
//   name, the HTTPS names Caddy serves (which Caddy passes on as `Host`), the
//   machine's own name, and whatever ALLOWED_HOSTS lists for the rest, such
//   as a tailnet name.
// - The mDNS name and the machine's name are answered under both `.local` and
//   `.home.arpa`. Both are reserved for home networks (RFC 6762, RFC 8375), so
//   no one outside can register a name there to point at the server.
// - It runs before everything else, on the API and the web app's files alike,
//   and on the Flutter web build's port, because each answers the same API.

import type { NextFunction, Request, RequestHandler, Response } from "express";
import net from "net";
import os from "os";

import { isHostName, readHttpsSettings } from "./caddy";

/**
 * The names this server answers to, lower case. Throws when ALLOWED_HOSTS
 * holds something that is not a host name, with a message naming it, so a
 * mistyped setting stops the start rather than leaving the name refused.
 */
export function allowedHostNames(env: NodeJS.ProcessEnv = process.env): Set<string> {
  const mdnsName = env.MDNS_NAME || "mytv";
  const names = ["localhost", `${mdnsName}.local`, `${mdnsName}.home.arpa`];
  // A malformed HTTPS setting keeps Caddy from starting (server/bundledCaddy.ts),
  // so its names reach nothing and are left out rather than stopping the server.
  try {
    names.push(...readHttpsSettings(env).names);
  } catch {}
  const machine = os.hostname();
  if (isHostName(machine)) names.push(machine, `${machine}.local`, `${machine}.home.arpa`);
  for (const name of (env.ALLOWED_HOSTS ?? "").split(/[\s,]+/).filter(Boolean)) {
    if (!isHostName(name)) {
      throw new Error(
        `ALLOWED_HOSTS gives "${name}", which is not a host name. List names such as mytv.example.ts.net, separated by commas, without https:// or a port.`,
      );
    }
    names.push(name);
  }
  return new Set(names.map((name) => name.toLowerCase()));
}

/** The name in a `Host` header, lower case, without its port, brackets or a final dot. */
export function hostNameOf(header: string): string {
  let name = header.trim().toLowerCase();
  if (name.startsWith("[")) {
    name = name.slice(1, name.indexOf("]") === -1 ? undefined : name.indexOf("]"));
  } else if (name.split(":").length === 2) {
    name = name.slice(0, name.indexOf(":"));
  }
  return name.endsWith(".") ? name.slice(0, -1) : name;
}

export function refuseOtherHost(allowed: Set<string>): RequestHandler {
  return (req: Request, res: Response, next: NextFunction) => {
    const header = req.get("host") ?? "";
    const name = hostNameOf(header);
    if (name && (net.isIP(name) !== 0 || allowed.has(name))) return next();
    const error = name
      ? `This MyTV server doesn't answer to the name "${name}". If that is how you reach it, add ${name} to ALLOWED_HOSTS in the server's settings and restart it.`
      : "This request doesn't say which server it is for.";
    res.status(403).setHeader("X-Content-Type-Options", "nosniff");
    if (req.path.toLowerCase().startsWith("/api/")) return res.json({ error });
    return res.type("text/plain").send(error);
  };
}
