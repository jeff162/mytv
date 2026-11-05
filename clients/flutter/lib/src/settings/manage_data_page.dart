// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/material.dart';

import '../theme/mytv_theme.dart';
import '../theme/web_widgets.dart';

/// A placeholder until the web's import/export manager is ported; for now
/// it holds Clear Device Data.
class ManageDataPage extends StatelessWidget {
  const ManageDataPage({
    super.key,
    required this.isResettingDevice,
    required this.savingConfig,
    required this.onResetDeviceData,
  });

  final bool isResettingDevice;
  final bool savingConfig;
  final VoidCallback onResetDeviceData;

  @override
  Widget build(BuildContext context) {
    return UtilityPage(
      title: 'Manage Data',
      subtitle: 'Data on this device',
      children: [
        const UtilitySection(
          icon: Icons.storage_outlined,
          title: 'Import & Export',
          description:
              'Import and export tools from the server version still need their Flutter equivalents.',
          children: [],
        ),
        UtilitySection(
          icon: Icons.restart_alt,
          title: 'Clear Device Data',
          iconBackground: MyTvColors.red50,
          iconColor: MyTvColors.red600,
          children: [
            WideButton(
              icon: Icons.restart_alt,
              label: isResettingDevice ? 'Clearing...' : 'Clear Device Data',
              busy: isResettingDevice,
              onPressed: (savingConfig || isResettingDevice)
                  ? null
                  : onResetDeviceData,
            ),
          ],
        ),
      ],
    );
  }
}
