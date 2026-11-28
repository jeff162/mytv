// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/mytv_theme.dart';

final justWatchUrl = Uri.parse('https://www.justwatch.com/');

/// TMDB's watch-provider data comes from JustWatch, whose terms ask for this
/// credit wherever it is shown. The web's `JustWatchCredit` matches it.
class JustWatchCredit extends StatefulWidget {
  const JustWatchCredit({super.key, this.textAlign = TextAlign.start});

  final TextAlign textAlign;

  @override
  State<JustWatchCredit> createState() => _JustWatchCreditState();
}

class _JustWatchCreditState extends State<JustWatchCredit> {
  late final TapGestureRecognizer _link = TapGestureRecognizer()
    ..onTap = () async {
      try {
        await launchUrl(justWatchUrl, mode: LaunchMode.externalApplication);
      } catch (e) {
        debugPrint('Opening $justWatchUrl failed: $e');
      }
    };

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Text.rich(
      TextSpan(
        text: 'Where-to-watch data from ',
        children: [
          TextSpan(
            text: 'JustWatch',
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              decoration: TextDecoration.underline,
            ),
            recognizer: _link,
            mouseCursor: SystemMouseCursors.click,
          ),
        ],
      ),
      textAlign: widget.textAlign,
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w500,
        color: palette.textTertiary,
      ),
    );
  }
}
