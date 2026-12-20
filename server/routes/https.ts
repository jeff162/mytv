/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Caddy's root certificate and the Flutter build's HTTPS address, for setting up devices
// (server/caddyLink.ts). The browser cannot reach Caddy's admin interface or data, so the server
// reads them and passes the answers on. Set Up Another Device also shows which MyTV the server is
// (`serverBuild`), taken from here because the apps ask again each time Settings opens, so it is
// current after the server is upgraded. `changed` says the certificate is not the one devices were
// given, until the user acknowledges it (server/caddyRootChange.ts).

import { apiRouter } from "../apiRouter";

import { caddyLink } from "../bundledCaddy";
import { describeServerBuild } from "../buildInfo";
import { readHttpsSettings, type CaddyLink } from "../caddy";
import { flutterWebUrl } from "../caddyLink";
import { readCaddyRoot, rememberCaddyRoot } from "../caddyRootChange";
import { DATA_DIR } from "../db";
import { isTravelMode } from "../../shared/travelMode";

const router = apiRouter();

// Null when the bundled Caddy's admin interface cannot be placed, in which case it was not started.
function link(): CaddyLink | null {
  try {
    return caddyLink(DATA_DIR);
  } catch {
    return null;
  }
}

// Null when a setting is malformed, which the log already reports where Caddy is started, and in
// travel mode, where no other device can reach this server.
async function flutterWebAddress(): Promise<string | null> {
  if (isTravelMode()) return null;
  const address = link();
  if (!address) return null;
  try {
    return await flutterWebUrl(address, readHttpsSettings());
  } catch {
    return null;
  }
}

async function httpsAnswer() {
  const [root, flutterWeb, serverBuild] = await Promise.all([
    readCaddyRoot(),
    flutterWebAddress(),
    describeServerBuild(),
  ]);
  return {
    certificate: root && {
      name: root.certificate.name,
      sha256: root.certificate.sha256,
      sha1: root.certificate.sha1,
      expires: root.certificate.expires.toISOString(),
      changed: root.changed,
    },
    flutterWebAddress: flutterWeb,
    serverBuild,
  };
}

router.get("/api/https", async (_req, res) => {
  res.set("Cache-Control", "no-store").json(await httpsAnswer());
});

// Names the fingerprint being acknowledged, so a second change since the notice was shown is not
// acknowledged unseen.
router.post("/api/https/acknowledge-certificate", async (req, res) => {
  const { sha256 } = req.body as { sha256?: unknown };
  if (typeof sha256 !== "string") {
    return res.status(400).json({ error: "Name the certificate's SHA-256 fingerprint." });
  }
  const root = await readCaddyRoot();
  if (!root) {
    return res.status(404).json({ error: "This server's Caddy has no certificate authority." });
  }
  if (root.certificate.sha256 !== sha256) {
    return res.status(409).json({
      error: "The certificate has changed again since the notice was shown. Read it again.",
    });
  }
  rememberCaddyRoot(sha256);
  res.set("Cache-Control", "no-store").json(await httpsAnswer());
});

router.get("/api/https/caddy-root-certificate", async (_req, res) => {
  const root = await readCaddyRoot();
  if (!root) {
    return res.status(404).json({ error: "This server's Caddy has no certificate authority." });
  }
  res
    .set("Cache-Control", "no-store")
    .attachment("root-certificate.crt")
    .type("application/x-x509-ca-cert")
    .send(Buffer.from(root.certificate.pem));
});

export default router;
