/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Fetches the Caddy that MyTV's packages carry and the server runs (`npm run fetch:caddy`;
// docs/architecture.md → "Headless Linux server packages").
//
//   node scripts/fetchCaddy.js                       # this machine's platform
//   node scripts/fetchCaddy.js --platform linux --arch arm64
//
// It writes `build/caddy/<platform>-<arch>/` (Node's names: linux, darwin, win32; x64, arm64)
// holding the executable and Caddy's LICENSE. A checkout's server runs the one for its own
// machine from there (server/bundledCaddy.ts).
//
// - The version is pinned, and so is each download's SHA-512, copied from that release's
//   checksums file when the version was chosen. A checksums file fetched beside the download at
//   build time would come from the same place as the download and prove nothing about it.
// - Updating Caddy: change CADDY_VERSION, copy the six lines from the release's
//   `caddy_<version>_checksums.txt`, and run `npm run gen:caddy-notices`, since the Go modules
//   compiled into Caddy change with it. Fetching refuses a version whose notices were not
//   generated, because the packages would then carry another version's.

import { execFileSync } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

export const CADDY_VERSION = "2.11.9";

// From caddy_2.11.9_checksums.txt.
const SHA512 = {
  "caddy_2.11.9_linux_amd64.tar.gz":
    "0e85544340290a16ce4bfb76fe7d65e9de1bf3a6e67f5ccfff30b30d27ea4c73e078077b7bf3e58ae60b6b12e44327705287059c775bca5782e8ee85ea7edd75",
  "caddy_2.11.9_linux_arm64.tar.gz":
    "9e5e76d7888542924de2c25353ae87c5f77e2a22c5b1198633cae13688922282e05383d142599205c88d8d80eee5e967d291214d7abce4835329a191b20dd6e0",
  "caddy_2.11.9_mac_amd64.tar.gz":
    "c36155058098d916a2f3049be3ade6ccb0a1cb0cf3cb50ee8806ea67d5249e567cf053024a5a4d2d50df5ec338c84c52aae1dfb147dfc62cabe1574a36d39282",
  "caddy_2.11.9_mac_arm64.tar.gz":
    "166a8fdd183dc597ebe3a12d71e2e8eb313ab673ae8d3e286cb92bb0078d04233c23347543f7d7e8285b44136416e6718b0d106afe973de8ede4d81b6809c6bb",
  "caddy_2.11.9_windows_amd64.zip":
    "98753d5d42650383d00619ac70917a217141f9e92314185bf6c1b8b439cfcfdf8393da0ebb4675c8cb3b23d29a19aabe99dc5aca64fa1bfc3a1ba22509b06871",
  "caddy_2.11.9_windows_arm64.zip":
    "db5993910787c83ddb4b42b39c01d987b929f25bbf3b9a497090f2722ec96d140203c17ae8bbaceef2528195c31ebe8a52e043d25448e453b8e98153670eb9c8",
};

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
export const CADDY_BUILD_DIR = path.join(repoRoot, "build", "caddy");
export const CADDY_NOTICES_FILE = path.join(repoRoot, "scripts", "caddy-notices.txt");

const CADDY_PLATFORMS = { linux: "linux", darwin: "mac", win32: "windows" };
const CADDY_ARCHES = { x64: "amd64", arm64: "arm64" };

/** Every release file the packages can carry, by name, for the notices generator. */
export function caddyAssets() {
  return Object.keys(SHA512);
}

/** The release file for a platform and architecture, in Node's names. */
export function caddyAsset(platform, arch) {
  const caddyPlatform = CADDY_PLATFORMS[platform];
  const caddyArch = CADDY_ARCHES[arch];
  if (!caddyPlatform || !caddyArch) {
    throw new Error(`No Caddy for ${platform}-${arch}.`);
  }
  const ext = platform === "win32" ? "zip" : "tar.gz";
  return `caddy_${CADDY_VERSION}_${caddyPlatform}_${caddyArch}.${ext}`;
}

export function caddyReleaseUrl(fileName) {
  return `https://github.com/caddyserver/caddy/releases/download/v${CADDY_VERSION}/${fileName}`;
}

/** The first line of the generated notices names the version they were generated for. */
export function noticesVersion() {
  if (!fs.existsSync(CADDY_NOTICES_FILE)) return null;
  const firstLine = fs.readFileSync(CADDY_NOTICES_FILE, "utf8").split("\n", 1)[0];
  return firstLine.match(/Caddy (\S+),/)?.[1] ?? null;
}

async function download(url) {
  const response = await fetch(url);
  if (!response.ok) throw new Error(`Downloading ${url} failed: HTTP ${response.status}.`);
  return Buffer.from(await response.arrayBuffer());
}

/**
 * Fetches, checks and unpacks Caddy for one platform, returning the folder it is in. A download
 * already there with the pinned checksum is reused.
 */
export async function fetchCaddy(platform = process.platform, arch = process.arch) {
  const generated = noticesVersion();
  if (generated !== CADDY_VERSION) {
    throw new Error(
      `scripts/caddy-notices.txt is for Caddy ${generated ?? "(none)"}, not ${CADDY_VERSION}. ` +
        "Run `npm run gen:caddy-notices`.",
    );
  }
  const asset = caddyAsset(platform, arch);
  const downloads = path.join(CADDY_BUILD_DIR, "downloads");
  const archive = path.join(downloads, asset);
  const sha512 = (data) => crypto.createHash("sha512").update(data).digest("hex");
  if (!fs.existsSync(archive) || sha512(fs.readFileSync(archive)) !== SHA512[asset]) {
    const data = await download(caddyReleaseUrl(asset));
    if (sha512(data) !== SHA512[asset]) {
      throw new Error(`${asset} does not match its pinned SHA-512; refusing to use it.`);
    }
    fs.mkdirSync(downloads, { recursive: true });
    fs.writeFileSync(archive, data);
  }

  const dir = path.join(CADDY_BUILD_DIR, `${platform}-${arch}`);
  fs.rmSync(dir, { recursive: true, force: true });
  fs.mkdirSync(dir, { recursive: true });
  const executable = platform === "win32" ? "caddy.exe" : "caddy";
  // tar reads zip files too on Windows and macOS (bsdtar), but not GNU tar on Linux.
  if (asset.endsWith(".zip") && process.platform === "linux") {
    execFileSync("unzip", ["-q", "-o", archive, executable, "LICENSE", "-d", dir]);
  } else {
    execFileSync("tar", ["-xf", archive, "-C", dir, executable, "LICENSE"]);
  }
  return dir;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const option = (name) => {
    const at = process.argv.indexOf(`--${name}`);
    return at === -1 ? undefined : process.argv[at + 1];
  };
  try {
    const dir = await fetchCaddy(option("platform"), option("arch"));
    console.log(`Caddy ${CADDY_VERSION} is in ${path.relative(repoRoot, dir)}`);
  } catch (err) {
    console.error(`❌ ${err.message}`);
    process.exit(1);
  }
}
