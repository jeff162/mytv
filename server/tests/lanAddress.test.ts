import assert from "node:assert/strict";
import type os from "node:os";
import test from "node:test";

import { addressForPeer, lanAddresses } from "../lanAddress";

type Interfaces = ReturnType<typeof os.networkInterfaces>;

function ipv4(address: string, netmask: string, internal = false) {
  return {
    address,
    netmask,
    family: "IPv4" as const,
    mac: "00:00:00:00:00:00",
    internal,
    cidr: null,
  };
}

// A Windows machine's adapters in the order Windows listed them: Tailscale,
// installed but disconnected, first with a self-assigned address, then the
// LAN, a VirtualBox host-only network, and the Hyper-V and WSL switches.
const windows: Interfaces = {
  Tailscale: [ipv4("169.254.10.20", "255.255.0.0")],
  Ethernet: [ipv4("192.168.1.50", "255.255.255.0")],
  "Ethernet 3": [ipv4("192.168.56.1", "255.255.255.0")],
  "vEthernet (Default Switch)": [ipv4("172.24.16.1", "255.255.240.0")],
  "vEthernet (WSL (Hyper-V firewall))": [ipv4("172.30.32.1", "255.255.240.0")],
  "Loopback Pseudo-Interface 1": [ipv4("127.0.0.1", "255.0.0.0", true)],
};

test("a device on the LAN is given the LAN address, whatever the adapter order", () => {
  assert.equal(addressForPeer("192.168.1.20", windows), "192.168.1.50");
});

test("a device on another of the machine's networks is given that network's address", () => {
  assert.equal(addressForPeer("192.168.56.101", windows), "192.168.56.1");
  assert.equal(addressForPeer("172.30.44.7", windows), "172.30.32.1");
});

test("a self-assigned address is never given, even to a device on the same link-local range", () => {
  assert.equal(addressForPeer("169.254.10.10", windows), null);
});

test("a device on none of the machine's subnets is given nothing", () => {
  assert.equal(addressForPeer("10.0.0.5", windows), null);
  assert.equal(addressForPeer("not an address", windows), null);
});

test("an address above 128.0.0.0 matches its subnet", () => {
  const wide: Interfaces = { eth0: [ipv4("200.1.2.3", "255.255.255.0")] };
  assert.equal(addressForPeer("200.1.2.99", wide), "200.1.2.3");
  assert.equal(addressForPeer("200.1.3.99", wide), null);
});

test("the log lists every reachable address and leaves out loopback and self-assigned ones", () => {
  assert.deepEqual(lanAddresses(windows), [
    "192.168.1.50",
    "192.168.56.1",
    "172.24.16.1",
    "172.30.32.1",
  ]);
});
