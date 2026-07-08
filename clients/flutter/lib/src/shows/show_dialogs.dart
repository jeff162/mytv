// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:flutter/material.dart';

import '../local/local_models.dart';
import '../tmdb/tmdb_models.dart';
import 'show_payload_helper.dart';

class CreateShowRequest {
  const CreateShowRequest({
    required this.title,
    required this.service,
    required this.status,
    required this.tmdbBundle,
  });

  final String title;
  final String? service;
  final String status;
  final TmdbShowBundle? tmdbBundle;
}

class EditShowRequest {
  const EditShowRequest({
    required this.title,
    required this.service,
    required this.status,
  });

  final String title;
  final String? service;
  final String status;
}

Future<CreateShowRequest?> showCreateShowDialog({
  required BuildContext context,
  required Future<List<TmdbSearchResult>> Function(String query)? searchShows,
  required Future<TmdbShowBundle> Function(int tmdbId) fetchShowBundle,
}) async {
  final titleController = TextEditingController();
  final serviceController = TextEditingController();
  final statusController = TextEditingController(text: 'watching');
  var searchResults = <TmdbSearchResult>[];
  TmdbSearchResult? selectedResult;
  var searchError = '';
  var isSearching = false;
  var isSaving = false;
  Timer? searchDebounce;
  var latestSearchId = 0;

  final request = await showDialog<CreateShowRequest>(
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
              setDialogState(() {
                isSearching = false;
              });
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

          return Dialog(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Add Show',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 12),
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
                        controller: statusController,
                        decoration: const InputDecoration(
                          labelText: 'Status (watching/completed/paused)',
                          border: OutlineInputBorder(),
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
                        SizedBox(
                          height: 220,
                          child: ListView.builder(
                            itemCount: searchResults.length,
                            itemBuilder: (context, index) {
                              final result = searchResults[index];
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
                        ),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: isSaving
                                ? null
                                : () => Navigator.of(context).pop(),
                            child: const Text('Cancel'),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: isSaving
                                ? null
                                : () async {
                                    final title = titleController.text.trim();
                                    final service = serviceController.text
                                        .trim();
                                    final status = statusController.text.trim();
                                    if (title.isEmpty) {
                                      return;
                                    }

                                    setDialogState(() {
                                      isSaving = true;
                                      searchError = '';
                                    });

                                    try {
                                      TmdbShowBundle? tmdbBundle;
                                      var resolvedTitle = title;
                                      var resolvedService = service.isEmpty
                                          ? null
                                          : service;
                                      if (selectedResult != null) {
                                        tmdbBundle = await fetchShowBundle(
                                          selectedResult!.tmdbId,
                                        );
                                        resolvedTitle =
                                            ShowPayloadHelper.asStringValue(
                                              tmdbBundle.rawDetails['name'],
                                            ) ??
                                            resolvedTitle;
                                        resolvedService =
                                            tmdbBundle.suggestedService ??
                                            resolvedService;
                                      }

                                      if (!context.mounted) return;
                                      Navigator.of(context).pop(
                                        CreateShowRequest(
                                          title: resolvedTitle,
                                          service: resolvedService,
                                          status: status.isEmpty
                                              ? 'watching'
                                              : status,
                                          tmdbBundle: tmdbBundle,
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
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
    },
  );

  _disposeControllersAfterRouteTransition([
    titleController,
    serviceController,
    statusController,
  ]);
  searchDebounce?.cancel();

  return request;
}

Future<EditShowRequest?> showEditShowDialog({
  required BuildContext context,
  required LocalShow show,
}) async {
  final titleController = TextEditingController(text: show.title);
  final serviceController = TextEditingController(text: show.service ?? '');
  final statusController = TextEditingController(text: show.status);

  final request = await showDialog<EditShowRequest>(
    context: context,
    builder: (context) {
      return AlertDialog(
        title: const Text('Edit Show'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleController,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Title',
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
                controller: statusController,
                decoration: const InputDecoration(
                  labelText: 'Status (watching/completed/paused)',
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
              final title = titleController.text.trim();
              final service = serviceController.text.trim();
              final status = statusController.text.trim();
              if (title.isEmpty) {
                return;
              }
              Navigator.of(context).pop(
                EditShowRequest(
                  title: title,
                  service: service.isEmpty ? null : service,
                  status: status.isEmpty ? show.status : status,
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
    titleController,
    serviceController,
    statusController,
  ]);

  return request;
}

Future<bool> confirmDeleteShowDialog({
  required BuildContext context,
  required LocalShow show,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      return AlertDialog(
        title: const Text('Delete Show'),
        content: Text(
          'Delete "${show.title}" locally and queue the delete for sync?',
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
