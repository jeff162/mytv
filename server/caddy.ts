/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// MyTV's Caddy config, built from `.env` (docs/architecture.md → "HTTPS
// through Caddy").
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

import path from "path";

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

export function isHostName(name: string): boolean {
  return HOST_NAME.test(name);
}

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
  if (!isHostName(name)) {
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

// The admin interface of a Caddy the household runs itself: Caddy's default.
// The bundled Caddy's is its own (`bundledAdmin`).
export const CADDY_ADMIN_ADDRESS = "localhost:2019";

// The longest path a Unix socket can have: the address holds 104 bytes on
// macOS and 108 on Linux, ending in a zero byte.
const MAX_SOCKET_PATH_BYTES = 103;

/** Where a Caddy admin interface on this machine answers. */
export type CaddyAdminAddress = { socketPath: string } | { host: string };

/**
 * How the server learns about the Caddy serving MyTV's sites: its admin
 * interface, or, for the bundled Caddy on Windows, which has none, the data
 * folder MyTV gave it (`bundledAdmin`).
 */
export type CaddyLink = { admin: CaddyAdminAddress } | { storageDir: string };

export type BundledAdmin = {
  /** The Caddyfile's `admin` value. */
  listen: string;
  address: CaddyAdminAddress;
  /** For the log. */
  label: string;
};

/**
 * The bundled Caddy's admin interface, or null when it has none. Whoever
 * reaches it can reconfigure Caddy, including having it issue a certificate
 * for any name from the authority devices trust, so only the server's user
 * may.
 *
 * - A socket in the folder that holds Caddy's data, readable only by the
 *   server's user. Each installation's Caddy has its own, so several
 *   installations on one machine each run theirs. Throws when that folder's
 *   path is too long for a socket.
 * - None on Windows (`admin off`). Caddy listens on a Unix socket there, but
 *   Node can reach only named pipes, and a port on 127.0.0.1 would be open to
 *   every program and every account on the machine. The server needs no
 *   admin interface for the Caddy it runs itself: it reads the root
 *   certificate from Caddy's data folder, knows the sites from the config it
 *   wrote, and stops a Caddy left running by its process id
 *   (server/bundledCaddy.ts).
 */
export function bundledAdmin(storageDir: string, platform = process.platform): BundledAdmin | null {
  if (platform === "win32") return null;
  const socket = path.join(storageDir, "admin.sock");
  if (Buffer.byteLength(socket) > MAX_SOCKET_PATH_BYTES) {
    throw new Error(
      `Caddy's admin socket would be ${socket}, longer than the ${MAX_SOCKET_PATH_BYTES} bytes a socket's path can have. Keep the database (DB_NAME) in a folder with a shorter path.`,
    );
  }
  return { listen: `unix/${socket}|0600`, address: { socketPath: socket }, label: socket };
}

/** The addresses devices use for an HTTPS port, as "https://a:port or https://b:port". */
export function httpsUrls(settings: HttpsSettings, httpsPort: number): string {
  return settings.names.map((name) => `https://${name}:${httpsPort}`).join(" or ");
}

// `tls internal` has Caddy issue the certificates from its own authority,
// since no public one issues for `home.arpa` or `.local`. One site block
// serves every name, so each app has one block per port. The upstreams are
// 127.0.0.1, the address the server binds (it listens on IPv4 only).
// localhost also works, but it can resolve to `::1` first, and then Caddy
// waits for that attempt to fail before falling back to IPv4.
function sites(settings: HttpsSettings): string[] {
  const addresses = (httpsPort: number) =>
    settings.names.map((name) => `${name}:${httpsPort}`).join(", ");
  const site = (httpsPort: number, upstream: number) =>
    [
      `${addresses(httpsPort)} {`,
      "\ttls internal",
      `\treverse_proxy 127.0.0.1:${upstream}`,
      "}",
    ].join("\n");
  const { httpsPort } = settings;
  return [
    `# The phone app (install from here): ${httpsUrls(settings, settings.flutterWebHttpsPort)}`,
    ...(httpsPort !== null ? [`# The web app: ${httpsUrls(settings, httpsPort)}`] : []),
    "",
    site(settings.flutterWebHttpsPort, settings.flutterWebPort),
    "",
    ...(httpsPort !== null ? [site(httpsPort, settings.port), ""] : []),
  ];
}

// What `--caddyfile` prints: the sites alone, for a household's own Caddy,
// whose global options are its own.
export function buildCaddyfile(settings: HttpsSettings): string {
  return [
    "# MyTV's Caddyfile, printed by `--caddyfile` from the server's .env.",
    "# Change the settings there and print it again rather than editing it.",
    ...sites(settings),
  ].join("\n");
}

// The config of the Caddy the server runs itself (server/bundledCaddy.ts):
// the same sites, after global options that suit only a Caddy MyTV owns.
//
// - `admin`: the address `bundledAdmin` gives, since whoever reaches it can
//   reconfigure Caddy, or `off` where it gives none (Windows).
// - `persist_config off`: the config is written at every start, so the copy
//   Caddy would otherwise save in its own config folder, outside MyTV's
//   data, is only clutter.
// - `skip_install_trust`: the phones need to trust Caddy's root, not this
//   machine, and adding it to the machine's store needs root or an
//   administrator.
// - `auto_https disable_redirects`: otherwise Caddy also listens on port 80
//   to redirect HTTP to HTTPS, which a process that is not root cannot open
//   on Linux, and which addresses with a port do not use.
// - `storage`: Caddy's authority and certificates in MyTV's data folder, so
//   they move with the database (a new authority means every device has to
//   install a new certificate). In backquotes, Caddyfile's raw string, since
//   a Windows path holds backslashes and often spaces.
// - `log` at WARN: Caddy notes every start and certificate at INFO, which
//   would bury the server's own log; the server says itself when Caddy is up.
export function buildBundledCaddyfile(
  settings: HttpsSettings,
  storageDir: string,
  platform = process.platform,
): string {
  if (storageDir.includes("`")) {
    throw new Error(`Caddy cannot keep its data in ${storageDir}, whose name holds a backquote.`);
  }
  const admin = bundledAdmin(storageDir, platform);
  return [
    "# Written by MyTV each time it starts Caddy, from the server's .env.",
    "# Change the settings there: changes made here are replaced.",
    "{",
    admin ? `\tadmin \`${admin.listen}\`` : "\tadmin off",
    "\tpersist_config off",
    "\tskip_install_trust",
    "\tauto_https disable_redirects",
    `\tstorage file_system \`${storageDir}\``,
    "\tlog {",
    "\t\tlevel WARN",
    "\t}",
    "}",
    "",
    ...sites(settings),
  ].join("\n");
}
