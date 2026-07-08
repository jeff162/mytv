/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// mDNS / Bonjour announcement so a household instance is reachable at
// `mytv.local` (or whatever MDNS_NAME is set to in `.env`) and discoverable
// by native/device clients. Only runs when AUTHORIZATION_REQUIRED is
// unset/false — Firebase-auth deployments typically serve from a public URL
// and don't need LAN discovery.
//
// We respond manually to mDNS A queries via `multicast-dns` rather
// than relying on Bonjour's auto-respond, because Bonjour's
// behavior around mixed-case hostnames and trailing dots was
// unreliable across iOS / Android / mDNS resolvers on Linux.

import { Bonjour } from 'bonjour-service';
import mdns from 'multicast-dns';
import os from 'os';
import { getInstanceId } from './instance';

export function getLocalIp() {
  const interfaces = os.networkInterfaces();
  for (const name of Object.keys(interfaces)) {
    const ifaces = interfaces[name];
    if (!ifaces) continue;
    for (const iface of ifaces) {
      if (iface.family === 'IPv4' && !iface.internal) {
        return iface.address;
      }
    }
  }
  return '127.0.0.1';
}

export function startMdnsAdvertising(port: number) {
  const mdnsName = process.env.MDNS_NAME || 'mytv';
  const fullHost = `${mdnsName}.local`;
  const serverName = (process.env.MYTV_SERVER_NAME || 'MyTV').trim() || 'MyTV';

  try {
    const ip = getLocalIp();
    const bonjour = new Bonjour();
    bonjour.publish({
      name: serverName,
      type: 'mytv',
      port,
      host: fullHost,
      txt: {
        app: 'mytv',
        instanceId: getInstanceId(),
        serverName,
        mdnsName,
      },
    });

    const m = mdns({
      interface: ip, // Bind specifically to the primary network interface
    });

    m.on('query', (query) => {
      const namesToMatch = [fullHost, `${fullHost}.`, mdnsName, `${mdnsName}.`].map(n => n.toLowerCase());
      const matchedQuestion = query.questions.find(q => namesToMatch.includes(q.name.toLowerCase()));

      if (matchedQuestion) {
        m.respond({
          answers: [{
            name: matchedQuestion.name,
            type: 'A',
            ttl: 120,
            data: ip,
          }],
        });
      }
    });

    console.log(`📡 Local network discovery active:`);
    console.log(`   - Hostname: http://${fullHost}:${port}`);
    console.log(`   - IP Address: http://${ip}:${port}`);
    console.log(`   - Bonjour service: ${serverName}._mytv._tcp.local`);
  } catch (e) {
    console.warn('Could not start mDNS discovery:', e);
  }
}
