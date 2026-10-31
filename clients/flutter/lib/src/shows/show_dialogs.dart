// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:flutter/material.dart';

import '../local/local_models.dart';
import '../sources/source_helper.dart';
import '../tmdb/tmdb_models.dart';
import '../theme/mytv_theme.dart';
import 'show_payload_helper.dart';

const _showStatusOptions = <String>[
  'watching',
  'caught-up',
  'archived',
  'completed',
];

const _popularServices = <String>[
  'Netflix',
  'Disney+',
  'Prime Video',
  'Hulu',
  'Apple TV+',
  'Max',
  'Paramount+',
  'Peacock',
  'YouTube TV',
  'Over the Air',
];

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

class UpdateProgressRequest {
  const UpdateProgressRequest({
    required this.service,
    required this.status,
    required this.payloadUpdates,
  });

  final String? service;
  final String status;
  final Map<String, Object?> payloadUpdates;
}

class ArchiveShowRequest {
  const ArchiveShowRequest({
    required this.status,
    required this.isArchived,
    required this.payloadUpdates,
  });

  final String status;
  final bool isArchived;
  final Map<String, Object?> payloadUpdates;
}

/// Badge for a search result already in the library, by its status. The web
/// `AddShowModal` uses the same labels.
String trackedShowLabel(String status) {
  return switch (status) {
    'caught-up' => 'Caught Up',
    'archived' => 'Archived',
    'completed' => 'Completed',
    _ => 'Tracking',
  };
}

/// Add Show dialog, following the web `AddShowModal` search rules:
/// - Results already in the library (matched by TMDB id through
///   [trackedStatusByTmdbId]) show a status badge, are dimmed, and cannot be
///   picked, so the same show is not added twice.
/// - Only three results show at first, preferring ones not yet tracked, with
///   a "See all" button for the rest. When everything is tracked (or there is
///   a single result) the first three show so the user can see why.
Future<CreateShowRequest?> showCreateShowDialog({
  required BuildContext context,
  required Future<List<TmdbSearchResult>> Function(String query)? searchShows,
  required Future<TmdbShowBundle> Function(int tmdbId) fetchShowBundle,
  Map<int, String> trackedStatusByTmdbId = const <int, String>{},
}) async {
  final titleController = TextEditingController();
  final serviceController = TextEditingController();
  var searchResults = <TmdbSearchResult>[];
  var showAllResults = false;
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
                showAllResults = false;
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

          bool isTracked(TmdbSearchResult result) =>
              trackedStatusByTmdbId.containsKey(result.tmdbId);
          final untracked = searchResults
              .where((result) => !isTracked(result))
              .toList();
          final visibleResults = showAllResults
              ? searchResults
              : (untracked.isEmpty || searchResults.length == 1
                    ? searchResults.take(3).toList()
                    : untracked.take(3).toList());
          final hasHiddenResults =
              !showAllResults && searchResults.length > visibleResults.length;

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
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: showAllResults ? 320 : 240,
                          ),
                          child: ListView.builder(
                            shrinkWrap: true,
                            itemCount: visibleResults.length,
                            itemBuilder: (context, index) {
                              final result = visibleResults[index];
                              final trackedStatus =
                                  trackedStatusByTmdbId[result.tmdbId];
                              final isSelected =
                                  selectedResult?.tmdbId == result.tmdbId;
                              return Opacity(
                                opacity: trackedStatus == null ? 1 : 0.6,
                                child: Card(
                                  color: isSelected
                                      ? Theme.of(
                                          context,
                                        ).colorScheme.secondaryContainer
                                      : null,
                                  child: ListTile(
                                    leading: _buildShowPoster(result.posterUrl),
                                    title: Text(result.title),
                                    subtitle: Wrap(
                                      spacing: 8,
                                      runSpacing: 4,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        Text(result.year ?? 'Unknown year'),
                                        if (trackedStatus != null)
                                          _TrackedBadge(
                                            label: trackedShowLabel(
                                              trackedStatus,
                                            ),
                                          ),
                                      ],
                                    ),
                                    trailing: isSelected
                                        ? const Icon(Icons.check_circle)
                                        : null,
                                    onTap: trackedStatus != null
                                        ? null
                                        : () {
                                            searchDebounce?.cancel();
                                            setDialogState(() {
                                              selectedResult = result;
                                              titleController.text =
                                                  result.title;
                                            });
                                          },
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        if (hasHiddenResults)
                          TextButton(
                            onPressed: () {
                              setDialogState(() {
                                showAllResults = true;
                              });
                            },
                            child: Text(
                              'SEE ALL ${searchResults.length} RESULTS',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.6,
                              ),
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
                                          status: 'watching',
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

  _disposeControllersAfterRouteTransition([titleController, serviceController]);
  searchDebounce?.cancel();

  return request;
}

Future<EditShowRequest?> showEditShowDialog({
  required BuildContext context,
  required LocalShow show,
}) async {
  final titleController = TextEditingController(text: show.title);
  final serviceController = TextEditingController(text: show.service ?? '');
  var selectedStatus = _showStatusOptions.contains(show.status)
      ? show.status
      : 'watching';

  final request = await showDialog<EditShowRequest>(
    context: context,
    builder: (context) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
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
                  DropdownButtonFormField<String>(
                    initialValue: selectedStatus,
                    decoration: const InputDecoration(
                      labelText: 'Status',
                      border: OutlineInputBorder(),
                    ),
                    items: _showStatusOptions.map((status) {
                      return DropdownMenuItem(
                        value: status,
                        child: Text(status.replaceAll('-', ' ')),
                      );
                    }).toList(),
                    onChanged: (value) {
                      if (value == null) return;
                      setDialogState(() {
                        selectedStatus = value;
                      });
                    },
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
                  if (title.isEmpty) {
                    return;
                  }
                  Navigator.of(context).pop(
                    EditShowRequest(
                      title: title,
                      service: service.isEmpty ? null : service,
                      status: selectedStatus,
                    ),
                  );
                },
                child: const Text('Save'),
              ),
            ],
          );
        },
      );
    },
  );

  _disposeControllersAfterRouteTransition([titleController, serviceController]);

  return request;
}

Future<UpdateProgressRequest?> showUpdateProgressDialog({
  required BuildContext context,
  required LocalShow show,
  required List<LocalSource> sources,
}) async {
  final payload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
  final tmdbData = ShowPayloadHelper.extractTmdbData(payload);
  final initialHasNew = ShowPayloadHelper.hasNewContent(payload);
  final isActuallyCaughtUp = show.status == 'caught-up' && !initialHasNew;
  final seasonController = TextEditingController();
  final episodeController = TextEditingController();
  final customServiceController = TextEditingController();
  final seasonOptions = _seasonOptions(tmdbData);
  var selectedSeason =
      ShowPayloadHelper.asIntValue(payload['currentSeason']) ?? 1;
  var selectedEpisode =
      ShowPayloadHelper.asIntValue(payload['currentEpisode']) ?? 0;
  if (show.status == 'caught-up' && initialHasNew) {
    final seasonsValue = tmdbData?['seasons'];
    if (seasonsValue is List<dynamic>) {
      final currentSeasonData = seasonsValue.whereType<Map>().firstWhere((
        season,
      ) {
        final seasonMap = season.cast<String, Object?>();
        final seasonNumber =
            ShowPayloadHelper.asIntValue(seasonMap['season_number']) ??
            ShowPayloadHelper.asIntValue(seasonMap['seasonNumber']);
        return seasonNumber == selectedSeason;
      }, orElse: () => const <String, Object?>{}).cast<String, Object?>();
      final currentEpisodeCount =
          ShowPayloadHelper.asIntValue(currentSeasonData['episode_count']) ??
          ShowPayloadHelper.asIntValue(currentSeasonData['episodeCount']) ??
          0;
      final nextSeasonData = seasonsValue.whereType<Map>().firstWhere((season) {
        final seasonMap = season.cast<String, Object?>();
        final seasonNumber =
            ShowPayloadHelper.asIntValue(seasonMap['season_number']) ??
            ShowPayloadHelper.asIntValue(seasonMap['seasonNumber']);
        return seasonNumber == selectedSeason + 1;
      }, orElse: () => const <String, Object?>{}).cast<String, Object?>();
      final nextSeasonEpisodeCount =
          ShowPayloadHelper.asIntValue(nextSeasonData['episode_count']) ??
          ShowPayloadHelper.asIntValue(nextSeasonData['episodeCount']) ??
          0;
      if (currentEpisodeCount > 0 &&
          selectedEpisode >= currentEpisodeCount &&
          nextSeasonEpisodeCount > 0) {
        selectedSeason += 1;
        selectedEpisode = 0;
      }
    }
  }
  var serviceSelection = _initialServiceSelection(show, payload, sources);
  var selectedStatus = isActuallyCaughtUp
      ? 'caught-up'
      : (show.status == 'caught-up' ? 'watching' : show.status);
  if (selectedStatus != 'watching' && selectedStatus != 'caught-up') {
    selectedStatus = 'watching';
  }

  void syncManualControllers() {
    seasonController.text = selectedSeason.toString();
    episodeController.text = selectedEpisode.toString();
  }

  syncManualControllers();

  final request = await showDialog<UpdateProgressRequest>(
    context: context,
    builder: (context) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          final selectedServiceText = _serviceValue(
            serviceSelection,
            customServiceController.text,
          );
          final displayedService = SourceHelper.displaySourceName(
            selectedServiceText,
            sources,
          );
          final showServiceHint =
              selectedServiceText.trim().isNotEmpty &&
              displayedService.isNotEmpty &&
              displayedService.toLowerCase() !=
                  selectedServiceText.trim().toLowerCase();
          final episodeOptions = _episodeOptionsForSeason(
            tmdbData,
            selectedSeason,
          );
          final hasSeasonPicker = seasonOptions.isNotEmpty;
          final hasEpisodePicker = episodeOptions.isNotEmpty;

          void markCaughtUp() {
            final latest = ShowPayloadHelper.latestAiredEpisode(tmdbData);
            setDialogState(() {
              selectedStatus = 'caught-up';
              if (latest != null) {
                selectedSeason = latest.season;
                selectedEpisode = latest.episode;
                syncManualControllers();
              }
            });
          }

          return Dialog(
            insetPadding: const EdgeInsets.all(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _DialogTitleRow(
                        icon: Icons.edit_outlined,
                        title: 'Update Show',
                        subtitle: show.title,
                      ),
                      const SizedBox(height: 24),
                      const _DialogSectionLabel('Your Progress'),
                      const SizedBox(height: 8),
                      SegmentedButton<String>(
                        segments: const [
                          ButtonSegment(
                            value: 'watching',
                            label: Text('Watching'),
                          ),
                          ButtonSegment(
                            value: 'caught-up',
                            label: Text('Caught Up'),
                          ),
                        ],
                        selected: {selectedStatus},
                        onSelectionChanged: (selection) {
                          if (selection.first == 'caught-up') {
                            markCaughtUp();
                            return;
                          }
                          setDialogState(() {
                            selectedStatus = selection.first;
                          });
                        },
                      ),
                      const SizedBox(height: 16),
                      if (selectedStatus == 'watching') ...[
                        Row(
                          children: [
                            Expanded(
                              child: hasSeasonPicker
                                  ? DropdownButtonFormField<int>(
                                      isExpanded: true,
                                      initialValue:
                                          _containsSeason(
                                            seasonOptions,
                                            selectedSeason,
                                          )
                                          ? selectedSeason
                                          : null,
                                      decoration: const InputDecoration(
                                        labelText: 'Season',
                                        border: OutlineInputBorder(),
                                      ),
                                      items: seasonOptions
                                          .map(
                                            (season) => DropdownMenuItem<int>(
                                              value: season.number,
                                              child: Text(season.label),
                                            ),
                                          )
                                          .toList(),
                                      onChanged: (value) {
                                        if (value == null) return;
                                        setDialogState(() {
                                          selectedSeason = value;
                                          selectedEpisode = 0;
                                          syncManualControllers();
                                        });
                                      },
                                    )
                                  : TextField(
                                      controller: seasonController,
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                        labelText: 'Season',
                                        border: OutlineInputBorder(),
                                      ),
                                      onChanged: (value) {
                                        selectedSeason =
                                            int.tryParse(value.trim()) ?? 1;
                                      },
                                    ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: hasEpisodePicker
                                  ? DropdownButtonFormField<int>(
                                      isExpanded: true,
                                      initialValue:
                                          _containsEpisode(
                                            episodeOptions,
                                            selectedEpisode,
                                          )
                                          ? selectedEpisode
                                          : 0,
                                      decoration: const InputDecoration(
                                        labelText: 'Last Episode',
                                        border: OutlineInputBorder(),
                                      ),
                                      items: [
                                        const DropdownMenuItem<int>(
                                          value: 0,
                                          child: Text('No episodes watched'),
                                        ),
                                        ...episodeOptions.map(
                                          (episode) => DropdownMenuItem<int>(
                                            value: episode.number,
                                            enabled: episode.isAired,
                                            child: Text(
                                              episode.label,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ),
                                      ],
                                      onChanged: (value) {
                                        if (value == null) return;
                                        setDialogState(() {
                                          selectedEpisode = value;
                                          syncManualControllers();
                                        });
                                      },
                                    )
                                  : TextField(
                                      controller: episodeController,
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                        labelText: 'Last Episode',
                                        border: OutlineInputBorder(),
                                      ),
                                      onChanged: (value) {
                                        selectedEpisode =
                                            int.tryParse(value.trim()) ?? 0;
                                      },
                                    ),
                            ),
                          ],
                        ),
                      ] else ...[
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: const Color(0xFFE8F4EC),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: const Color(0xFFC7E7D1)),
                          ),
                          child: Column(
                            children: [
                              const Text(
                                'Status: Caught Up',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF2F6F46),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Watching flow will resume when new episodes air.',
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: const Color(0xFF3E7A53)),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: serviceSelection,
                        decoration: const InputDecoration(
                          labelText: 'Streaming Service',
                          border: OutlineInputBorder(),
                        ),
                        items: _serviceOptions(show, payload, sources)
                            .map(
                              (option) => DropdownMenuItem<String>(
                                value: option.value,
                                child: Text(option.label),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          if (value == null) return;
                          setDialogState(() {
                            serviceSelection = value;
                            if (value != _customServiceValue) {
                              customServiceController.clear();
                            }
                          });
                        },
                      ),
                      if (serviceSelection == _customServiceValue) ...[
                        const SizedBox(height: 12),
                        TextField(
                          controller: customServiceController,
                          autofocus: true,
                          onChanged: (_) {
                            setDialogState(() {});
                          },
                          decoration: const InputDecoration(
                            labelText: 'Custom Service',
                            hintText: 'e.g. Plex, Criterion...',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ],
                      if (showServiceHint) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Tiles show this as $displayedService.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                      const SizedBox(height: 24),
                      FilledButton.icon(
                        onPressed: () {
                          if (!hasSeasonPicker) {
                            selectedSeason =
                                int.tryParse(seasonController.text.trim()) ?? 1;
                          }
                          if (!hasEpisodePicker) {
                            selectedEpisode =
                                int.tryParse(episodeController.text.trim()) ??
                                0;
                          }
                          final latest = ShowPayloadHelper.latestAiredEpisode(
                            tmdbData,
                          );
                          var effectiveStatus = selectedStatus;
                          if (latest != null &&
                              (selectedStatus == 'watching' ||
                                  selectedStatus == 'caught-up')) {
                            final atOrPastLatest =
                                selectedSeason > latest.season ||
                                (selectedSeason == latest.season &&
                                    selectedEpisode >= latest.episode);
                            effectiveStatus = atOrPastLatest
                                ? 'caught-up'
                                : 'watching';
                          }

                          final service = _serviceValue(
                            serviceSelection,
                            customServiceController.text,
                          ).trim();
                          Navigator.of(context).pop(
                            UpdateProgressRequest(
                              service: service.isEmpty ? null : service,
                              status: effectiveStatus,
                              payloadUpdates: {
                                'currentSeason': selectedSeason < 1
                                    ? 1
                                    : selectedSeason,
                                'currentEpisode': selectedEpisode < 0
                                    ? 0
                                    : selectedEpisode,
                                if (effectiveStatus == 'caught-up' &&
                                    latest != null)
                                  'lastAcknowledgedEpisode':
                                      'S${latest.season}E${latest.episode}',
                              },
                            ),
                          );
                        },
                        icon: const Icon(Icons.save_outlined),
                        label: const Text('Save Changes'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Cancel'),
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
    seasonController,
    episodeController,
    customServiceController,
  ]);

  return request;
}

const _customServiceValue = '__custom_service__';

class _ServiceOption {
  const _ServiceOption(this.value, this.label);

  final String value;
  final String label;
}

class _SeasonOption {
  const _SeasonOption({required this.number, required this.label});

  final int number;
  final String label;
}

class _EpisodeOption {
  const _EpisodeOption({
    required this.number,
    required this.label,
    required this.isAired,
  });

  final int number;
  final String label;
  final bool isAired;
}

String _initialServiceSelection(
  LocalShow show,
  Map<String, Object?> payload,
  List<LocalSource> sources,
) {
  final service = (show.service ?? '').trim();
  if (service.isNotEmpty) return service;
  final suggestion = _tmdbServiceSuggestion(payload);
  if (suggestion != null) return suggestion;
  if (sources.isNotEmpty) return sources.first.name;
  return _customServiceValue;
}

String _serviceValue(String selection, String customText) {
  if (selection == _customServiceValue) return customText;
  return selection;
}

List<_ServiceOption> _serviceOptions(
  LocalShow show,
  Map<String, Object?> payload,
  List<LocalSource> sources,
) {
  final optionsByKey = <String, _ServiceOption>{};
  void add(String value, String label) {
    final trimmedValue = value.trim();
    if (trimmedValue.isEmpty) return;
    optionsByKey.putIfAbsent(
      trimmedValue.toLowerCase(),
      () => _ServiceOption(trimmedValue, label),
    );
  }

  final current = (show.service ?? '').trim();
  add(current, current);

  final suggestion = _tmdbServiceSuggestion(payload);
  if (suggestion != null) {
    add(suggestion, 'Suggested: $suggestion');
  }

  final sortedSources = [...sources]
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  for (final source in sortedSources) {
    add(source.name, source.name);
  }
  for (final service in _popularServices) {
    add(service, service);
  }

  final options = optionsByKey.values.toList();
  options.add(const _ServiceOption(_customServiceValue, 'Add or Search More'));
  return options;
}

String? _tmdbServiceSuggestion(Map<String, Object?> payload) {
  final tmdbData = ShowPayloadHelper.extractTmdbData(payload);
  final service = ShowPayloadHelper.asStringValue(tmdbData?['service']);
  if (service != null) return service;
  final networks = tmdbData?['networks'];
  if (networks is List<dynamic> && networks.isNotEmpty) {
    final first = networks.first;
    if (first is Map) {
      return ShowPayloadHelper.asStringValue(first['name']);
    }
  }
  return null;
}

List<_SeasonOption> _seasonOptions(Map<String, Object?>? tmdbData) {
  final seasonsValue = tmdbData?['seasons'];
  if (seasonsValue is! List<dynamic>) return const [];

  final seasons =
      seasonsValue
          .whereType<Map>()
          .map((season) => season.cast<String, Object?>())
          .map((season) {
            final number =
                ShowPayloadHelper.asIntValue(season['season_number']) ??
                ShowPayloadHelper.asIntValue(season['seasonNumber']);
            if (number == null || number <= 0) return null;
            final name = ShowPayloadHelper.asStringValue(season['name']);
            final year = ShowPayloadHelper.asStringValue(
              season['air_date'] ?? season['airDate'],
            )?.split('-').first;
            final defaultName = RegExp(
              r'^Season \d+$',
              caseSensitive: false,
            ).hasMatch(name ?? '');
            final base = name == null || defaultName ? 'Season $number' : name;
            final label = year == null ? base : '$base ($year)';
            return _SeasonOption(number: number, label: label);
          })
          .whereType<_SeasonOption>()
          .toList()
        ..sort((a, b) => a.number.compareTo(b.number));
  return seasons;
}

List<_EpisodeOption> _episodeOptionsForSeason(
  Map<String, Object?>? tmdbData,
  int seasonNumber,
) {
  final seasonsValue = tmdbData?['seasons'];
  if (seasonsValue is! List<dynamic>) return const [];

  Map<String, Object?>? selectedSeason;
  for (final season in seasonsValue.whereType<Map>()) {
    final seasonMap = season.cast<String, Object?>();
    final number =
        ShowPayloadHelper.asIntValue(seasonMap['season_number']) ??
        ShowPayloadHelper.asIntValue(seasonMap['seasonNumber']);
    if (number == seasonNumber) {
      selectedSeason = seasonMap;
      break;
    }
  }
  if (selectedSeason == null) return const [];

  final episodes = selectedSeason['episodes'];
  if (episodes is List<dynamic> && episodes.isNotEmpty) {
    return episodes
        .whereType<Map>()
        .map((episode) => episode.cast<String, Object?>())
        .map((episode) {
          final number =
              ShowPayloadHelper.asIntValue(episode['episode_number']) ??
              ShowPayloadHelper.asIntValue(episode['episodeNumber']);
          if (number == null || number <= 0) return null;
          final name = ShowPayloadHelper.asStringValue(episode['name']);
          final airDate = ShowPayloadHelper.asStringValue(
            episode['air_date'] ?? episode['airDate'],
          );
          final defaultName = RegExp(
            r'^Episode \d+$',
            caseSensitive: false,
          ).hasMatch(name ?? '');
          final suffix = airDate != null && !_hasAiredByDate(airDate)
              ? ' - $airDate'
              : (!defaultName && name != null ? ': $name' : '');
          return _EpisodeOption(
            number: number,
            label: 'Ep $number$suffix',
            isAired: _hasAiredByDate(airDate),
          );
        })
        .whereType<_EpisodeOption>()
        .toList()
      ..sort((a, b) => a.number.compareTo(b.number));
  }

  final count =
      ShowPayloadHelper.asIntValue(selectedSeason['episode_count']) ??
      ShowPayloadHelper.asIntValue(selectedSeason['episodeCount']) ??
      0;
  if (count <= 0) return const [];
  final airDate = ShowPayloadHelper.asStringValue(
    selectedSeason['air_date'] ?? selectedSeason['airDate'],
  );
  final seasonHasAired = airDate == null || _hasAiredByDate(airDate);
  if (!seasonHasAired) {
    return const [];
  }
  return List.generate(
    count,
    (index) => _EpisodeOption(
      number: index + 1,
      label: 'Ep ${index + 1}',
      isAired: true,
    ),
  );
}

bool _containsSeason(List<_SeasonOption> seasons, int seasonNumber) {
  return seasons.any((season) => season.number == seasonNumber);
}

bool _containsEpisode(List<_EpisodeOption> episodes, int episodeNumber) {
  return episodeNumber == 0 ||
      episodes.any((episode) => episode.number == episodeNumber);
}

bool _hasAiredByDate(String? airDate) {
  if (airDate == null || airDate.isEmpty) return true;
  final parts = airDate.split('-').map(int.tryParse).toList();
  if (parts.length < 3 ||
      parts[0] == null ||
      parts[1] == null ||
      parts[2] == null) {
    return true;
  }
  final localAirDate = DateTime(parts[0]!, parts[1]!, parts[2]!);
  return !localAirDate.isAfter(DateTime.now());
}

Future<ArchiveShowRequest?> showArchiveShowDialog({
  required BuildContext context,
  required LocalShow show,
  required bool reviewOnly,
}) async {
  final payload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
  var rating = ShowPayloadHelper.asIntValue(payload['rating']) ?? 0;
  final commentsController = TextEditingController(
    text: ShowPayloadHelper.asStringValue(payload['comments']) ?? '',
  );

  final request = await showDialog<ArchiveShowRequest>(
    context: context,
    builder: (context) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          return Dialog(
            insetPadding: const EdgeInsets.all(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 390),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _CenteredDialogHeader(
                        icon: reviewOnly
                            ? Icons.star_rounded
                            : Icons.archive_outlined,
                        iconColor: reviewOnly
                            ? Colors.amber
                            : const Color(0xFF4F46E5),
                        title:
                            '${reviewOnly ? 'Review' : 'Archive'} "${show.title}"',
                        subtitle: reviewOnly
                            ? 'Share your thoughts on this show'
                            : 'Review and move to your collection',
                      ),
                      const SizedBox(height: 24),
                      const _DialogSectionLabel('Final Rating'),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: List.generate(5, (index) {
                          final value = index + 1;
                          return IconButton(
                            onPressed: () {
                              setDialogState(() {
                                rating = value;
                              });
                            },
                            icon: Icon(
                              value <= rating
                                  ? Icons.star_rounded
                                  : Icons.star_border_rounded,
                              color: value <= rating
                                  ? Colors.amber
                                  : Theme.of(context).disabledColor,
                              size: 32,
                            ),
                          );
                        }),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: commentsController,
                        minLines: 4,
                        maxLines: 6,
                        decoration: const InputDecoration(
                          labelText: 'Review / Final Thoughts',
                          hintText: 'What did you think of the show?',
                          prefixIcon: Icon(Icons.chat_bubble_outline),
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 24),
                      FilledButton(
                        onPressed: reviewOnly && rating == 0
                            ? null
                            : () {
                                final finalStatus = reviewOnly
                                    ? show.status
                                    : ShowPayloadHelper.isFullyWatched(payload)
                                    ? 'completed'
                                    : 'archived';
                                Navigator.of(context).pop(
                                  ArchiveShowRequest(
                                    status: finalStatus,
                                    isArchived: reviewOnly
                                        ? show.isArchived
                                        : true,
                                    payloadUpdates: {
                                      'rating': rating,
                                      'comments': commentsController.text
                                          .trim(),
                                    },
                                  ),
                                );
                              },
                        child: Text(
                          reviewOnly ? 'Save Review' : 'Archive Show',
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Cancel'),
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

  _disposeControllersAfterRouteTransition([commentsController]);

  return request;
}

class _DialogTitleRow extends StatelessWidget {
  const _DialogTitleRow({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: const Color(0xFFECE9FF),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(icon, color: const Color(0xFF4F46E5)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Close',
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close),
        ),
      ],
    );
  }
}

class _CenteredDialogHeader extends StatelessWidget {
  const _CenteredDialogHeader({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            color: iconColor.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Icon(icon, color: iconColor, size: 34),
        ),
        const SizedBox(height: 14),
        Text(
          title,
          textAlign: TextAlign.center,
          style: Theme.of(
            context,
          ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _DialogSectionLabel extends StatelessWidget {
  const _DialogSectionLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(
      label.toUpperCase(),
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: const Color(0xFF8A8D99),
        fontWeight: FontWeight.w900,
        letterSpacing: 1.2,
      ),
    );
  }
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

class _TrackedBadge extends StatelessWidget {
  const _TrackedBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: MyTvColors.indigo100,
        borderRadius: BorderRadius.circular(2),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          label.toUpperCase(),
          style: const TextStyle(
            color: MyTvColors.indigo700,
            fontSize: 9,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.9,
          ),
        ),
      ),
    );
  }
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
