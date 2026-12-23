// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../generated/certificate_panel_text.dart';
import '../theme/mytv_theme.dart';
import '../theme/web_widgets.dart';
import 'server_certificate.dart';

/// The steps shown first: this device's kind, as the platform says (the web
/// engine reads it from the browser, an iPad included).
String defaultCertificateDeviceId([TargetPlatform? platform]) =>
    switch (platform ?? defaultTargetPlatform) {
      TargetPlatform.iOS => 'iphone',
      TargetPlatform.android => 'android',
      TargetPlatform.windows => 'windows',
      TargetPlatform.macOS => 'mac',
      _ => 'linux',
    };

/// How to install and trust the server's certificate on each kind of device.
/// The same panel as the web app's `CertificatePanel`, with its text from
/// shared/certificate-panel.json.
class CertificatePanelPage extends StatefulWidget {
  const CertificatePanelPage({
    super.key,
    required this.certificate,
    required this.forInstall,
  });

  final ServerCertificate certificate;

  /// Opened before MyTV is installed (the first screen), so the steps go on
  /// to installing it. From Settings MyTV is already installed.
  final bool forInstall;

  @override
  State<CertificatePanelPage> createState() => _CertificatePanelPageState();
}

class _CertificatePanelPageState extends State<CertificatePanelPage> {
  String _deviceId = defaultCertificateDeviceId();
  bool _copied = false;

  /// This server's address, for opening it in another browser (on an
  /// iPhone, Safari, the only one there that can install the certificate).
  String get _address => '${widget.certificate.downloadUrl.origin}/';

  /// Opens the address in Safari from another iPhone browser: iOS 17 and
  /// later hand an `x-safari-https://` link to Safari. Apple does not
  /// document it, so Copy address stays beside it; where it does nothing,
  /// nothing breaks.
  Future<void> _openInSafari() async {
    final url = Uri.parse('x-safari-$_address');
    try {
      await launchUrl(
        url,
        mode: kIsWeb
            ? LaunchMode.platformDefault
            : LaunchMode.externalApplication,
        webOnlyWindowName: kIsWeb ? '_self' : null,
      );
    } catch (error) {
      debugPrint('Opening $url failed: $error');
    }
  }

  Future<void> _copyAddress() async {
    var copied = true;
    try {
      await Clipboard.setData(ClipboardData(text: _address));
    } catch (error) {
      debugPrint('Copying $_address failed: $error');
      copied = false;
    }
    if (mounted) setState(() => _copied = copied);
  }

  CertificateDeviceText get _device => CertificatePanelText.devices.firstWhere(
    (device) => device.id == _deviceId,
    orElse: () => CertificatePanelText.devices.first,
  );

  // In the page itself on the web: the answer is a download, so the page
  // stays, and Safari offers the configuration profile over it. A native
  // app hands it to the browser, which installs it.
  Future<void> _download() async {
    final url = widget.certificate.downloadUrl;
    var opened = false;
    try {
      opened = await launchUrl(
        url,
        mode: kIsWeb
            ? LaunchMode.platformDefault
            : LaunchMode.externalApplication,
        webOnlyWindowName: kIsWeb ? '_self' : null,
      );
    } catch (error) {
      debugPrint('Opening $url failed: $error');
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not open $url')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final certificate = widget.certificate;
    final device = _device;
    final body = TextStyle(
      fontSize: 14,
      height: 1.625,
      color: palette.textSecondary,
    );
    return UtilityPage(
      title: CertificatePanelText.title,
      subtitle: CertificatePanelText.subtitle,
      spacing: 24,
      children: [
        if (certificate.changed)
          _Callout(text: CertificatePanelText.changedNote, bold: true),
        Text(CertificatePanelText.whatItIs, style: body),
        _Callout(text: CertificatePanelText.whatTrustingMeans),
        WideButton(
          icon: Icons.download,
          label: CertificatePanelText.download,
          primary: true,
          onPressed: _download,
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _deviceId,
              decoration: const InputDecoration(
                labelText: CertificatePanelText.deviceLabel,
                border: OutlineInputBorder(),
              ),
              items: [
                for (final option in CertificatePanelText.devices)
                  DropdownMenuItem(value: option.id, child: Text(option.name)),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _deviceId = value);
              },
            ),
            const SizedBox(height: 16),
            for (var i = 0; i < device.steps.length; i++)
              _Step(
                number: i + 1,
                text: device.steps[i],
                standsOut:
                    device.lastStepStandsOut && i == device.steps.length - 1,
                below: i == 0 && device.firstStepCopiesAddress
                    ? _CopyAddress(
                        address: _address,
                        copied: _copied,
                        onCopy: _copyAddress,
                        onOpenInSafari: _openInSafari,
                      )
                    : null,
              ),
            if (device.note.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(device.note, style: body),
            ],
          ],
        ),
        Text(CertificatePanelText.reopen, style: body),
        if (widget.forInstall)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Heading(CertificatePanelText.installTitle),
              const SizedBox(height: 8),
              Text(device.install, style: body),
            ],
          ),
        Theme(
          // No divider lines above and below the disclosure.
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 8),
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            title: _Heading(CertificatePanelText.removingTitle),
            children: [
              Text(device.removing, style: body),
              const SizedBox(height: 8),
              Text(
                CertificatePanelText.listedAs.replaceAll(
                  '{name}',
                  certificate.name,
                ),
                style: body,
              ),
              const SizedBox(height: 8),
              Text(CertificatePanelText.sameName, style: body),
            ],
          ),
        ),
        _Fingerprints(certificate: certificate, textStyle: body),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w700,
        color: MyTvPalette.of(context).textHeading,
      ),
    );
  }
}

class _Callout extends StatelessWidget {
  const _Callout({required this.text, this.bold = false});

  final String text;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final warning = MyTvPalette.of(context).warning;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: warning.background,
        borderRadius: BorderRadius.circular(16),
        border: warning.border == null
            ? null
            : Border.all(color: warning.border!),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 14,
            height: 1.625,
            color: warning.foreground,
            fontWeight: bold ? FontWeight.w600 : null,
          ),
        ),
      ),
    );
  }
}

/// The buttons that open the server's address in Safari and copy it, with
/// the address beside them for copying by hand.
class _CopyAddress extends StatelessWidget {
  const _CopyAddress({
    required this.address,
    required this.copied,
    required this.onCopy,
    required this.onOpenInSafari,
  });

  final String address;
  final bool copied;
  final VoidCallback onCopy;
  final VoidCallback onOpenInSafari;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 12,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          FilledButton.icon(
            onPressed: onOpenInSafari,
            icon: const Icon(Icons.explore, size: 16),
            label: const Text(CertificatePanelText.openInSafari),
          ),
          OutlinedButton.icon(
            onPressed: onCopy,
            icon: Icon(copied ? Icons.check : Icons.copy, size: 16),
            label: Text(
              copied
                  ? CertificatePanelText.addressCopied
                  : CertificatePanelText.copyAddress,
            ),
          ),
          SelectableText(
            address,
            style: TextStyle(
              fontSize: 12,
              fontFamily: 'monospace',
              color: palette.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({
    required this.number,
    required this.text,
    required this.standsOut,
    this.below,
  });

  final int number;
  final String text;

  /// Shown under the step's text, such as a button the step needs.
  final Widget? below;

  /// A step that is easy to miss (an iPhone's full trust) is boxed and bold.
  final bool standsOut;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 24,
          child: Text(
            '$number.',
            style: TextStyle(
              fontSize: 14,
              height: 1.625,
              fontWeight: FontWeight.w700,
              color: standsOut ? palette.onAccentTint : palette.textMedium,
            ),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                text,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.625,
                  fontWeight: standsOut ? FontWeight.w700 : FontWeight.normal,
                  color: standsOut
                      ? palette.onAccentTint
                      : palette.textSecondary,
                ),
              ),
              ?below,
            ],
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: standsOut
          ? DecoratedBox(
              decoration: BoxDecoration(
                color: palette.accentTint,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: palette.accentBorder),
              ),
              child: Padding(padding: const EdgeInsets.all(12), child: row),
            )
          : row,
    );
  }
}

class _Fingerprints extends StatelessWidget {
  const _Fingerprints({required this.certificate, required this.textStyle});

  final ServerCertificate certificate;
  final TextStyle textStyle;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final expires = MaterialLocalizations.of(
      context,
    ).formatMediumDate(certificate.expires.toLocal());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading(CertificatePanelText.fingerprintTitle),
        const SizedBox(height: 8),
        Text(CertificatePanelText.fingerprintNote, style: textStyle),
        const SizedBox(height: 12),
        Text(
          CertificatePanelText.fingerprintCaption,
          style: textStyle.copyWith(fontSize: 12, color: palette.textTertiary),
        ),
        const SizedBox(height: 4),
        _Fingerprint(label: 'SHA-256', value: certificate.sha256),
        const SizedBox(height: 8),
        _Fingerprint(label: 'SHA-1', value: certificate.sha1),
        const SizedBox(height: 4),
        Text(
          CertificatePanelText.sha1Note,
          style: textStyle.copyWith(fontSize: 12, color: palette.textTertiary),
        ),
        const SizedBox(height: 12),
        Text(
          '${certificate.name}\n'
          '${CertificatePanelText.expires.replaceAll('{date}', expires)}',
          style: textStyle.copyWith(fontSize: 12, color: palette.textTertiary),
        ),
      ],
    );
  }
}

class _Fingerprint extends StatelessWidget {
  const _Fingerprint({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: palette.textMedium,
          ),
        ),
        SelectableText(
          value,
          style: TextStyle(
            fontSize: 12,
            height: 1.5,
            color: palette.textSecondary,
          ),
        ),
      ],
    );
  }
}
