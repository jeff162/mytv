/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The replies to a query for the server's `.local` name (server/mdns.ts), kept apart from the
// socket so they can be tested.
//
// Two kinds of asker need different replies (RFC 6762):
// - A full mDNS client (iPhone, macOS, Avahi) asks from port 5353 and listens to the group, so the
//   answer is multicast to the group.
// - A one-shot resolver asks from some other port and listens only there (§5.1), so it is also
//   answered by unicast to that port, repeating the query's ID and question so it can match the
//   reply, with a TTL of at most 10 seconds (§6.7). Android's resolver, which Chrome uses, asks this
//   way; with only the multicast answer, an Android phone never resolved the name while an iPhone
//   did.

import type { QueryPacket, ResponseOutgoingPacket } from "multicast-dns";

export const MDNS_PORT = 5353;
const TTL = 120;
const ONE_SHOT_TTL = 10;

export type HostnameReply = {
  packet: ResponseOutgoingPacket;
  // Where to send it, or undefined for the group.
  to?: { address: string; port: number };
};

/**
 * The replies to `query` from `sender`: none when it does not ask for one of `names` (compared
 * without case) or `addressFor` gives no address for the sender, otherwise the multicast answer
 * and, for a one-shot query, the unicast one.
 */
export function hostnameReplies(
  query: Pick<QueryPacket, "id" | "questions">,
  sender: { address: string; port: number },
  names: string[],
  addressFor: (peer: string) => string | null,
): HostnameReply[] {
  const wanted = names.map((name) => name.toLowerCase());
  const question = query.questions.find((q) => wanted.includes(q.name.toLowerCase()));
  if (!question) return [];
  const ip = addressFor(sender.address);
  if (!ip) return [];

  const answer = (ttl: number) => ({ name: question.name, type: "A" as const, ttl, data: ip });
  const replies: HostnameReply[] = [{ packet: { answers: [answer(TTL)] } }];
  if (sender.port !== MDNS_PORT) {
    replies.push({
      packet: { id: query.id, questions: [question], answers: [answer(ONE_SHOT_TTL)] },
      to: { address: sender.address, port: sender.port },
    });
  }
  return replies;
}
