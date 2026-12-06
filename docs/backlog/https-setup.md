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
checks the desktop app's Caddy; 2 to 7 set up devices. Remove a step when it is done.

1. **Check the desktop app's Caddy on Windows and Mac**
   ([laptop-provisioning.md](laptop-provisioning.md#what-it-needs)): `skip_install_trust`, the Windows
   firewall prompt and the admin port on Windows. Done before the device steps so that they are built
   and tested against the setup most households will have.
2. **The server's link to Caddy.** Fetch and check the root certificate, compute its fingerprint, read
   Caddy's config for the HTTPS addresses and choose the name devices are given, the certificate route
   and `--certificate-fingerprint` (a print-and-exit option in `server/commandLine.ts`, which prints
   SHA-256 and SHA-1 and says whether the fingerprint matches the one the server remembers, from
   [below](#when-caddys-certificate-changes)). Every later step uses it.
3. **The certificate panel** ([installing the certificate](#installing-the-certificate)): the link on
   the Flutter build's first screen, the panel with steps for each kind of device, and the same panel in
   both apps' Settings. Then check on an iPhone that trusting the certificate before Add to Home Screen
   gives the installed app MyTV's icon, and that Caddy's certificate for the `.local` name works.
4. **Native Android trusts the certificate** ([native Flutter](#native-flutter)): the app opts in to
   user-installed certificates. Small, and tested on the same Android device as step 3.
5. **The QR code** in the desktop app's window and in Settings on the server's own machine.
6. **When Caddy's certificate changes** ([below](#when-caddys-certificate-changes)): remember the
   fingerprint, the notice and the hint in the unreachable message. Last of the device steps because it
   matters only once devices rely on the ones before.
7. **The written guide** ([setup guide](#setup-guide)). Written last because by then much of it is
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
each time it is shown.

- **The server chooses the name.** Caddy's sites answer on both names (`--caddyfile`). The `.home.arpa`
  name also works over a tailnet, but it needs a local DNS record, which most routers supplied by an
  internet provider cannot make (it takes something like pfSense, Pi-hole or AdGuard Home). The `.local`
  name is the server's mDNS name and needs no setup. So the server looks up its `.home.arpa` name with
  its own resolver, which is the household's DNS as the phones' is, and gives that name when it resolves
  to one of the server's own addresses, and `.local` otherwise. The app says nothing about the choice:
  not that `.local` works only at home, and not what switching later would take. It is the household's
  network that decides, and a caveat the household cannot act on is noise. Android before 12 does not
  resolve `.local` names, so such a phone needs the DNS record.
- **The addresses come from Caddy, and fall back to `.env`.** MyTV only listens on `PORT` and
  `FLUTTER_WEB_PORT`; the names and port devices use are in Caddy's config. So the server reads Caddy's
  running config from the admin interface (`GET /config/`) and takes the names and port of the site
  that forwards to `FLUTTER_WEB_PORT`. What Caddy is running is the truth, so it wins. When the admin
  interface does not answer (turned off, or Caddy in a container that does not expose it), the server
  uses the names and port from `.env`, which are what `--caddyfile` builds its config from, so a Caddy
  set up that way agrees with them by construction.

### Installing the certificate

- **A link on the Flutter build's first screen**, shown when it is loaded over HTTPS and the
  [certificate route](#the-certificate-route) says Caddy's authority is available: a text link such as
  "Browser warning about this server? Install its certificate", since it is used once per device and
  should not compete with the screen's own purpose. It opens the certificate panel, titled "Install this
  server's certificate".
- **Guarding the order.** Chrome refuses to register a service worker on a page with a certificate
  error, so a failed registration on an HTTPS page can make the link a prominent notice instead, before
  the user adds the app to the Home Screen. Safari on an iPhone registered it on such a page (the
  install opened offline), so this does not catch an iPhone, where the cost of the wrong order is the
  icon.
- **The panel**, in order:
  - what the certificate is and what trusting it means ([wording](#the-panels-wording));
  - a "Download the certificate" button (the route below);
  - the steps for the device, chosen from the browser and changeable, for iPhone, Android, Windows, Mac
    and Linux, since a computer may install the Flutter build too. On iPhone the last step is easy to
    miss, so it stands out. Android warns that the network may be monitored, which the steps should say
    to expect;
  - "Close and reopen the browser afterwards", then the Add to Home Screen steps;
  - how to remove the certificate later, under a disclosure ("Removing it later"), with the name the
    certificate is listed under.
- **Show the certificate's fingerprint.** On a first visit the panel arrives over the connection in
  question, so a certificate swapped on the way could come with a matching page. The risk is small at
  home, and the fingerprint lets a careful user compare it with one read on the server's machine:
  `--certificate-fingerprint`, which reads it from Caddy's admin interface without going through a
  browser, or the desktop app's window. Show SHA-256 and SHA-1, because Windows shows only SHA-1 (as
  *Thumbprint*), and the name and expiry date beneath them.

#### The panel's wording

Wording already tested on real devices, to start from. The device list is a select rather than a row of
options, which five names outgrow on a phone.

- **What it is:** "The connection to this server is encrypted with a certificate the server issued for
  itself. A browser warns about it until the certificate is installed on the device, once."
- **What trusting it means:** "Installing it trusts this server's certificate authority, which could
  then vouch for any website to that device. It belongs only on devices whose owner trusts whoever runs
  this server, and is worth removing once the server is no longer used."
- **iPhone and iPad:**
  1. Download the certificate in Safari and allow the configuration profile.
  2. In Settings, open General, then VPN & Device Management, and install the downloaded profile.
  3. In Settings, open General, then About, then Certificate Trust Settings, and turn on full trust for
     the certificate.

  Removing it: in Settings, open General, then VPN & Device Management; select the certificate's
  profile and choose Remove Profile.
- **Android:**
  1. Download the certificate.
  2. In Settings, search for "CA certificate" (usually under Security, then Encryption & credentials,
     then Install a certificate).
  3. Choose CA certificate, confirm the warning, and pick the downloaded file.

  Removing it: in Settings, search for "Trusted credentials" (usually under Security, then Encryption &
  credentials); on the User tab, select the certificate and choose Remove.
- **Windows:**
  1. Download the certificate.
  2. In File Explorer, open the Downloads folder and double-click root-certificate.crt. If Windows asks
     which app to use, choose Crypto Shell Extensions.
  3. Choose Install Certificate, then Current User.
  4. Choose "Place all certificates in the following store", then Browse, and select Trusted Root
     Certification Authorities. Any other store appears to work and does not.
  5. Accept the security warning.

  Note: "The browser's own certificate manager can import the file as well; the store to choose is the
  same." Removing it: press Windows+R and run certmgr.msc; open Trusted Root Certification Authorities,
  then Certificates; select the certificate and delete it.
- **Mac:**
  1. Download the certificate and open the file, which adds it to Keychain Access.
  2. In Keychain Access, open the certificate and expand Trust.
  3. Set "When using this certificate" to Always Trust.

  Removing it: open Keychain Access and search for the certificate by name; select it and delete it.
- **Linux:**
  1. Download the certificate.
  2. In the browser's settings, open the certificate manager and its Authorities list.
  3. Import the downloaded file and trust it for identifying websites.

  Removing it: in the browser's settings, open the certificate manager and its Authorities list; select
  the certificate and delete it.
- **Checking the fingerprint:** "To be sure the certificate came from this server, compare its SHA-256
  fingerprint on the device with this one, read from the server itself: Settings on a device that
  already trusts it, or the server's `--certificate-fingerprint` command." Where the page can be
  believed (Settings, on the server or a device that already trusts it), a box can take the fingerprint
  another device shows: "Matches this server's certificate." or "It does not match. That is a different
  certificate and should not be trusted." Not on a first visit, where a match announced by the page
  would mean nothing.

### The certificate route

- **The server asks Caddy, not the disk.** Caddy's admin interface listens on the same machine (the
  bundled Caddy's socket in its data folder, or `http://localhost:2019` for a household's own Caddy;
  `server/caddyAdmin.ts` reaches both) and answers `GET /pki/ca/local` with its built-in authority,
  including the root certificate. A MyTV route (for example `GET /api/https/caddy-root-certificate`)
  fetches it there and passes it on as `root-certificate.crt` (type `application/x-x509-ca-cert`), so
  MyTV needs neither Caddy's data folder nor permission to read it, and stays right when Caddy renews
  the authority. The browser cannot reach the admin interface itself, which is why the server does
  the asking. The route answers "not available" when Caddy does not respond or has no `local` authority
  yet (it creates one the first time a site uses `tls internal`), and the app then shows no certificate
  link.
- **Check what is passed on.** Parse the certificate and serve it only if it is a CA certificate, so a
  surprise from the admin interface is refused rather than handed to a phone.
- **The download installs as is.** Tested: the plain `.crt` installs on an iPhone and, once trusted,
  does what it should; no Apple profile (`.mobileconfig`) is needed.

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

### Downloading it again later

A device that already uses the app may need the certificate again (a reset phone, a new browser), and a
computer may want it for the web app's optional HTTPS address. The React app's Settings and the Flutter
app's settings offer the same certificate panel when the route says the authority is available. With
the Tailscale setup (no Caddy authority) there is none.

### Native Flutter

On iOS, a fully trusted root also covers apps, so a native install needs nothing more. Android apps
ignore user-installed certificates unless the app opts in, so the Android build adds a
`network_security_config.xml` that trusts user certificates; without it a native install on Android
cannot reach the Caddy address even after the certificate is installed. Chrome on Android trusts them
already, so the Flutter web build there needs only the certificate.

History: the May HTTPS work (`4f8b4e4`) had the server make its own authority and serve it as an Apple
profile (`/api/https/ca`); it was removed with the server's own HTTPS in `0275ae0`. With Caddy owning
HTTPS, MyTV only needs to pass Caddy's certificate on.
