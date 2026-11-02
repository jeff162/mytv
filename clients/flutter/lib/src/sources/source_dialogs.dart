// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/material.dart';

import '../local/local_models.dart';

class SourceDialogRequest {
  const SourceDialogRequest({
    required this.name,
    required this.type,
    required this.networkName,
    required this.aliasForSourceId,
    required this.providedBySourceId,
    required this.suspendedAt,
  });

  final String name;
  final String type;
  final String? networkName;
  final String? aliasForSourceId;
  final String? providedBySourceId;
  final int? suspendedAt;
}

Future<SourceDialogRequest?> showCreateSourceDialog({
  required BuildContext context,
}) {
  return _showSourceDialog(
    context: context,
    title: 'Add Source',
    initialName: '',
    initialType: 'streaming',
    initialNetworkName: '',
    initialAliasForSourceId: '',
    initialProvidedBySourceId: '',
    initialSuspendedAt: '',
  );
}

Future<SourceDialogRequest?> showEditSourceDialog({
  required BuildContext context,
  required LocalSource source,
}) {
  return _showSourceDialog(
    context: context,
    title: 'Edit Source',
    initialName: source.name,
    initialType: source.type,
    initialNetworkName: source.networkName ?? '',
    initialAliasForSourceId: source.aliasForSourceId ?? '',
    initialProvidedBySourceId: source.providedBySourceId ?? '',
    initialSuspendedAt: switch (source.suspendedAt) {
      final ms? => DateTime.fromMillisecondsSinceEpoch(
        ms,
        isUtc: true,
      ).toIso8601String(),
      null => '',
    },
  );
}

Future<bool> confirmDeleteSourceDialog({
  required BuildContext context,
  required LocalSource source,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      return AlertDialog(
        title: const Text('Delete Source'),
        content: Text(
          'Delete "${source.name}" locally and queue the delete for sync?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      );
    },
  );

  return confirmed == true;
}

Future<SourceDialogRequest?> _showSourceDialog({
  required BuildContext context,
  required String title,
  required String initialName,
  required String initialType,
  required String initialNetworkName,
  required String initialAliasForSourceId,
  required String initialProvidedBySourceId,
  required String initialSuspendedAt,
}) async {
  final nameController = TextEditingController(text: initialName);
  final typeController = TextEditingController(text: initialType);
  final networkController = TextEditingController(text: initialNetworkName);
  final aliasForSourceController = TextEditingController(
    text: initialAliasForSourceId,
  );
  final providedBySourceController = TextEditingController(
    text: initialProvidedBySourceId,
  );
  final suspendedAtController = TextEditingController(text: initialSuspendedAt);

  final request = await showDialog<SourceDialogRequest>(
    context: context,
    builder: (context) {
      return AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameController,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: typeController,
                decoration: const InputDecoration(
                  labelText: 'Type',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: networkController,
                decoration: const InputDecoration(
                  labelText: 'Network (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: aliasForSourceController,
                decoration: const InputDecoration(
                  labelText: 'Alias For Source ID (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: providedBySourceController,
                decoration: const InputDecoration(
                  labelText: 'Provided By Source ID (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: suspendedAtController,
                decoration: const InputDecoration(
                  labelText: 'Suspended At ISO timestamp (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final name = nameController.text.trim();
              final type = typeController.text.trim();
              final network = networkController.text.trim();
              final aliasForSourceId = aliasForSourceController.text.trim();
              final providedBySourceId = providedBySourceController.text.trim();
              final suspendedAtText = suspendedAtController.text.trim();
              final suspendedAt = suspendedAtText.isEmpty
                  ? null
                  : DateTime.tryParse(suspendedAtText)?.millisecondsSinceEpoch;
              if (name.isEmpty ||
                  type.isEmpty ||
                  (suspendedAtText.isNotEmpty && suspendedAt == null)) {
                return;
              }

              Navigator.of(context).pop(
                SourceDialogRequest(
                  name: name,
                  type: type,
                  networkName: network.isEmpty ? null : network,
                  aliasForSourceId: aliasForSourceId.isEmpty
                      ? null
                      : aliasForSourceId,
                  providedBySourceId: providedBySourceId.isEmpty
                      ? null
                      : providedBySourceId,
                  suspendedAt: suspendedAt,
                ),
              );
            },
            child: const Text('Save'),
          ),
        ],
      );
    },
  );

  _disposeControllersAfterRouteTransition([
    nameController,
    typeController,
    networkController,
    aliasForSourceController,
    providedBySourceController,
    suspendedAtController,
  ]);

  return request;
}

void _disposeControllersAfterRouteTransition(
  List<TextEditingController> controllers,
) {
  Future<void>.delayed(const Duration(milliseconds: 300), () {
    for (final controller in controllers) {
      controller.dispose();
    }
  });
}
