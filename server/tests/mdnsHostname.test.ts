import assert from "node:assert/strict";
import dgram from "node:dgram";
import test from "node:test";

import mdns from "multicast-dns";

import { hostnameReplies, MDNS_PORT } from "../mdnsHostname";

const NAMES = ["tv-pc.local", "tv-pc.local.", "tv-pc", "tv-pc."];
const lan = (peer: string) => (peer.startsWith("192.168.1.") ? "192.168.1.50" : null);

function query(name: string, id = 44102) {
  return { id, questions: [{ name, type: "A" as const, class: "IN" as const }] };
}

test("a full mDNS client is answered on the group only", () => {
  const replies = hostnameReplies(
    query("tv-pc.local"),
    { address: "192.168.1.20", port: MDNS_PORT },
    NAMES,
    lan,
  );
  assert.equal(replies.length, 1);
  assert.equal(replies[0].to, undefined);
  assert.deepEqual(replies[0].packet.answers, [
    { name: "tv-pc.local", type: "A", ttl: 120, data: "192.168.1.50" },
  ]);
});

// The query an Android phone sent, as captured: ID 44102 from port 62277.
test("a one-shot query is also answered by unicast, with its ID and question and a short TTL", () => {
  const replies = hostnameReplies(
    query("tv-pc.local"),
    { address: "192.168.1.101", port: 62277 },
    NAMES,
    lan,
  );
  assert.equal(replies.length, 2);
  assert.equal(replies[0].to, undefined);
  assert.deepEqual(replies[1].to, { address: "192.168.1.101", port: 62277 });
  assert.equal(replies[1].packet.id, 44102);
  assert.deepEqual(replies[1].packet.questions, query("tv-pc.local").questions);
  assert.deepEqual(replies[1].packet.answers, [
    { name: "tv-pc.local", type: "A", ttl: 10, data: "192.168.1.50" },
  ]);
});

test("the name is matched without case, and answered as asked", () => {
  const [reply] = hostnameReplies(
    query("TV-PC.local"),
    { address: "192.168.1.20", port: MDNS_PORT },
    NAMES,
    lan,
  );
  assert.equal(reply.packet.answers[0].name, "TV-PC.local");
});

test("nothing is sent for another name, or to an asker on none of this machine's subnets", () => {
  const other = { address: "192.168.1.20", port: MDNS_PORT };
  assert.deepEqual(hostnameReplies(query("other.local"), other, NAMES, lan), []);
  const away = { address: "10.0.0.5", port: 40000 };
  assert.deepEqual(hostnameReplies(query("tv-pc.local"), away, NAMES, lan), []);
});

// A free UDP port on loopback. multicast-dns binds only to a port it is given.
async function freePort(): Promise<number> {
  const socket = dgram.createSocket("udp4");
  await new Promise<void>((resolve) => socket.bind(0, "127.0.0.1", () => resolve()));
  const { port } = socket.address();
  await new Promise<void>((resolve) => socket.close(() => resolve()));
  return port;
}

// What the phone sees: a one-shot query from its own port gets an answer it can match. Over
// loopback with no multicast, so it needs no network.
test("a one-shot asker receives the unicast reply on its own port", async () => {
  const [responderPort, askerPort] = [await freePort(), await freePort()];
  const responder = mdns({ port: responderPort, multicast: false, bind: "127.0.0.1" });
  const asker = mdns({ port: askerPort, multicast: false, bind: "127.0.0.1" });
  try {
    responder.on("query", (packet, rinfo) => {
      for (const reply of hostnameReplies(packet, rinfo, NAMES, () => "192.168.1.50")) {
        // Only the unicast reply: the group answer would go to 224.0.0.251.
        if (reply.to) responder.respond(reply.packet, reply.to);
      }
    });
    const response = new Promise<mdns.ResponsePacket>((resolve) =>
      asker.once("response", (packet) => resolve(packet)),
    );
    // `send` rather than `query`, which cannot set the ID the reply must repeat; the typings
    // leave `send` out.
    const send = (asker as unknown as { send: (packet: object, to: object) => void }).send;
    send(
      { type: "query", id: 44102, questions: query("tv-pc.local").questions },
      { port: responderPort, address: "127.0.0.1" },
    );
    const packet = await response;
    assert.equal(packet.id, 44102);
    assert.equal(packet.questions[0]?.name, "tv-pc.local");
    assert.deepEqual(
      packet.answers.map((a) => {
        const { name, ttl, data } = a as { name: string; ttl?: number; data?: unknown };
        return { name, ttl, data };
      }),
      [{ name: "tv-pc.local", ttl: 10, data: "192.168.1.50" }],
    );
  } finally {
    asker.destroy();
    responder.destroy();
  }
});
