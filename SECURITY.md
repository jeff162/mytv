# Security Policy

## Reporting a vulnerability

Please report security problems privately rather than in a public issue, using the **Report a vulnerability** button on this repository's **Security** tab. That opens a private advisory that only the maintainer can see.

A useful report includes:

- the MyTV version, shown on the About screen, or the commit
- how MyTV is running: the desktop app on Windows or Mac, the headless Linux server, the phone app, or the web app in a browser
- what an attacker can reach, and the steps to reproduce it

MyTV is maintained by one person. Expect an acknowledgement within a week, and please allow reasonable time for a fix before disclosing publicly. Credit is given in the release notes unless you prefer to stay anonymous.

## Supported versions

Fixes go into `main` and the next release. Only the latest release is supported; there are no backports to earlier versions.

## Scope

MyTV is built for a household network, and the [Trust Model](./README.md#trust-model--deployment-assumptions) in the README describes what it does and doesn't protect. Reports about these are welcome:

- A way for a device outside the household network to reach the server or its data.
- Injection of any kind: script injection through show details, TMDB data, share messages or backups, SQL injection, or a path in a backup or share import that reaches outside where it should.
- A backup or share message whose import does more than add the data it lists.
- The HTTPS setup: the server's certificate key readable by something other than MyTV, or Caddy reconfigurable by something other than MyTV.
- A vulnerability in a dependency that MyTV's own code actually uses.

These are known and by design, so reports about them will be closed with a pointer here:

- **There is no sign-in.** Anyone on the household network can pick a profile and use the app. MyTV is not meant to be exposed to the internet; use Tailscale or a similar VPN for access away from home.
- **Backups are not encrypted.** The integrity hash detects damage and tampering; it doesn't hide the contents.
- **Share messages are not encrypted.** Anyone who sees one can read it, and anyone who knows a profile ID can send recommendations in that profile's name.
- **Trusting the server's certificate trusts it for every website.** That's how a root certificate works. `mytv --check-certificate` on the server confirms the certificate a device is about to trust.
- Findings from automated scanners with no path to impact, including alerts in build and development tools that aren't part of the app.
