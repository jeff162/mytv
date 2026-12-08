# HTTPS Setup Help

Help a household serve the Flutter web build that phones install ([flutter-web.md](flutter-web.md))
over HTTPS, which an installed web app needs to open without a connection. The React web app needs no
HTTPS ([architecture.md](../architecture.md#local-app-hosting-household-instance)).

Caddy is part of a household's setup ([ADR-023](../decisions.md)): the desktop app
([architecture.md](../architecture.md#desktop-app-electron)) and the headless Linux packages
([architecture.md](../architecture.md#headless-linux-server-packages)) bundle it and run it. Setting up
a device is built: the QR code for the Flutter build's HTTPS address, the certificate panel, and the
server's link to Caddy, with the reasons for the flow
([architecture.md](../architecture.md#local-app-hosting-household-instance)). What remains is a notice
when Caddy's certificate changes and the written guide.

The owner's own setup already works, so this is for making it repeatable for others. The owner's
working notes are in `notes/config-notes.md`, which is kept out of the repository (`notes/` is in
`.gitignore`), and are the starting point for the guide.

## Build order

Remove a step when it is done.

1. **When Caddy's certificate changes** ([below](#when-caddys-certificate-changes)): remember the
   fingerprint, the notice, the hint in the unreachable message, and `--certificate-fingerprint` saying
   whether the fingerprint matches the one the server remembers. Comes before the guide because it
   matters only once devices rely on the setup already built.
2. **The written guide** ([setup guide](#setup-guide)). Written last because by then much of it is
   "run `--caddyfile`" and "scan the QR code", and the rest is DNS and the choice between the two
   setups.

## Setup guide

Write a "HTTPS with Caddy" guide (README or `DEVELOPMENT.md`) from the notes: choosing between the two
setups below, the DNS record and how to find the router's setting, `--caddyfile` for a household
running its own Caddy, and setting up each device from the QR code. The notes' Caddy section is not
written yet.

### The two setups that work

From those notes, both tested with an iPhone installing the PWA from Safari (Share → Add to Home
Screen):

1. **Tailscale only.** Open the server's Tailscale HTTPS address
   (`https://<server>.<tailnet>.ts.net:3000`) with HTTPS certificates turned on for the tailnet.
   Tailscale's certificates are publicly trusted, so nothing is installed on the phone, but Tailscale
   must be connected whenever the app is used, even at home.
2. **Local DNS and Caddy.** One name, `<host>.home.arpa`, resolves to the server's fixed LAN address on
   the home network and over Tailscale, so the phone has a single install that works on Wi-Fi without
   Tailscale and remotely with it. Without a DNS record, the server's own `.local` name works instead,
   on the home network only (and not on Android before 12). It needs a local DNS record (router "host
   override" or a service such as Pi-hole), and Caddy in front of MyTV issuing the certificate from its
   built-in authority (`tls internal`). No public authority issues certificates for `home.arpa`, so
   each device must install and trust Caddy's root certificate, which the certificate panel walks
   through.

## When Caddy's certificate changes

Devices trust Caddy's root certificate, not the certificates it issues from it, so Caddy's routine
renewals change nothing on a device. The root changes only when Caddy makes a new authority: its data
folder was lost or wiped, Caddy was reinstalled, the server moved to another machine, or the household
switched between its own Caddy and the one MyTV runs, which keeps its authority in MyTV's data folder. Then every
device's trust is for the old root, and the installed app cannot reach the server at all. On the
device this looks like the server being offline, and an HTTPS page cannot probe a plain-HTTP address
to find out why, so the place to notice is the server.

- **The server remembers the first fingerprint it sees**, in its database beside the `instance` row,
  so it moves with a backup. A restore on a new machine with its own Caddy is then reported as a
  change, which it is for every device.
- **A different fingerprint raises a notice that stays until acknowledged**: in the desktop app's
  window, in the React app's Settings, and at startup in the server's log. It says what happened (Caddy
  has a new certificate authority; every device needs the new certificate before it can connect
  again), names the likely causes above, and shows the QR code. Acknowledging it
  stores the new fingerprint. It stays rather than showing once because each device has to be visited,
  and that may take days.
- **The certificate panel notes it too**, so a device installing it after the change sees that this
  is a new certificate replacing one it already trusts, with the steps to remove the old one so the
  list does not fill with dead ones. Wording to start from: "This is not the certificate this server
  had before. That is expected after the server was moved to another machine or reinstalled, or its
  data was lost, and every device then needs the new certificate. If none of these happened, do not
  install it." Where the notice can be acknowledged, its button is "Accept the new certificate".
- **The unreachable message gives a hint.** When the installed app cannot reach the server it cannot
  tell a changed certificate from a server that is off, so its message mentions the possibility and
  where to go: the server's QR code, which leads to the certificate panel. Seen in practice: after a
  switch to the bundled Caddy, an installed Flutter web app kept opening its saved files, showed no
  server and no update, and gave no clue why. About's Reload app already says the certificate may not
  be trusted when the server cannot be reached; the app's other "offline" states say nothing yet.

## Not scheduled

- **Showing the DNS record.** An idea from the notes: Set Up Another Device in Settings, beside the QR
  code, could show the exact DNS record needed and a link to a web search for the user's router model
  with terms such as "custom local DNS record", which covers the hardest step without the app knowing
  how any router works.
- **Guarding the install order.** Chrome refuses to register a service worker on a page with a
  certificate error, so a failed registration on an HTTPS page could make the certificate panel's link
  a prominent notice before the user adds the app to the Home Screen. Safari on an iPhone registered it
  on such a page (the install opened offline), so this cannot catch an iPhone, where the cost of the
  wrong order is the icon, and the panel's steps worked as written. Worth building only if Android
  installs made in the wrong order turn up.
