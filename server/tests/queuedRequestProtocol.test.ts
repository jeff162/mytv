import assert from "node:assert/strict";
import test from "node:test";

// The web app's offline queue keeps the protocol each request was written
// under, and a protocol bump converts queued requests one version at a time
// (src/lib/syncOperations.ts). These use stand-in steps, since protocol 1 has
// none yet.
const { API_PROTOCOL_HEADER, API_PROTOCOL_VERSION } = await import("../../src/lib/protocol");
const { queuedRequestProtocol, upgradeQueuedRequest } =
  await import("../../src/lib/syncOperations");

type Item = Parameters<typeof upgradeQueuedRequest>[0];

function queued(protocol: string | null, body: object = { name: "Old" }): Item {
  const headers: Record<string, string> = { "x-profile-id": "p1" };
  if (protocol !== null) headers[API_PROTOCOL_HEADER] = protocol;
  return {
    url: "/api/shows/s1",
    options: { method: "PUT", headers, body: JSON.stringify(body) },
    timestamp: 1,
    operation: {
      operationId: "op-1",
      deviceId: "device-1",
      profileId: "p1",
      entityType: "show",
      entityId: "s1",
      action: "update",
      payload: body,
      createdAt: 1,
      appliedAt: null,
      request: { method: "PUT", url: "/api/shows/s1" },
    } as Item["operation"],
  };
}

const renameField = (item: Item): Item => {
  const { name, ...rest } = JSON.parse(item.options.body!);
  const body = { ...rest, title: name };
  return {
    ...item,
    options: { ...item.options, body: JSON.stringify(body) },
    operation: { ...item.operation, payload: body },
  };
};

test("a queued request keeps the protocol it was written under", () => {
  assert.equal(queuedRequestProtocol(queued(String(API_PROTOCOL_VERSION))), API_PROTOCOL_VERSION);
  assert.equal(queuedRequestProtocol(queued("3")), 3);
});

test("one queued before the protocol existed is in protocol 1's shapes", () => {
  assert.equal(queuedRequestProtocol(queued(null)), 1);
  assert.equal(queuedRequestProtocol(queued("garbage")), 1);
});

test("a request already at this build's protocol is left alone", () => {
  const item = queued(String(API_PROTOCOL_VERSION));
  assert.deepEqual(upgradeQueuedRequest(item), item);
});

test("each step converts the request and moves its header on", () => {
  const upgraded = upgradeQueuedRequest(queued("1"), { 1: renameField, 2: (item) => item }, 3)!;
  assert.equal(upgraded.options.headers![API_PROTOCOL_HEADER], "3");
  assert.equal(upgraded.options.headers!["x-profile-id"], "p1");
  assert.deepEqual(JSON.parse(upgraded.options.body!), { title: "Old" });
  assert.deepEqual(upgraded.operation.payload, { title: "Old" });
});

test("without a step the request stays at the version it reached", () => {
  const upgraded = upgradeQueuedRequest(queued("1"), { 1: renameField }, 3)!;
  assert.equal(queuedRequestProtocol(upgraded), 2);
  assert.deepEqual(JSON.parse(upgraded.options.body!), { title: "Old" });
});

test("a step can drop a request the new protocol has no counterpart for", () => {
  assert.equal(upgradeQueuedRequest(queued("1"), { 1: () => null }, 2), null);
});
