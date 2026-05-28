/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// mDNS / Bonjour announcement so a household instance is reachable
// at `mytv.local` (or whatever MDNS_NAME is set to in `.env`)
// without anyone needing to know the server's IP. Only runs when
// AUTHORIZATION_REQUIRED is unset/false — Firebase-auth deployments
// typically serve from a public URL and don't need LAN discovery.
//
// We respond manually to mDNS A queries via `multicast-dns` rather
// than relying on Bonjour's auto-respond, because Bonjour's
// behavior around mixed-case hostnames and trailing dots was
// unreliable across iOS / Android / mDNS resolvers on Linux.

import { Bonjour } from 'bonjour-service';
import mdns from 'multicast-dns';
import os from 'os';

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

export function startMdnsAdvertising(port: number, httpsPort?: number) {
  const mdnsName = process.env.MDNS_NAME || 'mytv';
  const fullHost = `${mdnsName}.local`;
  const enableBonjour = process.env.ENABLE_BONJOUR === 'true';

  try {
    const ip = getLocalIp();
    let displayName = 'MyTV Tracker';
    
    if (!enableBonjour) {
      // Append 16 random bits as the per-instance suffix. This needs
      // to be unique across the LAN to avoid a console error message 
      // from deep in the bonjour code which is benign but hard to suppress. 
      const uniqueId = Math.floor(Math.random() * 0x10000).toString(16).padStart(4, '0').toUpperCase();
      displayName = `MyTV Tracker (${uniqueId})`;
    }
    const bonjour = new Bonjour();
    bonjour.publish({
      name: displayName,
      type: 'http',
      port,
      host: fullHost,
    });
    if (httpsPort) {
      bonjour.publish({
        name: displayName,
        type: 'https',
        port: httpsPort,
        host: fullHost,
      });
    }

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
    if (httpsPort) {
      console.log(`   - Hostname (HTTPS): https://${fullHost}:${httpsPort}`);
      console.log(`   - IP Address (HTTPS): https://${ip}:${httpsPort}`);
    }
    if (enableBonjour) {
      console.log(`   - Bonjour service discovery: enabled`);
    }
  } catch (e) {
    console.warn('Could not start mDNS discovery:', e);
  }
}
