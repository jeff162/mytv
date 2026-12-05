/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// MyTV's Caddy config, built from `.env` (docs/backlog/server-packages.md →
// "Caddy's config comes from .env").
//
// - The HTTPS name and ports are settings rather than typed into a
//   hand-written Caddyfile, because the name Caddy issues its certificate for
//   must be the one devices are given, and a mismatch fails on the device
//   with nothing on screen to say why.
// - This is the one place that decides what the config looks like:
//   `--caddyfile` prints it, and the desktop app writes its bundled Caddy's
//   config with the same function, so the two setups cannot drift apart.
// - Kept free of the database and the rest of the server, so the command line
//   and the Electron main process can load it without opening `mytv.db`.

import { DEFAULT_FLUTTER_WEB_PORT } from "./flutterWeb";

// The household port layout (server/flutterWeb.ts): the two ports a firewall
// lets in are 3000, the web app over plain HTTP, and 3001, Caddy serving the
// Flutter build over HTTPS. 3003 is the Flutter build's plain-HTTP port,
// which only Caddy connects to.
//
// The web app has no HTTPS port unless HTTPS_PORT sets one. Desktops use it
// in a browser over plain HTTP, which loses only the service worker (opening
// while the server is unreachable, installing it as an app); a computer that
// wants those installs the Flutter build, as a phone does. A household may
// still give the web app HTTPS, and then has to trust Caddy's certificate on
// each computer that uses it.
export const DEFAULT_PORT = 3000;
export const DEFAULT_FLUTTER_WEB_HTTPS_PORT = 3001;

export type HttpsSettings = {
  // The names devices use and Caddy issues certificates for: the server's
  // mDNS name (`<MDNS_NAME>.local`), and the name of its DNS record.
  names: string[];
  // The web app's HTTPS port, or null for none.
  httpsPort: number | null;
  flutterWebHttpsPort: number;
  // Where Caddy forwards: the server's own plain-HTTP ports.
  port: number;
  flutterWebPort: number;
};

// A DNS name or IPv4 address, without a scheme, port or path.
const HOST_NAME = /^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*$/i;

// Unlike the server's own `Number(PORT) || 3000`, a value that does not parse
// is an error rather than a quiet fallback to the default: a Caddyfile for a
// port the household did not choose gives devices the wrong address.
function readPort(env: NodeJS.ProcessEnv, key: string, fallback: number): number;
function readPort(env: NodeJS.ProcessEnv, key: string, fallback: null): number | null;
function readPort(env: NodeJS.ProcessEnv, key: string, fallback: number | null): number | null {
  const raw = env[key]?.trim();
  if (!raw) return fallback;
  const port = Number(raw);
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    throw new Error(`${key} must be a port number from 1 to 65535, not "${raw}".`);
  }
  return port;
}

function checkName(name: string, source: string): string {
  if (!HOST_NAME.test(name)) {
    throw new Error(
      `${source} gives "${name}", which is not a host name. Use a name such as mytv.home.arpa, without https:// or a port.`,
    );
  }
  return name;
}

// Both names, because each works where the other does not: `.local`
// resolves on the home network with no DNS record, and the DNS name also
// resolves over a tailnet. HTTPS_NAME sets the DNS name for a household whose
// record does not follow MDNS_NAME.
//
// Throws when a setting is malformed, with a message naming it.
export function readHttpsSettings(env: NodeJS.ProcessEnv = process.env): HttpsSettings {
  const mdnsName = env.MDNS_NAME || "mytv";
  const local = checkName(`${mdnsName}.local`, "MDNS_NAME");
  const configured = env.HTTPS_NAME?.trim();
  const dns = configured
    ? checkName(configured, "HTTPS_NAME")
    : checkName(`${mdnsName}.home.arpa`, "MDNS_NAME");
  return {
    names: [...new Set([local, dns])],
    httpsPort: readPort(env, "HTTPS_PORT", null),
    flutterWebHttpsPort: readPort(env, "FLUTTER_WEB_HTTPS_PORT", DEFAULT_FLUTTER_WEB_HTTPS_PORT),
    port: readPort(env, "PORT", DEFAULT_PORT),
    flutterWebPort: readPort(env, "FLUTTER_WEB_PORT", DEFAULT_FLUTTER_WEB_PORT),
  };
}

// `tls internal` has Caddy issue the certificates from its own authority,
// since no public one issues for `home.arpa` or `.local`. One site block
// serves every name, so each app has one block per port. The upstreams are
// 127.0.0.1, the address the server binds (it listens on IPv4 only).
// localhost also works, but it can resolve to `::1` first, and then Caddy
// waits for that attempt to fail before falling back to IPv4.
export function buildCaddyfile(settings: HttpsSettings): string {
  const addresses = (httpsPort: number) =>
    settings.names.map((name) => `${name}:${httpsPort}`).join(", ");
  const urls = (httpsPort: number) =>
    settings.names.map((name) => `https://${name}:${httpsPort}`).join(" or ");
  const site = (httpsPort: number, upstream: number) =>
    [
      `${addresses(httpsPort)} {`,
      "\ttls internal",
      `\treverse_proxy 127.0.0.1:${upstream}`,
      "}",
    ].join("\n");
  const { httpsPort } = settings;
  return [
    "# MyTV's Caddyfile, printed by `--caddyfile` from the server's .env.",
    "# Change the settings there and print it again rather than editing it.",
    `# The phone app (install from here): ${urls(settings.flutterWebHttpsPort)}`,
    ...(httpsPort !== null ? [`# The web app: ${urls(httpsPort)}`] : []),
    "",
    site(settings.flutterWebHttpsPort, settings.flutterWebPort),
    "",
    ...(httpsPort !== null ? [site(httpsPort, settings.port), ""] : []),
  ].join("\n");
}
