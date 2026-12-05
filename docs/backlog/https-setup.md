# HTTPS Setup Help

Help a household serve MyTV over HTTPS, which an installed web app (the React app, or the Flutter web
build that phones install, see [flutter-web.md](flutter-web.md)) needs to open without a
connection: a setup guide, and a setup page that gets each device to trust Caddy's certificate and then
install the app.

Caddy is part of a household's setup ([ADR-023](../decisions.md)): the desktop app is meant to bundle
it ([laptop-provisioning.md](laptop-provisioning.md)) and the headless Linux package to install it
([server-packages.md](server-packages.md)). This file covers what every setup shares: choosing an
address, and getting each device to trust Caddy's certificate.

The owner's own setup already works, so this is for making it repeatable for others. The owner's
working notes are in `notes/config-notes.md`, which is kept out of the repository (`notes/` is in
`.gitignore`), and are the starting point for the guide.

## Build order

This work is spread over three files, because each server setup has its own: this one for what every
setup shares, [laptop-provisioning.md](laptop-provisioning.md) for the desktop app and
[server-packages.md](server-packages.md) for headless Linux. This is the order to build it in, and the
reason each step is where it is. Caddy's config already comes from `.env`, printed by `--caddyfile`
([architecture.md](../architecture.md#local-app-hosting-household-instance)). Step 1 is groundwork;
2 and 3 put Caddy on every kind of server; 4 to 9 set up devices. Remove a step when it is done.

1. **Check the setup page's probes on real devices.** Confirm that a plain-HTTP page can tell a trusted
   certificate from an untrusted one and from a name that does not resolve
   ([the setup page](#the-setup-page)), in Safari on an iPhone and in Chrome on Android, for both the
   `.home.arpa` and the `.local` name. Also confirm that Caddy's certificate for the `.local` name
   works on an iPhone, since a device whose `.home.arpa` name does not resolve installs from it. The
   page's design depends on it: if a browser refuses the probes, the page falls back to a manual "Check
   again" with no automatic redirect, and that is better known before it is built. A throwaway page
   runs the probes and prints what each phone reports: `node --import tsx scripts/https-probe-check.ts`
   on the server's machine with MyTV stopped, since it takes MyTV's port (instructions at the top of
   the script). Record the results here, then
   delete the script.
2. **Bundle Caddy in the desktop app** ([laptop-provisioning.md](laptop-provisioning.md)): ship the
   binary, write its config with the server's generator (`server/caddy.ts`), and settle
   `skip_install_trust`, the Windows firewall prompt and the licenses. Done before the device steps so that they are built and tested
   against the setup most households will have.
3. **The headless Linux package** ([server-packages.md](server-packages.md)): `--systemd-unit`, the
   `.deb` and tarball, and whether Caddy is bundled or a dependency. It needs no other step, so it can
   run alongside step 2 or the device steps, but it comes before the device steps finish so that they
   are tested on both kinds of server.
4. **The server's link to Caddy.** Fetch and check the root certificate, compute its fingerprint, read
   Caddy's config for the HTTPS addresses, the certificate route and `--certificate-fingerprint`.
   Every later step uses it.
5. **The setup page**, with steps for iPhone and Android, and the "Download Caddy certificate" button
   in both apps' Settings ([downloading it again later](#downloading-it-again-later)).
6. **Native Android trusts the certificate** ([native Flutter](#native-flutter)): the app opts in to
   user-installed certificates. Small, and tested on the same Android device as step 5.
7. **The QR code** in the desktop app's window and in Settings on the server's own machine.
8. **When Caddy's certificate changes** ([below](#when-caddys-certificate-changes)): remember the
   fingerprint, the notice and the hint in the unreachable message. Last of the device steps because it
   matters only once devices rely on the ones before.
9. **The written guide** ([setup guide](#setup-guide)). Written last because by then much of it is
   "run `--caddyfile`" and "scan the QR code", and the rest is DNS and the choice between the two
   setups.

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
   install and trust Caddy's root certificate. This is the hard part, and what
   [setting up a device](#setting-up-a-device) is for.

## Setup guide

Write a "HTTPS with Caddy" guide (README or `DEVELOPMENT.md`) from the notes: choosing between the two
setups, the DNS record and how to find the router's setting, the Caddyfile, and installing the
certificate. The notes' Caddy section is not written yet.

An idea from the notes for later: the [setup page](#the-setup-page) could show the exact DNS record
needed and a link to a web search for the user's router model with terms such as "custom local DNS
record", which covers the hardest step without the app knowing how any router works.

## Setting up a device

The order is what matters: a device must trust Caddy's certificate **before** it installs the app from
the HTTPS address, or the install is made from an address the browser does not trust. A service worker
runs only on a secure page, so that install would not open offline (whether Safari refuses outright or
installs a broken app is still to be checked). A download button in Settings, reached over HTTPS, gets
this backwards: a new phone has to accept a certificate warning to reach it, and in the React app on
the web app's HTTPS port, not the Flutter build it actually wants. So the first stop for a new device
is a page that needs no certificate.

### The setup page

- **On the plain-HTTP port, not a new one.** The server already listens on `PORT` over plain HTTP on
  the whole network, so the page is a route there (for example `/setup`). It needs no third port. Caddy
  cannot share one port between the setup page and the HTTPS site in a way that helps: its
  `http_redirect` listener wrapper sends every plain-HTTP request on an HTTPS port to HTTPS, including
  those from devices that do not trust the certificate yet, which is exactly the case the page is for.
- **The device installs from the `.home.arpa` name if it resolves there, and otherwise from
  `.local`.** Caddy's sites answer on both (`--caddyfile`). The `.home.arpa` name also works over a
  tailnet, but it needs a local DNS record, which most routers supplied by an internet provider cannot
  make (it takes something like pfSense, Pi-hole or AdGuard Home). The `.local` name is the server's
  mDNS name and needs no setup. So the page probes the `.home.arpa` name over plain HTTP on `PORT`; if
  it answers, that is the name, and if not, the page uses `.local`. The page says nothing about the
  choice: not that `.local` works only at home, and not what switching later would take. It is the
  household's network that decides, and a caveat the household cannot act on is noise.
- **A device that already trusts the certificate goes straight on.** The page probes the Flutter
  build's HTTPS address on the chosen name with a `no-cors` fetch: it resolves when the device trusts
  the certificate and fails when it does not. On success the page sends the device on to install the
  app instead of showing the certificate steps. A probe to the same name over plain HTTP on `PORT`
  tells the two failures apart: if that also fails, the name does not resolve, so the page says that
  rather than blaming the certificate. With the `.local` fallback this happens only when neither name
  resolves (mDNS blocked, such as on guest Wi-Fi with client isolation). The probes are untested; step
  1 of the [build order](#build-order) checks them on iPhone and Android.
- **For a device that does not trust it yet**, in order:
  - a "Download certificate" link (the route below);
  - the steps for the device's platform, chosen from the browser. On iPhone the last step is easy to
    miss, so it stands out: download in Safari, install the downloaded profile in Settings, then turn
    on full trust under Settings › General › About › Certificate Trust Settings. On Android it is
    installed from Settings rather than by opening the download (Security › Encryption & credentials ›
    Install a certificate › CA certificate; the path varies by maker), and Android warns that the network
    may be monitored, which the steps should say to expect;
  - a "Check again" button that reruns the probe, and moves on to the install step when it succeeds;
  - the install step: the Flutter build's HTTPS address and the Add to Home Screen steps.
- **Show the certificate's fingerprint.** Handing a certificate authority out over plain HTTP could be
  tampered with by something else on the network. The risk is small at home, and the fingerprint lets
  a careful user compare it with one read on the server's machine: `--certificate-fingerprint`
  ([server-packages.md](server-packages.md#command-line-tools)), which reads it from Caddy without
  going through a browser, or the desktop app's window.
- **The page asks Caddy for the HTTPS addresses, and falls back to `.env`.** MyTV only listens on
  `PORT` and `FLUTTER_WEB_PORT`; the names and ports devices use are in Caddy's config, and a phone that
  scanned the QR code arrives at the LAN address, so its request does not name them either. So the
  server reads Caddy's running config from the admin interface (`GET /config/`) and takes the names and
  port of the site that forwards to `FLUTTER_WEB_PORT` (and of the one that forwards to `PORT`, for the
  web app). What Caddy is running is the truth, so it wins. When the admin interface does not answer
  (turned off, or Caddy in a container that does not expose it), the server uses the names and
  ports from `.env`, which are what `--caddyfile` builds its config from, so a Caddy set up that way
  agrees with them by construction.

### Getting to the page: a QR code

The desktop app's window, and the React app's Settings on the server's own machine, show a QR code
for the setup page, so a phone scans it rather than typing an address. The code uses the machine's LAN
address rather than either name, so it works even when neither resolves, and the page's probes then
choose the name or report that neither works. It is generated each time it is shown, so a changed LAN address is no
problem.

### The certificate route

- **The server asks Caddy, not the disk.** Caddy's admin interface listens on the same machine
  (`http://localhost:2019` by default) and answers `GET /pki/ca/local` with its built-in authority,
  including the root certificate. A MyTV route (for example `GET /api/https/caddy-root-certificate`)
  fetches it there and passes it on as `root-certificate.crt` (type `application/x-x509-ca-cert`), so
  MyTV needs neither Caddy's data folder nor permission to read it, and stays right when Caddy renews
  the authority. The browser cannot reach `localhost:2019` itself, which is why the server does the
  asking. The route answers "not available" when Caddy does not respond or has no `local` authority
  yet (it creates one the first time a site uses `tls internal`), and the setup page then says HTTPS
  is not set up rather than offering a download.
- **Check what is passed on.** Parse the certificate and serve it only if it is a CA certificate, so a
  surprise from the admin interface is refused rather than handed to a phone.
- **The download installs as is.** Tested: the plain `.crt` installs on an iPhone and, once trusted,
  does what it should; no Apple profile (`.mobileconfig`) is needed.

### When Caddy's certificate changes

Devices trust Caddy's root certificate, not the certificates it issues from it, so Caddy's routine
renewals change nothing on a device. The root changes only when Caddy makes a new authority: its data
folder was lost or wiped, Caddy was reinstalled, or the server moved to another machine. Then every
device's trust is for the old root, and the installed app cannot reach the server at all. On the
device this looks like the server being offline, and an HTTPS page cannot probe a plain-HTTP address
to find out why, so the place to notice is the server.

- **The server remembers the first fingerprint it sees**, in its database beside the `instance` row,
  so it moves with a backup. A restore on a new machine with its own Caddy is then reported as a
  change, which it is for every device.
- **A different fingerprint raises a notice that stays until acknowledged**: in the desktop app's
  window, in the React app's Settings, and at startup in the server's log. It says what happened (Caddy
  has a new certificate authority; every device needs the new certificate before it can connect
  again), names the likely causes above, and links to the setup page and its QR code. Acknowledging it
  stores the new fingerprint. It stays rather than showing once because each device has to be visited,
  and that may take days.
- **The setup page notes it too**, so a device sent there after the change sees that this is a new
  certificate replacing one it already trusts, with the steps to remove the old one (iPhone: Settings ›
  General › VPN & Device Management) so the list does not fill with dead ones.
- **The unreachable message gives a hint.** When the installed app cannot reach the server it cannot
  tell a changed certificate from a server that is off, so its message mentions the possibility and
  where to go: the setup page, from the server's QR code.

### Downloading it again later

A device that already uses the app may need the certificate again (a reset phone, a new browser). The
React app's Settings and the Flutter app's settings offer a "Download Caddy certificate" button when
loaded over HTTPS and the route says the authority is available, with the same steps. Over plain HTTP,
or with the Tailscale setup (no Caddy authority), there is no button.

### Native Flutter

On iOS, a fully trusted root also covers apps, so a native install needs nothing more. Android apps
ignore user-installed certificates unless the app opts in, so the Android build adds a
`network_security_config.xml` that trusts user certificates; without it a native install on Android
cannot reach the Caddy address even after the certificate is installed. Chrome on Android trusts them
already, so the Flutter web build there needs only the certificate.

History: the May HTTPS work (`4f8b4e4`) had the server make its own authority and serve it as an Apple
profile (`/api/https/ca`); it was removed with the server's own HTTPS in `0275ae0`. With Caddy owning
HTTPS, MyTV only needs to pass Caddy's certificate on.
