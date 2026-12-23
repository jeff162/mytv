// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin
// Generated from shared/certificate-panel.json by `npm run gen:shared-messages`.
// Do not edit by hand.

/// The certificate panel's text, the same in the web app and Flutter.
abstract final class CertificatePanelText {
  static const title = "Server Certificate";
  static const subtitle = "Install on this device";
  static const link =
      "Browser warning about this server? Install its certificate";
  static const changedNote =
      "This certificate replaces the server's previous one. If this device has the old one, remove it (see Removing it later). An installed MyTV app works again once the new certificate is trusted, with no need to reinstall it.";
  static const whatItIs =
      "The connection to this server is encrypted with a certificate issued by the server. Installing MyTV as a web app requires a trusted certificate. Until the certificate is installed and marked as trusted, the browser keeps warning about this server.";
  static const whatTrustingMeans =
      "Installing the certificate tells this device to trust anything this server vouches for, and that could be any website, not just MyTV. Best practice is to remove this if it is no longer needed.";
  static const download = "Download the certificate";
  static const copyAddress = "Copy address";
  static const addressCopied = "Copied. Paste it into Safari.";
  static const openInSafari = "Open in Safari";
  static const deviceLabel = "Steps for";
  static const reopen =
      "Afterwards, close the browser and open this address again. Once the certificate is trusted, the warning is gone.";
  static const installTitle = "Then install MyTV";
  static const removingTitle = "Removing it later";
  static const listedAs = "It is listed as {name}.";
  static const sameName =
      "Other servers' certificates can have the same name; the fingerprint below tells them apart.";
  static const fingerprintTitle = "Checking the fingerprint";
  static const fingerprintNote =
      "After downloading, copy the SHA-256 fingerprint from the certificate's details on this device. To confirm it came from this server, validate it with 'mytv --check-certificate' on the server.";
  static const fingerprintCaption = "The certificate's fingerprints";
  static const sha1Note =
      "Windows shows the SHA-1 fingerprint, as its Thumbprint.";
  static const expires = "Expires {date}";

  static const devices = <CertificateDeviceText>[
    CertificateDeviceText(
      id: "iphone",
      name: "iPhone and iPad",
      steps: [
        "Use Safari. Other browsers on iPhone and iPad can download the certificate but cannot install it. If this page is open in another browser, copy its address into Safari.",
        "Download the certificate and allow the configuration profile.",
        "In Settings, open General, then VPN & Device Management, and install the downloaded profile.",
        "In Settings, open General, then About, then Certificate Trust Settings, and turn on full trust for the certificate.",
      ],
      lastStepStandsOut: true,
      firstStepCopiesAddress: true,
      note: "",
      install: "In Safari, tap Share, then Add to Home Screen.",
      removing:
          "In Settings, open General, then VPN & Device Management; select the certificate's profile and choose Remove Profile.",
    ),
    CertificateDeviceText(
      id: "android",
      name: "Android",
      steps: [
        "Download the certificate.",
        "In Settings, search for \"CA certificate\" (usually under Security, then Encryption & credentials, then Install a certificate).",
        "Choose CA certificate, confirm the warning, and pick the downloaded file.",
      ],
      lastStepStandsOut: false,
      firstStepCopiesAddress: false,
      note:
          "Android then says the network may be monitored. That is expected for a certificate installed this way.",
      install: "In Chrome's menu, tap Add to Home screen, then Install.",
      removing:
          "In Settings, search for \"Trusted credentials\" (usually under Security, then Encryption & credentials); on the User tab, select the certificate and choose Remove.",
    ),
    CertificateDeviceText(
      id: "windows",
      name: "Windows",
      steps: [
        "Download the certificate.",
        "In File Explorer, open the Downloads folder and double-click root-certificate.crt. If Windows asks which app to use, choose Crypto Shell Extensions.",
        "Choose Install Certificate, then Current User.",
        "Choose \"Place all certificates in the following store\", then Browse, and select Trusted Root Certification Authorities. Any other store appears to work and does not.",
        "Accept the security warning.",
      ],
      lastStepStandsOut: false,
      firstStepCopiesAddress: false,
      note:
          "The browser's own certificate manager can import the file as well; the store to choose is the same.",
      install:
          "In Chrome or Edge, choose the install button at the right of the address bar.",
      removing:
          "Press Windows+R and run certmgr.msc; open Trusted Root Certification Authorities, then Certificates; select the certificate and delete it.",
    ),
    CertificateDeviceText(
      id: "mac",
      name: "Mac",
      steps: [
        "Download the certificate and open the file, which adds it to Keychain Access.",
        "In Keychain Access, open the certificate and expand Trust.",
        "Set \"When using this certificate\" to Always Trust.",
      ],
      lastStepStandsOut: false,
      firstStepCopiesAddress: false,
      note: "",
      install:
          "In Safari, choose File, then Add to Dock. In Chrome, choose the install button at the right of the address bar.",
      removing:
          "Open Keychain Access and search for the certificate by name; select it and delete it.",
    ),
    CertificateDeviceText(
      id: "linux",
      name: "Linux",
      steps: [
        "Download the certificate.",
        "In the browser's settings, open the certificate manager and its Authorities list.",
        "Import the downloaded file and trust it for identifying websites.",
      ],
      lastStepStandsOut: false,
      firstStepCopiesAddress: false,
      note: "",
      install:
          "In Chrome, choose the install button at the right of the address bar.",
      removing:
          "In the browser's settings, open the certificate manager and its Authorities list; select the certificate and delete it.",
    ),
  ];

  /// The text as shared/certificate-panel.json holds it, for the test that
  /// checks this file against it.
  static Map<String, Object> toJson() => {
    'title': title,
    'subtitle': subtitle,
    'link': link,
    'changedNote': changedNote,
    'whatItIs': whatItIs,
    'whatTrustingMeans': whatTrustingMeans,
    'download': download,
    'copyAddress': copyAddress,
    'addressCopied': addressCopied,
    'openInSafari': openInSafari,
    'deviceLabel': deviceLabel,
    'reopen': reopen,
    'installTitle': installTitle,
    'removingTitle': removingTitle,
    'listedAs': listedAs,
    'sameName': sameName,
    'fingerprintTitle': fingerprintTitle,
    'fingerprintNote': fingerprintNote,
    'fingerprintCaption': fingerprintCaption,
    'sha1Note': sha1Note,
    'expires': expires,
    'devices': [for (final device in devices) device.toJson()],
  };
}

/// One kind of device's steps for installing the certificate.
class CertificateDeviceText {
  const CertificateDeviceText({
    required this.id,
    required this.name,
    required this.steps,
    required this.lastStepStandsOut,
    required this.firstStepCopiesAddress,
    required this.note,
    required this.install,
    required this.removing,
  });

  final String id;
  final String name;
  final List<String> steps;

  /// The last step is easy to miss, so it is shown apart from the rest.
  final bool lastStepStandsOut;

  /// The first step has buttons that open the server's address in Safari and copy it, for an
  /// iPhone, where only Safari can install the certificate.
  final bool firstStepCopiesAddress;

  /// Shown after the steps; empty for none.
  final String note;

  /// How to install MyTV once the certificate is trusted.
  final String install;
  final String removing;

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'steps': steps,
    'lastStepStandsOut': lastStepStandsOut,
    'firstStepCopiesAddress': firstStepCopiesAddress,
    'note': note,
    'install': install,
    'removing': removing,
  };
}
