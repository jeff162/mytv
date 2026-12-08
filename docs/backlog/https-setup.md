# HTTPS Setup Help

Help a household serve the Flutter web build that phones install ([flutter-web.md](flutter-web.md))
over HTTPS, which an installed web app needs to open without a connection. The React web app needs no
HTTPS ([architecture.md](../architecture.md#local-app-hosting-household-instance)).

Caddy is part of a household's setup ([ADR-023](../decisions.md)): the desktop app
([architecture.md](../architecture.md#desktop-app-electron)) and the headless Linux packages
([architecture.md](../architecture.md#headless-linux-server-packages)) bundle it and run it. Setting up
a device is built (the QR code for the Flutter build's HTTPS address, the certificate panel, and the
server's link to Caddy), and so is the notice when Caddy's certificate changes, with the reasons for
both ([architecture.md](../architecture.md#local-app-hosting-household-instance)). What remains is the
written guide.

## Build order

Remove a step when it is done.

1. **The written guide** ([setup guide](#setup-guide)). Much of it is now "run `--caddyfile`" and
   "scan the QR code", and the rest is DNS and the choice between the two setups.

## Setup guide

Write a "HTTPS with Caddy" guide (README or `DEVELOPMENT.md`): choosing between the two setups below,
the DNS record and how to find the router's setting, `--caddyfile` for a household running its own
Caddy, and setting up each device from the QR code.

### The two setups that work

Both tested with an iPhone installing the PWA from Safari (Share → Add to Home Screen):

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

## Not scheduled

- **Showing the DNS record.** Set Up Another Device in Settings, beside the QR code, could show the
  exact DNS record needed and a link to a web search for the user's router model with terms such as
  "custom local DNS record", which covers the hardest step without the app knowing how any router
  works.
- **Guarding the install order.** Chrome refuses to register a service worker on a page with a
  certificate error, so a failed registration on an HTTPS page could make the certificate panel's link
  a prominent notice before the user adds the app to the Home Screen. Safari on an iPhone registered it
  on such a page (the install opened offline), so this cannot catch an iPhone, where the cost of the
  wrong order is the icon, and the panel's steps worked as written. Worth building only if Android
  installs made in the wrong order turn up.
