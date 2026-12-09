// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../generated/shared_messages.dart';
import '../theme/mytv_theme.dart';
import '../theme/web_widgets.dart';
import 'qr_code_view.dart';

/// The QR code for the web build's HTTPS address, which another device scans
/// to open MyTV and install it, so a phone already set up can set up the
/// next. The same
/// panel as the web app's `DeviceSetupPanel`, with its text from
/// shared/messages.json. Opened from Settings.
class DeviceSetupDialog extends StatelessWidget {
  const DeviceSetupDialog({
    super.key,
    required this.address,
    required this.serverName,
    required this.serverBuild,
    required this.hasCertificate,
  });

  final String address;

  /// Which server the code is for, so a household with more than one can
  /// tell, and which MyTV it runs. Either is left out when not known.
  final String? serverName;
  final String? serverBuild;

  /// Whether the server's Caddy has a certificate to install, and so whether
  /// the device's browser will warn about [address].
  final bool hasCertificate;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final body = TextStyle(
      fontSize: 14,
      height: 1.625,
      color: palette.textSecondary,
    );
    return WebDialogCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 48,
            height: 48,
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: palette.accentTint,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(Icons.qr_code_2, size: 22, color: palette.onAccentTint),
          ),
          Text(
            SharedMessages.deviceSetupTitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: palette.text,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            SharedMessages.deviceSetupScan,
            textAlign: TextAlign.center,
            style: body,
          ),
          const SizedBox(height: 16),
          QrCodeView(data: address),
          if (hasCertificate) ...[
            const SizedBox(height: 16),
            Text(
              SharedMessages.deviceSetupWarning,
              textAlign: TextAlign.center,
              style: body,
            ),
          ],
          const SizedBox(height: 16),
          Text(
            SharedMessages.deviceSetupAddress,
            textAlign: TextAlign.center,
            style: body,
          ),
          const SizedBox(height: 4),
          SelectableText(
            address,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              fontFamily: 'monospace',
              fontWeight: FontWeight.w700,
              color: palette.textStrong,
            ),
          ),
          if (serverName case final serverName?) ...[
            const SizedBox(height: 12),
            Text(
              serverName,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: palette.textMedium,
              ),
            ),
          ],
          if (serverBuild case final serverBuild?) ...[
            const SizedBox(height: 2),
            Text(
              serverBuild,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: palette.textTertiary),
            ),
          ],
          const SizedBox(height: 20),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(
              foregroundColor: palette.textTertiary,
              minimumSize: Size.zero,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            ),
            child: const Text(
              'CLOSE',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w900,
                letterSpacing: 1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
