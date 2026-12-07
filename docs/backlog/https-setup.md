# HTTPS Setup Help

Help a household serve the Flutter web build that phones install ([flutter-web.md](flutter-web.md))
over HTTPS, which an installed web app needs to open without a connection: a setup guide, and help in
the app for getting each device to trust Caddy's certificate before it installs the app. The React web
app needs no HTTPS ([architecture.md](../architecture.md#local-app-hosting-household-instance)).

Caddy is part of a household's setup ([ADR-023](../decisions.md)): the desktop app
([architecture.md](../architecture.md#desktop-app-electron)) and the headless Linux packages
([architecture.md](../architecture.md#headless-linux-server-packages)) bundle it and run it. This file covers what every
setup shares: choosing an address, and getting each device to trust Caddy's certificate.

The owner's own setup already works, so this is for making it repeatable for others. The owner's
working notes are in `notes/config-notes.md`, which is kept out of the repository (`notes/` is in
`.gitignore`), and are the starting point for the guide.

## Build order

This work is spread over two files: this one for what every setup shares, and
[laptop-provisioning.md](laptop-provisioning.md) for the desktop app. This is the order to build it in,
and the reason each step is where it is. Caddy's config already comes from `.env`, printed by
`--caddyfile` ([architecture.md](../architecture.md#local-app-hosting-household-instance)). Step 1
checks the desktop app's Caddy; 2 to 4 set up devices, on the server's link to Caddy that is already
built (the root certificate, its fingerprint and the address devices are given;
[architecture.md](../architecture.md#local-app-hosting-household-instance)). Remove a step when it is
done.

1. **Check the desktop app's Caddy on a Mac**
   ([laptop-provisioning.md](laptop-provisioning.md#what-it-needs)): `skip_install_trust`, and Caddy
   starting and stopping with the app. Windows is checked. Done before the device steps so that they
   are built and tested against the setup most households will have.
2. **The QR code** in the desktop app's window and in Settings on the server's own machine.
3. **When Caddy's certificate changes** ([below](#when-caddys-certificate-changes)): remember the
   fingerprint, the notice, the hint in the unreachable message, and `--certificate-fingerprint` saying
   whether the fingerprint matches the one the server remembers. Last of the device steps because it
   matters only once devices rely on the ones before.
4. **The written guide** ([setup guide](#setup-guide)). Written last because by then much of it is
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
   Tailscale and remotely with it. Without a DNS record, the server's own `.local` name works instead,
   on the home network only. It needs a local DNS record (router "host override" or a service
   such as Pi-hole), and Caddy in front of MyTV issuing the certificate from its built-in authority
   (`tls internal`). No public authority issues certificates for `home.arpa`, so each device must
   install and trust Caddy's root certificate. This is the hard part, and what
   [setting up a device](#setting-up-a-device) is for.

## Setup guide

Write a "HTTPS with Caddy" guide (README or `DEVELOPMENT.md`) from the notes: choosing between the two
setups, the DNS record and how to find the router's setting, the Caddyfile, and installing the
certificate. The notes' Caddy section is not written yet.

An idea from the notes for later: Settings on the server's machine, beside the QR code, could show the
exact DNS record needed and a link to a web search for the user's router model with terms such as "custom local DNS
record", which covers the hardest step without the app knowing how any router works.

## Setting up a device

The order is what matters: a device must trust Caddy's certificate **before** it installs the app from
the HTTPS address, or the install is made from an address the browser does not trust. On an iPhone
such an install opens offline, keeps changes made offline and syncs them, but has a letter in place of
MyTV's icon.

Found with a probe page on real phones:

- Safari on an iPhone resolves the server's `.local` name; Chrome on Android 10 does not resolve
  `.local` names at all. With a DNS record, both reach the `.home.arpa` name.
- Once the warning has been tapped past, Chrome and Safari both let a page's `fetch` to that address
  succeed without the certificate being trusted, so a fetch cannot tell whether a device trusts it.
- Safari offers Add to Home Screen on a page whose certificate was tapped past.

The flow: the phone opens the Flutter build's HTTPS address, taps past the browser's warning once, and
the app's first screen links to the certificate and the steps for installing it. After the browser is
closed and reopened the warning is gone, and that is the check: nothing has to be probed. An earlier
design put a setup page on the plain-HTTP port that probed the HTTPS address with `fetch` to find out
whether the device trusted the certificate. It was dropped as more machinery for the same result:
tapping past one warning is no more work than reaching a separate page, and the warning going away is a
check the user can see.

### Getting to the app: a QR code

The desktop app's window, and the React app's Settings on the server's own machine, show a QR code for
the Flutter build's HTTPS address, so a phone scans it rather than typing an address. It is generated
each time it is shown, from the address `GET /api/https` gives
([architecture.md](../architecture.md#local-app-hosting-household-instance)). Android before 12 does
not resolve `.local` names, so such a phone needs the DNS record.

The address is also printed as text under the code, for a phone that cannot scan it and so the owner
can see where the code points. A separate HTTPS address line in the desktop app's window was
considered and dropped in favor of this: the text and the code show the same address from the same
place.

### Installing the certificate

The panel and its links are built
([architecture.md](../architecture.md#local-app-hosting-household-instance)), with their text in
`shared/certificate-panel.json`. Its steps were checked on devices and worked as written: on an
iPhone, trusting the certificate before Add to Home Screen gives the installed app MyTV's icon, and
Caddy's certificate for the `.local` name works. On Android, once the certificate is installed and
the page reloaded, Chrome offers to install the app, and the install runs from the Home Screen. Not
built:

- **The fingerprint in the desktop app's window**, beside the QR code, as a second place to read it on
  the server's machine besides `--certificate-fingerprint`. On a first visit the panel arrives over the
  connection in question, so a certificate swapped on the way could come with a matching page; the
  fingerprint read on the server is what a careful user compares.

Not scheduled: **guarding the order.** Chrome refuses to register a service worker on a page with a
certificate error, so a failed registration on an HTTPS page could make the link a prominent notice
before the user adds the app to the Home Screen. Safari on an iPhone registered it on such a page (the
install opened offline), so this cannot catch an iPhone, where the cost of the wrong order is the
icon, and the panel's steps worked as written. Worth building only if Android installs made in the
wrong order turn up.

Decided against: **a box in the apps for comparing a fingerprint.** A page served over the connection
in question can announce a match whatever it is given, and a device cannot check its own certificate
with pages that certificate vouches for. A box only on a device already checked would need the app to
know that it was, which it cannot: the check is the user's comparison, and nothing in MyTV sees it.
Every household also starts with no checked device. The check is `--check-certificate` on the server,
with the fingerprint copied from the device's own certificate details (an iPhone can copy it from VPN
& Device Management).

### The download installs as is

Tested: the plain `.crt` installs on an iPhone and, once trusted, does what it should; no Apple
profile (`.mobileconfig`) is needed.

### When Caddy's certificate changes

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

### Native Flutter

On iOS, a fully trusted root also covers apps, so a native install needs nothing more. Android apps
ignore user-installed certificates unless the app opts in, so the Android build adds a
`network_security_config.xml` that trusts user certificates; without it a native install on Android
cannot reach the Caddy address even after the certificate is installed. That is not scheduled
([misc.md](misc.md#native-android-app-trusting-caddys-certificate)), since the native app has to be
sideloaded. Chrome on Android trusts user certificates already, so the Flutter web build there needs
only the certificate, as tested on a phone.

History: the May HTTPS work (`4f8b4e4`) had the server make its own authority and serve it as an Apple
profile (`/api/https/ca`); it was removed with the server's own HTTPS in `0275ae0`. With Caddy owning
HTTPS, MyTV only needs to pass Caddy's certificate on.
