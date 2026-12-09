// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../generated/certificate_panel_text.dart';
import '../theme/mytv_theme.dart';
import '../theme/web_widgets.dart';
import 'certificate_panel_page.dart';
import 'server_certificate.dart';

/// The first screen of the web build in a browser tab on its HTTPS address,
/// with or without a profile: the steps that put MyTV on the device, in the
/// order that works.
///
/// - Profile setup waits for the installed app, because on an iPhone a Home
///   Screen app has storage of its own, apart from Safari's, so a profile
///   set up in the tab is not in the app. (Android and desktop browsers share
///   it, where the order matters less.)
/// - The same steps serve a device that already has MyTV and came back for a
///   new certificate: the two differ only at the end, so the last step forks
///   there rather than asking up front. The tab cannot tell them apart, since
///   on an iPhone it sees none of the installed app's storage.
/// - The certificate steps are the certificate panel's, opened from here, so
///   the per-device instructions live in one place
///   (shared/certificate-panel.json). With no certificate to install (one the
///   device already trusts), the list starts at installing MyTV.
/// - Using MyTV in the tab instead stays possible, for someone who does not
///   want to install it, and is asked once (main.dart remembers it).
class InstallChecklist extends StatelessWidget {
  const InstallChecklist({
    super.key,
    required this.certificate,
    required this.onOpenCertificatePanel,
    required this.onUseInBrowser,
    this.deviceId,
  });

  /// The server's certificate, or null when there is none to install.
  final ServerCertificate? certificate;
  final VoidCallback onOpenCertificatePanel;
  final VoidCallback onUseInBrowser;

  /// Whose install step to show; this device's kind by default.
  final String? deviceId;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final id = deviceId ?? defaultCertificateDeviceId();
    final device = CertificatePanelText.devices.firstWhere(
      (device) => device.id == id,
      orElse: () => CertificatePanelText.devices.first,
    );
    final body = TextStyle(
      fontSize: 14,
      height: 1.625,
      color: palette.textSecondary,
    );
    final certificate = this.certificate;
    final steps = <({String title, List<Widget> children})>[
      if (certificate != null) ...[
        (
          title: "Install the server's certificate",
          children: [
            Text(
              certificate.changed
                  ? "The server's certificate has changed, so this device "
                        'needs the new one before MyTV can connect.'
                  : 'This device has to trust the server before MyTV can be '
                        'installed.',
              style: body,
            ),
            const SizedBox(height: 12),
            WideButton(
              icon: Icons.verified_user_outlined,
              label: 'Show the Steps',
              primary: true,
              onPressed: onOpenCertificatePanel,
            ),
          ],
        ),
        (
          title: 'Open this page again',
          children: [Text(CertificatePanelText.reopen, style: body)],
        ),
      ],
      (
        title: 'Open MyTV',
        children: [
          Text(
            'If MyTV is already installed on this device, open it. There is '
            'nothing else to do here.',
            style: body,
          ),
          const SizedBox(height: 8),
          Text(
            'Otherwise, install it. ${device.install} Then open the '
            'installed MyTV to choose a profile.',
            style: body,
          ),
        ],
      ),
    ];

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: [
            Icon(
              Icons.install_mobile_outlined,
              size: 56,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 16),
            Text(
              'Install MyTV',
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              'MyTV runs as an app installed on this device. Set it up in '
              'this order:',
              textAlign: TextAlign.center,
              style: body,
            ),
            const SizedBox(height: 24),
            for (var i = 0; i < steps.length; i++)
              _ChecklistStep(
                number: i + 1,
                title: steps[i].title,
                children: steps[i].children,
              ),
            const SizedBox(height: 8),
            Center(
              child: TextButton(
                onPressed: onUseInBrowser,
                child: const Text('Use MyTV in this browser instead'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChecklistStep extends StatelessWidget {
  const _ChecklistStep({
    required this.number,
    required this.title,
    required this.children,
  });

  final int number;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: palette.accentTint,
              shape: BoxShape.circle,
              border: Border.all(color: palette.accentBorder),
            ),
            child: Text(
              '$number',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: palette.onAccentTint,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 3, bottom: 6),
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: palette.textHeading,
                    ),
                  ),
                ),
                ...children,
              ],
            ),
          ),
        ],
      ),
    );
  }
}
