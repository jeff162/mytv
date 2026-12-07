/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// mDNS / Bonjour announcement so a household instance is reachable at
// `mytv.local` (or whatever MDNS_NAME is set to in `.env`) and discoverable
// by native/device clients.
//
// Two independent pieces, so one failing can't take the other down:
// - Hostname: we answer mDNS A queries for `<MDNS_NAME>.local` ourselves via
//   `multicast-dns`, with this machine's address on the asking device's
//   subnet (`server/lanAddress.ts`). Bonjour's auto-respond was unreliable
//   around mixed-case hostnames and trailing dots across iOS / Android /
//   Linux resolvers, and Bonjour answers with every
//   interface's address, including Docker bridges and VPNs other devices
//   can't reach. MDNS_NAME must be unique on the network; two hosts answering
//   for the same name is a real conflict.
// - Service: Bonjour announces `<name>._mytv._tcp.local` with the server's
//   display name in TXT. MYTV_SERVER_NAME need not be unique. DNS-SD instance
//   names must be, and bonjour-service gives up silently on a clash, so we pick
//   a free name first (`MyTV`, `MyTV (2)`, ...). Clients show the TXT
//   `serverName`, not the instance name, so the suffix stays invisible.

import { Bonjour, type Service } from "bonjour-service";
import mdns from "multicast-dns";
import { getInstanceId, getMdnsName, getServerName } from "./instance";
import { addressForPeer, lanAddresses } from "./lanAddress";

// How long to listen for other MyTV servers before choosing a service
// instance name. Servers answer a browse query within a second.
const SERVICE_BROWSE_MS = 2000;

// Returns `baseName`, or the first `baseName (N)` not already announced by a
// different MyTV server. Our own instanceId is skipped so a restart while an
// old announcement lingers doesn't rename us.
function pickFreeServiceName(
  bonjour: Bonjour,
  baseName: string,
  instanceId: string,
): Promise<string> {
  return new Promise((resolve) => {
    const taken = new Set<string>();
    const browser = bonjour.find({ type: "mytv" }, (service) => {
      if (service.txt?.instanceId !== instanceId) taken.add(service.name.toLowerCase());
    });
    setTimeout(() => {
      browser.stop();
      let name = baseName;
      for (let n = 2; taken.has(name.toLowerCase()); n++) name = `${baseName} (${n})`;
      resolve(name);
    }, SERVICE_BROWSE_MS);
  });
}

function startHostnameResponder(mdnsName: string, fullHost: string) {
  // Bind to 0.0.0.0, not an interface address: on Linux a socket bound to a
  // unicast address never receives queries sent to the 224.0.0.251 multicast
  // group, so the responder would sit silent. No `interface` either, so the
  // socket joins the group on every adapter (and on adapters that come up
  // later); each answer carries the address on the asking device's subnet
  // (`addressForPeer`). Pinning one adapter once left the responder deaf on
  // Windows, where it was Tailscale's while Tailscale was disconnected.
  const m = mdns({ bind: "0.0.0.0" });
  const namesToMatch = [fullHost, `${fullHost}.`, mdnsName, `${mdnsName}.`].map((n) =>
    n.toLowerCase(),
  );

  m.on("query", (query, rinfo) => {
    const matchedQuestion = query.questions.find((q) =>
      namesToMatch.includes(q.name.toLowerCase()),
    );
    if (!matchedQuestion) return;
    // No address on the asker's subnet means it is on a network this
    // machine is not on (a query relayed or looped back through a VPN), and
    // any address we gave could be one it cannot reach.
    const ip = addressForPeer(rinfo.address);
    if (!ip) return;
    m.respond({
      answers: [
        {
          name: matchedQuestion.name,
          type: "A",
          ttl: 120,
          data: ip,
        },
      ],
    });
  });
  m.on("error", (err) => console.warn("[mdns] Hostname responder error:", err));
}

async function announceService(
  port: number,
  fullHost: string,
  mdnsName: string,
  serverName: string,
) {
  const bonjour = new Bonjour();
  const instanceId = getInstanceId();
  const serviceName = await pickFreeServiceName(bonjour, serverName, instanceId);
  if (serviceName !== serverName) {
    console.warn(
      `[mdns] Another MyTV server already announces "${serverName}". ` +
        `Announcing as "${serviceName}" instead; set a unique MYTV_SERVER_NAME to tell them apart.`,
    );
  }
  const publish = () => {
    const service = bonjour.publish({
      name: serviceName,
      type: "mytv",
      port,
      host: fullHost,
      // Must stay true: the records override below relies on the announcement
      // waiting for the name probe. With probe off, publish() announces
      // synchronously, before the override is in place.
      probe: true,
      txt: {
        app: "mytv",
        // Read at each publish: a full restore from another system changes it.
        instanceId: getInstanceId(),
        serverName,
        mdnsName,
      },
    });
    // Bonjour would add an A/AAAA record for every interface (Docker bridges,
    // VPNs), and clients may pick an address they can't reach. Leave address
    // answers to the hostname responder, which gives the asker's subnet's address;
    // clients resolve the SRV target with their own A query.
    const allRecords = service.records.bind(service);
    service.records = () =>
      allRecords().filter((record) => record.type !== "A" && record.type !== "AAAA");
    return service;
  };
  announced = { publish, service: publish() };
  console.log(`   - Bonjour service: ${serviceName}._mytv._tcp.local`);
}

let announced: { publish: () => Service; service: Service } | null = null;

/**
 * Announces the service again with the current instance id. Bonjour sends
 * the records it was given at publish time, so a changed id needs the old
 * announcement withdrawn and a new one made. Does nothing when the server
 * is not announcing (tests, or mDNS failed to start).
 */
export function refreshMdnsAnnouncement(): void {
  const current = announced;
  if (!current) return;
  current.service.stop(() => {
    current.service = current.publish();
  });
}

export function startMdnsAdvertising(port: number) {
  const mdnsName = getMdnsName();
  const fullHost = `${mdnsName}.local`;
  const serverName = getServerName();

  try {
    startHostnameResponder(mdnsName, fullHost);

    console.log(`📡 Local network discovery active:`);
    console.log(`   - Hostname: http://${fullHost}:${port}`);
    for (const ip of lanAddresses()) console.log(`   - IP Address: http://${ip}:${port}`);

    announceService(port, fullHost, mdnsName, serverName).catch((e) => {
      console.warn("Could not announce the MyTV service over mDNS:", e);
    });
  } catch (e) {
    console.warn("Could not start mDNS discovery:", e);
  }
}
