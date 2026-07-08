// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/material.dart';

import '../local/local_models.dart';

class ContactDialogRequest {
  const ContactDialogRequest({
    required this.name,
    required this.friendProfileId,
    required this.secret,
  });

  final String name;
  final String? friendProfileId;
  final String? secret;
}

Future<ContactDialogRequest?> showCreateContactDialog({
  required BuildContext context,
}) {
  return _showContactDialog(
    context: context,
    title: 'Add Contact',
    initialName: '',
    initialFriendProfileId: '',
    initialSecret: '',
  );
}

Future<ContactDialogRequest?> showEditContactDialog({
  required BuildContext context,
  required LocalContact contact,
}) {
  return _showContactDialog(
    context: context,
    title: 'Edit Contact',
    initialName: contact.name,
    initialFriendProfileId: contact.friendProfileId ?? '',
    initialSecret: contact.secret ?? '',
  );
}

Future<bool> confirmDeleteContactDialog({
  required BuildContext context,
  required LocalContact contact,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      return AlertDialog(
        title: const Text('Delete Contact'),
        content: Text(
          'Delete "${contact.name}" locally and queue the delete for sync?',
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

Future<ContactDialogRequest?> _showContactDialog({
  required BuildContext context,
  required String title,
  required String initialName,
  required String initialFriendProfileId,
  required String initialSecret,
}) async {
  final nameController = TextEditingController(text: initialName);
  final friendProfileIdController = TextEditingController(
    text: initialFriendProfileId,
  );
  final secretController = TextEditingController(text: initialSecret);

  final request = await showDialog<ContactDialogRequest>(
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
                controller: friendProfileIdController,
                decoration: const InputDecoration(
                  labelText: 'Friend Profile ID (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: secretController,
                decoration: const InputDecoration(
                  labelText: 'Shared Secret (optional)',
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
              if (name.isEmpty) {
                return;
              }
              final friendProfileId = friendProfileIdController.text.trim();
              final secret = secretController.text.trim();

              Navigator.of(context).pop(
                ContactDialogRequest(
                  name: name,
                  friendProfileId: friendProfileId.isEmpty
                      ? null
                      : friendProfileId,
                  secret: secret.isEmpty ? null : secret,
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
    friendProfileIdController,
    secretController,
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
