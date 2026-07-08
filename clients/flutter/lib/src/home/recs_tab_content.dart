// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/material.dart';

import '../local/local_models.dart';

class RecsTabContent extends StatelessWidget {
  const RecsTabContent({
    super.key,
    required this.recommendations,
    required this.shows,
    required this.contacts,
    required this.onAddRecommendation,
    required this.onAcceptRecommendation,
    required this.onEditRecommendation,
    required this.onDeleteRecommendation,
    required this.onAddContact,
    required this.onEditContact,
    required this.onDeleteContact,
  });

  final List<LocalRecommendation> recommendations;
  final List<LocalShow> shows;
  final List<LocalContact> contacts;
  final VoidCallback onAddRecommendation;
  final ValueChanged<LocalRecommendation> onAcceptRecommendation;
  final ValueChanged<LocalRecommendation> onEditRecommendation;
  final ValueChanged<LocalRecommendation> onDeleteRecommendation;
  final VoidCallback onAddContact;
  final ValueChanged<LocalContact> onEditContact;
  final ValueChanged<LocalContact> onDeleteContact;

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        _buildRecommendationSection(),
        const SizedBox(height: 24),
        _buildContactSection(),
      ],
    );
  }

  Widget _buildRecommendationSection() {
    return Column(
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Local Recommendations',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            FilledButton.icon(
              onPressed: onAddRecommendation,
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (recommendations.isEmpty)
          const Text(
            'No local recommendations yet. Add one to test recommendation syncing.',
          )
        else
          ...recommendations.map(_buildRecommendationCard),
      ],
    );
  }

  Widget _buildRecommendationCard(LocalRecommendation recommendation) {
    final alreadyInLibrary = shows.any(
      (show) =>
          show.title.trim().toLowerCase() ==
          recommendation.title.trim().toLowerCase(),
    );

    return Card(
      child: ListTile(
        title: Text(recommendation.title),
        subtitle: Text(
          [
            if (recommendation.recommender != null &&
                recommendation.recommender!.isNotEmpty)
              'from ${recommendation.recommender!}',
            if (recommendation.service != null &&
                recommendation.service!.isNotEmpty)
              recommendation.service!,
            if (recommendation.notes != null &&
                recommendation.notes!.isNotEmpty)
              recommendation.notes!,
            if (alreadyInLibrary) 'already in library',
          ].join(' • '),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton.tonal(
              onPressed: alreadyInLibrary
                  ? null
                  : () {
                      onAcceptRecommendation(recommendation);
                    },
              child: Text(alreadyInLibrary ? 'Added' : 'Accept'),
            ),
            const SizedBox(width: 6),
            PopupMenuButton<String>(
              onSelected: (value) {
                if (value == 'edit') {
                  onEditRecommendation(recommendation);
                }
                if (value == 'delete') {
                  onDeleteRecommendation(recommendation);
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem<String>(value: 'edit', child: Text('Edit')),
                PopupMenuItem<String>(value: 'delete', child: Text('Delete')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContactSection() {
    return Column(
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Local Contacts',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            FilledButton.icon(
              onPressed: onAddContact,
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (contacts.isEmpty)
          const Text(
            'No local contacts yet. Add one to test contact syncing and sharing setup.',
          )
        else
          ...contacts.map(_buildContactCard),
      ],
    );
  }

  Widget _buildContactCard(LocalContact contact) {
    return Card(
      child: ListTile(
        title: Text(contact.name),
        subtitle: Text(
          [
            if (contact.friendProfileId != null &&
                contact.friendProfileId!.isNotEmpty)
              'profile ${contact.friendProfileId!}',
            if (contact.secret != null && contact.secret!.isNotEmpty)
              'has secret',
          ].join(' • '),
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (value) {
            switch (value) {
              case 'edit':
                onEditContact(contact);
                break;
              case 'delete':
                onDeleteContact(contact);
                break;
            }
          },
          itemBuilder: (context) => const [
            PopupMenuItem<String>(value: 'edit', child: Text('Edit Name')),
            PopupMenuItem<String>(value: 'delete', child: Text('Delete')),
          ],
        ),
      ),
    );
  }
}
