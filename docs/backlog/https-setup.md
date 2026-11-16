# HTTPS Setup Help

Help a household serve MyTV over HTTPS, which an installed web app (the React app, or the Flutter web
build that phones install, see [flutter-web.md](flutter-web.md)) needs to open without a
connection: a setup guide, and a way to install the local certificate authority from the app itself.

Caddy is part of a household's setup ([ADR-023](../decisions.md)): the desktop app is meant to bundle
it ([laptop-provisioning.md](laptop-provisioning.md)) and the headless Linux package to install it
([server-packages.md](server-packages.md)). This file covers what every setup shares: choosing an
address, and getting each device to trust Caddy's certificate.

Deferred because the owner's own setup already works; this is for making it repeatable for others. The
owner's working notes are in `notes/config-notes.md`, which is kept out of the repository (`notes/` is
in `.gitignore`), and are the starting point for the guide.

## The two setups that work

From those notes, both tested with an iPhone installing the PWA from Safari (Share → Add to Home
Screen):

1. **Tailscale only.** Open the server's Tailscale HTTPS address
   (`https://<server>.<tailnet>.ts.net:3000`) with HTTPS certificates turned on for the tailnet.
   Tailscale's certificates are publicly trusted, so nothing is installed on the phone, but Tailscale
   must be connected whenever the app is used, even at home.
2. **Local DNS and Caddy.** One name, `<host>.home.arpa`, resolves to the server's fixed LAN address on
   the home network and over Tailscale, so the phone has a single install that works on Wi-Fi without
   Tailscale and remotely with it. It needs a local DNS record (router "host override" or a service
   such as Pi-hole), and Caddy in front of MyTV issuing the certificate from its built-in authority
   (`tls internal`). No public authority issues certificates for `home.arpa`, so each device must
   install and trust Caddy's root certificate. This is the hard part, and what the button below is
   for.

## Setup guide

Write a "HTTPS with Caddy" guide (README or `DEVELOPMENT.md`) from the notes: choosing between the two
setups, the DNS record and how to find the router's setting, the Caddyfile, and installing the
certificate. The notes' Caddy section is not written yet.

An idea from the notes for later: the setup page could show the exact DNS record needed and a link to
a web search for the user's router model with terms such as "custom local DNS record", which covers the
hardest step without the app knowing how any router works.

## Download Caddy's certificate from Settings

- **No setting to turn it on.** When the web app is loaded over HTTPS, the Settings page asks the
  server whether Caddy's authority is available, and shows a "Download Caddy certificate" button only
  if it is. Over plain HTTP, or with the Tailscale setup (no Caddy authority), there is no button.
- **The server asks Caddy, not the disk.** Caddy's admin interface listens on the same machine
  (`http://localhost:2019` by default) and answers `GET /pki/ca/local` with its built-in authority,
  including the root certificate. A MyTV route (for example `GET /api/https/caddy-root-certificate`)
  fetches it there and passes it on as `root-certificate.crt` (type `application/x-x509-ca-cert`), so
  MyTV needs neither Caddy's data folder nor permission to read it, and stays right when Caddy renews
  the authority. The browser cannot reach `localhost:2019` itself, which is why the server does the
  asking. The route answers "not available" when Caddy does not respond or has no `local` authority
  yet (it creates one the first time a site uses `tls internal`).
- **Check what is passed on.** Parse the certificate and serve it only if it is a CA certificate, so a
  surprise from the admin interface is refused rather than handed to a phone.
- **The download installs as is.** Tested: the plain `.crt` installs on an iPhone and, once trusted,
  does what it should; no Apple profile (`.mobileconfig`) is needed. Beside the button, give the iPhone
  steps, because the last one is easy to miss: download in Safari, install the downloaded profile in
  Settings, then turn on full trust under Settings › General › About › Certificate Trust Settings.
- **First visit.** Until the certificate is trusted, Safari warns once when the HTTPS address is
  opened; accepting the warning is what reaches the button. Say so in the steps.
- **Flutter.** On iOS, a fully trusted root also covers apps, so the installed app needs nothing.
  Android apps ignore user-installed certificates unless the app opts in, which matters only if an
  Android device uses the Caddy address.

History: the May HTTPS work (`4f8b4e4`) had the server make its own authority and serve it as an Apple
profile (`/api/https/ca`); it was removed with the server's own HTTPS in `0275ae0`. With Caddy owning
HTTPS, MyTV only needs to pass Caddy's certificate on.
