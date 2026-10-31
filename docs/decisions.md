# Architecture Decision Log

This is a concise record of durable product and architecture decisions. It is
not a chronological transcript or a replacement for detailed design documents.
Add an entry only when a future maintainer would otherwise reasonably reopen a
settled question.

## ADR-001: Flutter is the primary installed-client path

**Status:** Accepted

Flutter is the shared native implementation for iOS, Android, Windows, and
Linux. The React web application and Electron server wrapper remain supported,
but the native client is the long-term installed application path because it
can own local SQLite storage and exercise one local-first model across desktop
and mobile platforms.

## ADR-002: Flutter ports core behavior from the web application

**Status:** Accepted

The web/server application is the behavioral reference for show management.
Flutter may use different storage, transport, and platform controls, but it
must not invent separate rules for watch progress, release availability,
archive state, sorting, or familiar workflows. The parity matrix is the
mechanism for making this testable rather than relying on a broad claim of
similarity.

## ADR-003: Profile IDs are identity; names and origin are metadata

**Status:** Accepted

Profiles are one shared conceptual pool. A profile can exist on one device,
many devices, the server, or all of them. Stable profile IDs identify people;
names can duplicate. Device-origin metadata is retained to disambiguate a
chooser, not to establish a separate category of profile. Future profile merge
or recovery must operate on IDs and links, never on name uniqueness.

## ADR-004: A household server is optional but canonical for connected conflicts

**Status:** Accepted

Flutter must work offline with local SQLite as its immediate runtime source of
truth. When a profile is connected to a household server and concurrent changes
cannot safely both apply, the server's canonical snapshot resolves the conflict.
The client refreshes from it rather than replaying known-stale local operations.

## ADR-005: Snapshot and operation log have separate responsibilities

**Status:** Accepted

The server snapshot onboards new clients and recovers stale ones. The operation
log is only an incremental catch-up stream for existing replicas. Retention may
discard old operations after active devices acknowledge them; new clients must
not depend on retained history to reconstruct a profile.

## ADR-006: Sync uses domain-specific conflict rules

**Status:** Accepted

One universal timestamp or row version cannot express MyTV's intent. Show
progress uses a server-owned concern version and can accept a stale forward
advance; sources version details, availability, and relationships separately;
deletes use tombstones. Generic timestamp comparison remains a compatibility
fallback, not the complete conflict model.

## ADR-007: Household sources require device-local opt-in

**Status:** Accepted

The server's household-source setting advertises a shared source scope. Each
native installation separately chooses whether to participate. Connecting a
device to a server does not imply consent to merge or replace its sources.

## ADR-008: Discovery names are not durable server identity

**Status:** Accepted

`MYTV_SERVER_NAME` is a human-friendly display label and `MDNS_NAME` is a
network route. The server instance ID is the durable identity. A client may use
Bonjour/mDNS discovery to repair a saved route only after verifying the instance
ID, and must not silently move to another household server based on a familiar
name or IP address.

## ADR-009: Opportunistic sync, not a permanent socket

**Status:** Accepted

Local mutations queue durable operations and request a short debounced sync.
App resume and scheduled tasks use the same path; offline failures back off,
while manual sync bypasses the cooldown. This provides prompt household-LAN
sync without a permanent connection or location/network permissions. Cellular
policy and network-change triggers remain future additions to this mechanism.

## ADR-010: Tests are derived from user behavior

**Status:** Accepted

Tests should first express a feature or conflict scenario and then test the
smallest appropriate layer. In particular, Flutter parity tests should be
derived from web behavior rather than from an existing Flutter implementation.
The sync scenario catalog supplements focused unit and route tests with
end-to-end expectations.

## ADR-011: Lightweight household enrollment is sufficient for now

**Status:** Accepted, revisit for internet-facing deployment

An unset `MYTV_DEVICE_JOIN_PASSWORD` permits household-LAN device enrollment.
When set, it supplies a simple shared password for new native devices. This is
not intended as strong public-internet security or a per-device approval model.
Firebase authorization is a separate optional mode for independent users.

## ADR-012: Source availability is preferred over premature feature breadth

**Status:** Accepted

The project is source-available under PolyForm Noncommercial 1.0.0. The root
`LICENSE` and README are authoritative. A packaged App Store or Google Play
release remains possible, but is not assumed by current implementation plans.
