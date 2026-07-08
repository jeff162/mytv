// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:flutter/material.dart';

import '../local/local_models.dart';
import '../shows/show_payload_helper.dart';
import '../tmdb/tmdb_models.dart';

class RecommendationDialogRequest {
  const RecommendationDialogRequest({
    required this.title,
    required this.recommender,
    required this.service,
    required this.notes,
  });

  final String title;
  final String? recommender;
  final String? service;
  final String? notes;
}

Future<RecommendationDialogRequest?> showCreateRecommendationDialog({
  required BuildContext context,
  required Future<List<TmdbSearchResult>> Function(String query) searchShows,
  required Future<TmdbShowBundle> Function(int tmdbId) fetchShowBundle,
}) {
  return _showRecommendationDialog(
    context: context,
    title: 'Add Recommendation',
    initialTitle: '',
    initialRecommender: '',
    initialService: '',
    initialNotes: '',
    searchShows: searchShows,
    fetchShowBundle: fetchShowBundle,
  );
}

Future<RecommendationDialogRequest?> showEditRecommendationDialog({
  required BuildContext context,
  required LocalRecommendation recommendation,
}) {
  return _showRecommendationDialog(
    context: context,
    title: 'Edit Recommendation',
    initialTitle: recommendation.title,
    initialRecommender: recommendation.recommender ?? '',
    initialService: recommendation.service ?? '',
    initialNotes: recommendation.notes ?? '',
  );
}

Future<bool> confirmDeleteRecommendationDialog({
  required BuildContext context,
  required LocalRecommendation recommendation,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      return AlertDialog(
        title: const Text('Delete Recommendation'),
        content: Text(
          'Delete "${recommendation.title}" locally and queue the delete for sync?',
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

Future<RecommendationDialogRequest?> _showRecommendationDialog({
  required BuildContext context,
  required String title,
  required String initialTitle,
  required String initialRecommender,
  required String initialService,
  required String initialNotes,
  Future<List<TmdbSearchResult>> Function(String query)? searchShows,
  Future<TmdbShowBundle> Function(int tmdbId)? fetchShowBundle,
}) async {
  final titleController = TextEditingController(text: initialTitle);
  final recommenderController = TextEditingController(text: initialRecommender);
  final serviceController = TextEditingController(text: initialService);
  final notesController = TextEditingController(text: initialNotes);
  var searchResults = <TmdbSearchResult>[];
  TmdbSearchResult? selectedResult;
  var searchError = '';
  var isSearching = false;
  var isSaving = false;
  Timer? searchDebounce;
  var latestSearchId = 0;

  final request = await showDialog<RecommendationDialogRequest>(
    context: context,
    builder: (context) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          Future<void> runTmdbSearch() async {
            if (searchShows == null) {
              return;
            }

            final query = titleController.text.trim();
            final searchId = ++latestSearchId;
            if (query.length < 2) {
              setDialogState(() {
                searchResults = <TmdbSearchResult>[];
                selectedResult = null;
                searchError = '';
              });
              return;
            }

            setDialogState(() {
              isSearching = true;
              searchError = '';
            });

            try {
              final results = await searchShows(query);
              if (searchId != latestSearchId) {
                return;
              }
              setDialogState(() {
                searchResults = results;
                selectedResult = null;
              });
            } catch (e) {
              if (searchId != latestSearchId) {
                return;
              }
              setDialogState(() {
                searchResults = <TmdbSearchResult>[];
                searchError = e.toString();
              });
            } finally {
              if (searchId == latestSearchId) {
                setDialogState(() {
                  isSearching = false;
                });
              }
            }
          }

          void scheduleTmdbSearch() {
            if (searchShows == null) {
              return;
            }

            searchDebounce?.cancel();
            searchDebounce = Timer(const Duration(milliseconds: 350), () {
              runTmdbSearch();
            });
          }

          return AlertDialog(
            title: Text(title),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: titleController,
                    autofocus: true,
                    onChanged: (_) {
                      scheduleTmdbSearch();
                    },
                    decoration: InputDecoration(
                      labelText: 'Title',
                      border: const OutlineInputBorder(),
                      suffixIcon: searchShows == null
                          ? null
                          : IconButton(
                              onPressed: isSearching ? null : runTmdbSearch,
                              icon: isSearching
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.search),
                            ),
                    ),
                  ),
                  if (searchError.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      searchError,
                      style: const TextStyle(color: Colors.redAccent),
                    ),
                  ],
                  if (searchResults.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Text(
                      'TMDB Results',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    Column(
                      children: [
                        for (final result in searchResults)
                          Builder(
                            builder: (context) {
                              final isSelected =
                                  selectedResult?.tmdbId == result.tmdbId;
                              return Card(
                                color: isSelected
                                    ? Theme.of(
                                        context,
                                      ).colorScheme.secondaryContainer
                                    : null,
                                child: ListTile(
                                  leading: _buildShowPoster(result.posterUrl),
                                  title: Text(result.title),
                                  subtitle: Text(result.year ?? 'Unknown year'),
                                  trailing: isSelected
                                      ? const Icon(Icons.check_circle)
                                      : null,
                                  onTap: () {
                                    searchDebounce?.cancel();
                                    setDialogState(() {
                                      selectedResult = result;
                                      titleController.text = result.title;
                                    });
                                  },
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: recommenderController,
                    decoration: const InputDecoration(
                      labelText: 'Recommender (optional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: serviceController,
                    decoration: const InputDecoration(
                      labelText: 'Service (optional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: notesController,
                    minLines: 2,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: 'Notes (optional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: isSaving
                    ? null
                    : () async {
                        final title = titleController.text.trim();
                        if (title.isEmpty) {
                          return;
                        }
                        final recommender = recommenderController.text.trim();
                        final service = serviceController.text.trim();
                        final notes = notesController.text.trim();

                        setDialogState(() {
                          isSaving = true;
                          searchError = '';
                        });

                        try {
                          var resolvedTitle = title;
                          var resolvedService = service.isEmpty
                              ? null
                              : service;
                          if (selectedResult != null &&
                              fetchShowBundle != null) {
                            final tmdbBundle = await fetchShowBundle(
                              selectedResult!.tmdbId,
                            );
                            resolvedTitle =
                                ShowPayloadHelper.asStringValue(
                                  tmdbBundle.rawDetails['name'],
                                ) ??
                                resolvedTitle;
                            resolvedService =
                                tmdbBundle.suggestedService ?? resolvedService;
                          }

                          if (!context.mounted) return;
                          Navigator.of(context).pop(
                            RecommendationDialogRequest(
                              title: resolvedTitle,
                              recommender: recommender.isEmpty
                                  ? null
                                  : recommender,
                              service: resolvedService,
                              notes: notes.isEmpty ? null : notes,
                            ),
                          );
                        } catch (e) {
                          setDialogState(() {
                            searchError = e.toString();
                            isSaving = false;
                          });
                        }
                      },
                child: Text(isSaving ? 'Saving...' : 'Save'),
              ),
            ],
          );
        },
      );
    },
  );

  _disposeControllersAfterRouteTransition([
    titleController,
    recommenderController,
    serviceController,
    notesController,
  ]);
  searchDebounce?.cancel();

  return request;
}

Widget _buildShowPoster(String? posterUrl) {
  if (posterUrl == null || posterUrl.isEmpty) {
    return const CircleAvatar(child: Icon(Icons.movie_outlined));
  }

  return ClipRRect(
    borderRadius: BorderRadius.circular(10),
    child: Image.network(
      posterUrl,
      width: 46,
      height: 64,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stackTrace) {
        return const SizedBox(
          width: 46,
          height: 64,
          child: ColoredBox(
            color: Color(0xFFDCE7E3),
            child: Icon(Icons.broken_image_outlined),
          ),
        );
      },
    ),
  );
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
