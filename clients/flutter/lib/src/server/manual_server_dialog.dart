// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../theme/mytv_theme.dart';
import '../theme/web_widgets.dart';

/// Asks for a server address, starting from [initialAddress]. Returns the
/// trimmed address on Connect, or null on Cancel. The dialog edits its own
/// copy, so Cancel leaves the caller's address untouched.
Future<String?> showManualServerDialog(
  BuildContext context, {
  required String initialAddress,
}) {
  return showDialog<String>(
    context: context,
    barrierColor: Colors.black54,
    builder: (context) => _ManualServerDialog(initialAddress: initialAddress),
  );
}

class _ManualServerDialog extends StatefulWidget {
  const _ManualServerDialog({required this.initialAddress});

  final String initialAddress;

  @override
  State<_ManualServerDialog> createState() => _ManualServerDialogState();
}

class _ManualServerDialogState extends State<_ManualServerDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialAddress,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _connect() => Navigator.of(context).pop(_controller.text.trim());

  @override
  Widget build(BuildContext context) {
    return WebDialogCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Server Address',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: MyTvPalette.of(context).text,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _controller,
            autofocus: true,
            keyboardType: TextInputType.url,
            style: TextStyle(fontSize: 16, color: MyTvPalette.of(context).text),
            decoration: myTvInputDecoration(
              context,
              hint: 'http://mytv.local:3000',
            ),
            onSubmitted: (_) => _connect(),
          ),
          const SizedBox(height: 24),
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: DialogButton(
                  label: 'Cancel',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
              Expanded(
                child: DialogButton(
                  label: 'Connect',
                  primary: true,
                  onPressed: _connect,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
