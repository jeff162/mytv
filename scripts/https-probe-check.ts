/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// A throwaway page for step 1 of the HTTPS build order (docs/backlog/https-setup.md): checks, on a
// real phone, whether a plain-HTTP page can tell from its own fetches that the device trusts Caddy's
// certificate, that a name does not resolve, and which of the two names resolves. The setup page is
// designed around those probes, so they are checked before it is built. Not part of the app: delete
// it once the results are in the doc.
//
//   node --import tsx scripts/https-probe-check.ts     (from the MyTV folder, beside .env, MyTV stopped)
//
// - Runs on the server's machine, beside Caddy, and reads the names and ports from .env the way
//   `--caddyfile` does, so Caddy must be running the Caddyfile that `npm run -s caddyfile` prints.
// - It takes MyTV's own port (PORT), so stop MyTV first: that port is already open in the firewall
//   and is where the setup page would be. The HTTP probes then reach this script, and the HTTPS ones
//   get a 502 from Caddy; either is an answer, which is all a probe looks for. With MyTV stopped
//   nothing answers mDNS for `<MDNS_NAME>.local`, so this script does, as MyTV's responder would.
// - A probe is a `no-cors` fetch: it resolves on any HTTP answer (even a 502 from Caddy with MyTV
//   stopped) and rejects on a DNS, connection or certificate failure, which the browser reports
//   identically. Hence two probes per name, and the time each took, which may tell them apart.
// - "Send results" posts them here and they are printed below, so they can be pasted back. Every
//   request is printed too, so a probe that reached this machine shows here even if the browser
//   reported it as failed.

import "../server/loadEnv";

import http from "node:http";
import os from "node:os";
import mdns from "multicast-dns";
import { readHttpsSettings } from "../server/caddy";

const settings = readHttpsSettings();
const listenPort = settings.port;
const CADDY_ADMIN = "http://localhost:2019";

// Names that resolve nowhere, one of each kind, for the "does not resolve" case.
const missing = `mytv-probe-missing-${Math.random().toString(36).slice(2, 8)}`;
const names = [...settings.names, `${missing}.home.arpa`, `${missing}.local`];

function lanAddresses(): string[] {
  return Object.values(os.networkInterfaces())
    .flat()
    .filter((i): i is os.NetworkInterfaceInfo => !!i && i.family === "IPv4" && !i.internal)
    .map((i) => i.address);
}

// Answers mDNS for the `.local` name, as server/mdns.ts does (which cannot be imported here, since it
// opens the database), with the address MyTV would give: the first non-internal IPv4 one.
function answerMdns(): string {
  const ip = lanAddresses()[0] ?? "127.0.0.1";
  const host = `${process.env.MDNS_NAME || "mytv"}.local`.toLowerCase();
  const responder = mdns({ interface: ip, bind: "0.0.0.0" });
  responder.on("query", (query) => {
    const question = query.questions.find((q) => q.name.toLowerCase().replace(/\.$/, "") === host);
    if (question) {
      responder.respond({ answers: [{ name: question.name, type: "A", ttl: 120, data: ip }] });
    }
  });
  responder.on("error", (err) => console.warn("mDNS responder error:", err));
  return `${host} → ${ip}`;
}

// Caddy's root certificate, for putting it on a phone before the "after trust" run. The real route
// is build-order step 4; this one does no checking.
async function rootCertificate(): Promise<string | null> {
  try {
    const response = await fetch(`${CADDY_ADMIN}/pki/ca/local`);
    if (!response.ok) return null;
    const body = (await response.json()) as { root_certificate?: string };
    return body.root_certificate ?? null;
  } catch {
    return null;
  }
}

const page = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>MyTV probe check</title>
<style>
  body { font: 15px/1.4 -apple-system, system-ui, sans-serif; margin: 16px; color: #111; background: #fff; }
  table { border-collapse: collapse; width: 100%; margin: 12px 0; }
  td, th { border-bottom: 1px solid #ddd; padding: 6px 4px; text-align: left; vertical-align: top; font-size: 13px; }
  td.url { word-break: break-all; }
  .ok { color: #0a7a2f; font-weight: 600; }
  .fail { color: #b00020; font-weight: 600; }
  button, select { font-size: 16px; padding: 8px 12px; margin: 4px 4px 4px 0; }
  textarea { width: 100%; height: 160px; font: 12px monospace; }
  .muted { color: #666; font-size: 13px; }
</style>
</head>
<body>
<h1>MyTV probe check</h1>
<p class="muted">Page: <span id="here"></span><br>Browser: <span id="ua"></span></p>
<p><a href="/root.crt">Download Caddy's root certificate</a></p>
<label>State of this device:
  <select id="state">
    <option>certificate not installed</option>
    <option>certificate installed, not trusted</option>
    <option>certificate trusted</option>
    <option>other (say in the notes)</option>
  </select>
</label>
<br>
<button id="run">Run probes</button>
<button id="send">Send results</button>
<p id="status"></p>
<table>
  <thead><tr><th>Probe</th><th>Result</th><th>ms</th><th>Error</th></tr></thead>
  <tbody id="rows"></tbody>
</table>
<p class="muted">Open an address directly to see what the browser says about it:</p>
<ul id="links"></ul>
<p class="muted">Notes (optional, sent with the results):</p>
<textarea id="notes"></textarea>
<script>
const NAMES = ${JSON.stringify(names)};
const HTTPS_PORT = ${settings.flutterWebHttpsPort};
const HTTP_PORT = ${settings.port};
const TIMEOUT_MS = 10000;

document.getElementById("here").textContent = location.href;
document.getElementById("ua").textContent = navigator.userAgent;

const probes = NAMES.flatMap((name) => [
  { label: "HTTPS " + name, url: "https://" + name + ":" + HTTPS_PORT + "/" },
  { label: "HTTP " + name, url: "http://" + name + ":" + HTTP_PORT + "/" },
]);
for (const p of probes) {
  const li = document.createElement("li");
  li.innerHTML = '<a target="_blank" href="' + p.url + '">' + p.url + "</a>";
  document.getElementById("links").appendChild(li);
}

let results = [];

async function probe(p) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), TIMEOUT_MS);
  const start = performance.now();
  try {
    await fetch(p.url + "?probe=" + Date.now(), { mode: "no-cors", cache: "no-store", signal: controller.signal });
    return { ...p, ok: true, ms: Math.round(performance.now() - start), error: "" };
  } catch (e) {
    const timedOut = controller.signal.aborted;
    return { ...p, ok: false, ms: Math.round(performance.now() - start), error: timedOut ? "timed out" : e.name + ": " + e.message };
  } finally {
    clearTimeout(timer);
  }
}

const status = document.getElementById("status");

document.getElementById("run").onclick = async () => {
  const rows = document.getElementById("rows");
  const run = document.getElementById("run");
  run.disabled = true;
  rows.innerHTML = "";
  results = [];
  for (const [i, p] of probes.entries()) {
    status.textContent = "Running probe " + (i + 1) + " of " + probes.length + "…";
    const r = await probe(p);
    results.push(r);
    const tr = document.createElement("tr");
    tr.innerHTML = '<td class="url">' + r.label + '</td><td class="' + (r.ok ? "ok" : "fail") + '">' +
      (r.ok ? "answered" : "failed") + "</td><td>" + r.ms + "</td><td>" + r.error + "</td>";
    rows.appendChild(tr);
  }
  run.disabled = false;
  status.textContent = "Done. Now Send results.";
};

document.getElementById("send").onclick = async () => {
  const body = {
    state: document.getElementById("state").value,
    notes: document.getElementById("notes").value,
    page: location.href,
    userAgent: navigator.userAgent,
    results,
  };
  status.textContent = "Sending…";
  try {
    const response = await fetch("/results", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) });
    status.textContent = response.ok
      ? "Sent " + results.length + " results at " + new Date().toLocaleTimeString() + "."
      : "The server answered " + response.status + ".";
  } catch (e) {
    status.textContent = "Could not send: " + e.name + ": " + e.message;
  }
};
</script>
</body>
</html>
`;

type Report = {
  state: string;
  notes: string;
  page: string;
  userAgent: string;
  results: { label: string; ok: boolean; ms: number; error: string }[];
};

function printReport(report: Report) {
  const lines = [
    "",
    `=== ${new Date().toISOString()} — ${report.state}`,
    `page: ${report.page}`,
    `browser: ${report.userAgent}`,
    ...report.results.map(
      (r) =>
        `  ${r.ok ? "answered" : "FAILED  "} ${String(r.ms).padStart(5)} ms  ${r.label}${r.error ? `  (${r.error})` : ""}`,
    ),
  ];
  if (report.notes.trim()) lines.push(`notes: ${report.notes.trim()}`);
  console.log(lines.join("\n"));
}

const server = http.createServer(async (req, res) => {
  console.log(
    `${new Date().toLocaleTimeString()}  ${req.socket.remoteAddress}  ${req.method} http://${req.headers.host}${req.url}`,
  );
  if (req.method === "GET" && req.url === "/") {
    res.writeHead(200, { "content-type": "text/html; charset=utf-8", "cache-control": "no-store" });
    res.end(page);
  } else if (req.method === "GET" && req.url === "/root.crt") {
    const pem = await rootCertificate();
    if (!pem) {
      res.writeHead(503, { "content-type": "text/plain" });
      res.end(`Caddy's admin interface (${CADDY_ADMIN}) did not give a root certificate.`);
      return;
    }
    res.writeHead(200, {
      "content-type": "application/x-x509-ca-cert",
      "content-disposition": 'attachment; filename="root-certificate.crt"',
    });
    res.end(pem);
  } else if (req.method === "POST" && req.url === "/results") {
    let body = "";
    for await (const chunk of req) body += chunk;
    try {
      printReport(JSON.parse(body) as Report);
      res.writeHead(204).end();
    } catch {
      res.writeHead(400).end();
    }
  } else {
    res.writeHead(404).end();
  }
});

server.on("error", (err: NodeJS.ErrnoException) => {
  console.error(
    err.code === "EADDRINUSE"
      ? `Port ${listenPort} is in use. Stop MyTV first: this check takes its port.`
      : err.message,
  );
  process.exit(1);
});

server.listen(listenPort, "0.0.0.0", () => {
  console.log("MyTV probe check. Open one of these on each phone:");
  // Tailscale's addresses are in 100.64.0.0/10. Safari on an iPhone with iCloud Private Relay can
  // treat them as public and fail to reach them, so the phone should use the LAN address on Wi-Fi.
  for (const address of lanAddresses()) {
    const [a, b] = address.split(".").map(Number);
    const tailscale = a === 100 && b >= 64 && b < 128;
    console.log(
      `  http://${address}:${listenPort}/${tailscale ? "   (Tailscale; use the LAN address on Wi-Fi)" : ""}`,
    );
  }
  console.log(
    `Probing ${settings.names.join(" and ")} (HTTPS on ${settings.flutterWebHttpsPort}, HTTP on ${settings.port}), plus two names that resolve nowhere.`,
  );
  console.log(`Answering mDNS for ${answerMdns()}.`);
  console.log("Requests and results sent from a phone are printed here. Ctrl+C to stop.");
});
