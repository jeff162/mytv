/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Fetches the Node that the headless Linux packages carry (scripts/packServer.js;
// docs/backlog/server-packages.md → "What the package holds"). It writes
// `build/node/linux-<arch>/` holding `node` and Node's LICENSE.
//
// - Bundled rather than taken from the distribution, because distributions lag and a bundled one
//   is the version that was tested.
// - The version is pinned, and so is each download's SHA-256, copied from that release's
//   SHASUMS256.txt (whose signature was checked against Node's release keys) when the version was
//   chosen. A checksums file fetched beside the download at build time would come from the same
//   place as the download and prove nothing about it.
// - Updating Node: change NODE_VERSION, keep its major the one CI tests with (`node-version` in
//   .github/workflows), and copy the two lines from the release's SHASUMS256.txt.

import { execFileSync } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

export const NODE_VERSION = "24.22.3";

// From https://nodejs.org/dist/v24.22.3/SHASUMS256.txt.
const SHA256 = {
  "node-v24.22.3-linux-x64.tar.xz":
    "4f2b175a6d53a5c617a80dba2676238a0688cef28c6da4eba35c7d844e66fcfb",
  "node-v24.22.3-linux-arm64.tar.xz":
    "6e51a2ada00f0011cc266f65d98922b403d7ad88f809ca2aa615a5fe1ce6e86c",
};

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const NODE_BUILD_DIR = path.join(repoRoot, "build", "node");

/**
 * Fetches, checks and unpacks Node for Linux on `arch` (x64 or arm64), returning the folder it is
 * in. A download already there with the pinned checksum is reused.
 */
export async function fetchNode(arch) {
  const name = `node-v${NODE_VERSION}-linux-${arch}`;
  const asset = `${name}.tar.xz`;
  if (!SHA256[asset]) throw new Error(`No Node for linux-${arch}.`);
  const downloads = path.join(NODE_BUILD_DIR, "downloads");
  const archive = path.join(downloads, asset);
  const sha256 = (data) => crypto.createHash("sha256").update(data).digest("hex");
  if (!fs.existsSync(archive) || sha256(fs.readFileSync(archive)) !== SHA256[asset]) {
    const url = `https://nodejs.org/dist/v${NODE_VERSION}/${asset}`;
    const response = await fetch(url);
    if (!response.ok) throw new Error(`Downloading ${url} failed: HTTP ${response.status}.`);
    const data = Buffer.from(await response.arrayBuffer());
    if (sha256(data) !== SHA256[asset]) {
      throw new Error(`${asset} does not match its pinned SHA-256; refusing to use it.`);
    }
    fs.mkdirSync(downloads, { recursive: true });
    fs.writeFileSync(archive, data);
  }

  const dir = path.join(NODE_BUILD_DIR, `linux-${arch}`);
  fs.rmSync(dir, { recursive: true, force: true });
  fs.mkdirSync(dir, { recursive: true });
  execFileSync("tar", ["-xJf", archive, "-C", dir, "--strip-components=2", `${name}/bin/node`]);
  execFileSync("tar", ["-xJf", archive, "-C", dir, "--strip-components=1", `${name}/LICENSE`]);
  return dir;
}
