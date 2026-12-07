/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// What the server learns from Caddy for setting up devices (docs/architecture.md → "Local App
// Hosting"): the root certificate each device installs, and the address of the Flutter build's
// HTTPS site that devices are given.
//
// - Asked of Caddy's admin interface rather than read from its data folder or `.env`, because what
//   Caddy is running is the truth: a household's own Caddy may serve other names or another port
//   than `--caddyfile` printed, and MyTV needs no permission to read Caddy's files.
// - Kept free of the database, so `--certificate-fingerprint` runs before anything opens it.

import crypto from "crypto";
import dns from "dns";
import fs from "fs";
import os from "os";
import path from "path";

import { isHostName, type CaddyLink, type HttpsSettings } from "./caddy";
import { caddyAdmin } from "./caddyAdmin";

// A DNS server that does not answer leaves a lookup waiting far longer than a page should.
const LOOKUP_TIMEOUT_MS = 2000;

export type RootCertificate = {
  /** The certificate alone, as PEM. */
  pem: string;
  /** Its subject's common name, which devices list it under. */
  name: string;
  sha256: string;
  /** What Windows shows, as its Thumbprint. */
  sha1: string;
  expires: Date;
};

// Where Caddy's file storage keeps the root certificate of its built-in authority, `local`.
const ROOT_CERTIFICATE_FILE = path.join("pki", "authorities", "local", "root.crt");

/**
 * The root certificate of Caddy's built-in authority (`tls internal`), or null when Caddy does not
 * answer or has no such authority yet (it makes one when a site first uses it). Asked of Caddy's
 * admin interface, or read from its data folder for the bundled Caddy on Windows, which has none.
 */
export async function readRootCertificate(link: CaddyLink): Promise<RootCertificate | null> {
  if ("storageDir" in link) {
    try {
      const file = path.join(link.storageDir, ROOT_CERTIFICATE_FILE);
      return parseRootCertificate(await fs.promises.readFile(file, "utf8"));
    } catch {
      return null;
    }
  }
  const answer = await caddyAdmin("GET", "/pki/ca/local", link.admin);
  if (answer?.status !== 200) return null;
  try {
    const { root_certificate: pem } = JSON.parse(answer.body) as { root_certificate?: unknown };
    return typeof pem === "string" ? parseRootCertificate(pem) : null;
  } catch {
    return null;
  }
}

// Only a self-signed CA certificate is returned, since it is handed to devices to trust: anything
// else is refused rather than passed on.
function parseRootCertificate(pem: string): RootCertificate | null {
  try {
    const certificate = new crypto.X509Certificate(pem);
    if (
      !certificate.ca ||
      !certificate.checkIssued(certificate) ||
      !certificate.verify(certificate.publicKey)
    ) {
      return null;
    }
    const commonName = certificate.subject
      .split("\n")
      .find((part) => part.startsWith("CN="))
      ?.slice("CN=".length);
    return {
      pem: certificate.toString(),
      name: commonName ?? certificate.subject,
      sha256: certificate.fingerprint256,
      sha1: certificate.fingerprint,
      expires: new Date(certificate.validTo),
    };
  } catch {
    return null;
  }
}

const hexOnly = (value: string) => value.replace(/[^0-9a-f]/gi, "").toUpperCase();

/**
 * Whether a fingerprint copied off a device is the certificate's: true, false, or null when what
 * was given is not a whole SHA-256 or SHA-1 fingerprint. Devices differ in case and separators (an
 * iPhone shows lowercase pairs with spaces), so only the hex digits are compared.
 */
export function fingerprintMatches(
  given: string,
  certificate: Pick<RootCertificate, "sha256" | "sha1">,
): boolean | null {
  const digits = hexOnly(given);
  const known = [certificate.sha256, certificate.sha1].map(hexOnly).filter(Boolean);
  if (!known.some((value) => value.length === digits.length)) return null;
  return known.includes(digits);
}

/** An HTTPS site: the names it answers on, and its port. */
export type HttpsSite = { names: string[]; port: number };

// Caddy's JSON config, as far as it is read here.
type Handler = { handler?: string; routes?: Route[]; upstreams?: { dial?: string }[] };
type Route = { match?: { host?: string[] }[]; handle?: Handler[] };
type Server = {
  listen?: string[];
  routes?: Route[];
  tls_connection_policies?: unknown[];
  automatic_https?: { disable?: boolean; skip?: string[] };
};
type CaddyConfig = { apps?: { http?: { http_port?: number; servers?: Record<string, Server> } } };

// MyTV listens on 127.0.0.1 only, so only a Caddy on this machine can forward to it.
const LOOPBACK_HOSTS = new Set(["", "127.0.0.1", "localhost", "[::1]"]);

function dialsPort(dial: string | undefined, port: number): boolean {
  const match = /^(?:[a-z0-9]+\/)?(\[[^\]]*\]|[^:]*):(\d+)$/i.exec(dial ?? "");
  return !!match && Number(match[2]) === port && LOOPBACK_HOSTS.has(match[1].toLowerCase());
}

// The host names of the route that forwards to `port`, from the innermost route that names any,
// or null when no route forwards there.
function hostsForwardingTo(routes: Route[], port: number, outer: string[]): string[] | null {
  for (const route of routes) {
    const own = (route.match ?? []).flatMap((set) => set.host ?? []);
    const hosts = own.length ? own : outer;
    for (const handler of route.handle ?? []) {
      if (handler.handler === "reverse_proxy") {
        if (handler.upstreams?.some((upstream) => dialsPort(upstream.dial, port))) return hosts;
      } else if (handler.handler === "subroute") {
        const found = hostsForwardingTo(handler.routes ?? [], port, hosts);
        if (found) return found;
      }
    }
  }
  return null;
}

// A listener's port (":3001", "0.0.0.0:3001", "tcp/[::]:3001"), or null for a range or a socket.
function listenPort(address: string): number | null {
  const match = /:(\d+)$/.exec(address);
  return match ? Number(match[1]) : null;
}

/**
 * The HTTPS site in a Caddy config that forwards to `upstreamPort` on this machine, or null when
 * none does. Its names are empty when it matches any host.
 *
 * A site is HTTPS when its server has TLS set, or when Caddy's automatic HTTPS covers its names:
 * not turned off, not skipped for them, and not on Caddy's plain-HTTP port.
 */
export function siteForwardingTo(config: unknown, upstreamPort: number): HttpsSite | null {
  const http = (config as CaddyConfig | null)?.apps?.http;
  for (const server of Object.values(http?.servers ?? {})) {
    const port = (server.listen ?? []).map(listenPort).find((found) => found !== null);
    if (port === undefined) continue;
    const hosts = hostsForwardingTo(server.routes ?? [], upstreamPort, []);
    if (!hosts) continue;
    const names = hosts.filter(isHostName);
    if (server.tls_connection_policies) return { names, port };
    if (server.automatic_https?.disable || port === (http?.http_port ?? 80)) continue;
    const skipped = new Set(server.automatic_https?.skip ?? []);
    const covered = names.filter((name) => !skipped.has(name));
    if (covered.length) return { names: covered, port };
  }
  return null;
}

/**
 * The Flutter build's HTTPS site, from the config Caddy is running. When Caddy has no admin
 * interface or it does not answer (turned off, or Caddy in a container that does not expose it),
 * the site in `settings`, from which `--caddyfile` and the bundled Caddy's config are built. Null
 * when Caddy answers and none of its sites forwards to the Flutter build.
 */
export async function flutterWebSite(
  link: CaddyLink,
  settings: HttpsSettings,
): Promise<HttpsSite | null> {
  const answer = "admin" in link ? await caddyAdmin("GET", "/config/", link.admin) : undefined;
  if (!answer) return { names: settings.names, port: settings.flutterWebHttpsPort };
  if (answer.status !== 200) return null;
  let config: unknown;
  try {
    config = JSON.parse(answer.body);
  } catch {
    return null;
  }
  const site = siteForwardingTo(config, settings.flutterWebPort);
  if (!site) return null;
  return site.names.length ? site : { ...site, names: settings.names };
}

// The machine's addresses other than loopback, which a phone cannot reach.
function ownAddresses(): Set<string> {
  return new Set(
    Object.values(os.networkInterfaces())
      .flat()
      .filter((address) => address && !address.internal)
      .map((address) => address!.address),
  );
}

async function lookUp(name: string): Promise<string[]> {
  let timer: NodeJS.Timeout | undefined;
  try {
    const found = await Promise.race([
      dns.promises.lookup(name, { all: true }),
      new Promise<never>((_, reject) => {
        timer = setTimeout(() => reject(new Error("timed out")), LOOKUP_TIMEOUT_MS);
      }),
    ]);
    return found.map((entry) => entry.address.replace(/%.*$/, ""));
  } catch {
    return [];
  } finally {
    clearTimeout(timer);
  }
}

/**
 * The name devices are given, of those a site answers on. A DNS name (`.home.arpa`) needs a record
 * that most routers from an internet provider cannot make, but works over a tailnet too; the
 * `.local` name needs no setup. So the DNS name, when it resolves here to one of this machine's
 * addresses: the server uses the household's DNS, as the phones do. The `.local` name otherwise.
 */
export async function nameForDevices(
  names: string[],
  lookup: (name: string) => Promise<string[]> = lookUp,
  addresses: Set<string> = ownAddresses(),
): Promise<string | null> {
  const local = names.filter((name) => name.toLowerCase().endsWith(".local"));
  for (const name of names.filter((name) => !local.includes(name))) {
    if ((await lookup(name)).some((address) => addresses.has(address))) return name;
  }
  return local[0] ?? names[0] ?? null;
}

/** The address devices are given for the Flutter build, or null when Caddy serves it nowhere. */
export async function flutterWebUrl(
  link: CaddyLink,
  settings: HttpsSettings,
): Promise<string | null> {
  const site = await flutterWebSite(link, settings);
  const name = site && (await nameForDevices(site.names));
  if (!site || !name) return null;
  return site.port === 443 ? `https://${name}` : `https://${name}:${site.port}`;
}
