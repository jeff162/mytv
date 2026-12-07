/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Which of this machine's addresses another device can reach. A machine has
// several IPv4 addresses besides the LAN's: VPN adapters (Tailscale gives a
// self-assigned 169.254.x.x address while disconnected), virtual machine
// host-only networks, Hyper-V and WSL switches, Docker bridges. The order
// the system lists them in says nothing about which one the household's
// devices are on; Windows lists Tailscale first, and taking the first one
// once made `.local` answer with an address no phone could reach. So the
// address is chosen per device: the one on the same subnet as the device
// asking.

import os from "os";

type Interfaces = ReturnType<typeof os.networkInterfaces>;

function toNumber(address: string): number | null {
  const parts = address.split(".");
  if (parts.length !== 4) return null;
  let value = 0;
  for (const part of parts) {
    if (!/^\d{1,3}$/.test(part)) return null;
    const octet = Number(part);
    if (octet > 255) return null;
    value = value * 256 + octet;
  }
  return value;
}

// A self-assigned address (169.254.0.0/16) means the adapter found no
// network, so no device reaches the machine through it.
function isLinkLocal(address: string): boolean {
  return address.startsWith("169.254.");
}

function ipv4Addresses(interfaces: Interfaces) {
  return Object.values(interfaces)
    .flatMap((list) => list ?? [])
    .filter((iface) => iface.family === "IPv4" && !iface.internal && !isLinkLocal(iface.address));
}

/**
 * This machine's IPv4 address on the same subnet as `peer`, or null when it
 * has none there, since an address on another subnet is one `peer` may not
 * reach.
 */
export function addressForPeer(
  peer: string,
  interfaces: Interfaces = os.networkInterfaces(),
): string | null {
  const peerNumber = toNumber(peer);
  if (peerNumber === null) return null;
  for (const iface of ipv4Addresses(interfaces)) {
    const address = toNumber(iface.address);
    const mask = toNumber(iface.netmask);
    if (address === null || mask === null) continue;
    // `>>> 0` keeps the results unsigned, since `&` gives a signed 32-bit number.
    if ((address & mask) >>> 0 === (peerNumber & mask) >>> 0) return iface.address;
  }
  return null;
}

/**
 * Every IPv4 address another device might reach this machine on, for the
 * startup log. Which one a device can use depends on its network.
 */
export function lanAddresses(interfaces: Interfaces = os.networkInterfaces()): string[] {
  return [...new Set(ipv4Addresses(interfaces).map((iface) => iface.address))];
}
