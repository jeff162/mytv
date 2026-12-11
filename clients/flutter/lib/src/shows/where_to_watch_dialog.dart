// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../local/local_models.dart';
import '../theme/mytv_theme.dart';
import 'just_watch_credit.dart';
import 'movie_availability.dart';
import 'show_payload_helper.dart';

/// Provider kinds that are services to watch on, as opposed to stores.
const _watchOnKinds = {'flatrate', 'free', 'ads'};

const _providerKindLabels = {
  'flatrate': 'Subscription required',
  'free': 'Free',
  'ads': 'Free with ads',
  'rent': 'Rent',
  'buy': 'Buy',
};

/// Every provider of a title by kind, with the JustWatch credit, as the
/// web's `WhereToWatchModal`: opened from a movie's availability line on
/// Watch Now, and from a recommendation's card, which adds the title's
/// details above ([about]; the providers then get a "Where to watch"
/// heading) and its Accept and Delete buttons below the providers
/// ([actions], built inside the dialog so they can close it). A service
/// to watch on (not a store to rent or buy from) that
/// is not a source offers Add as source, through [onAddSource].
///
/// The dialog keeps the [sources] it opened with, as a page over the home
/// screen does, so a service added here is marked as a source by name
/// until it closes; the card beneath moves with the home screen.
Future<void> showWhereToWatchDialog({
  required BuildContext context,
  required String heading,
  String? subheading,
  required Map<String, Object?>? tmdbData,
  required List<LocalSource> sources,
  required Future<void> Function(String name) onAddSource,
  Widget? about,
  WidgetBuilder? actions,
}) {
  final added = <String>{};
  String? adding;
  final groups = MovieAvailabilityRules.providers(tmdbData, sources);
  final tmdbLink = switch (tmdbData?['watch_providers']) {
    final Map<Object?, Object?> providers => Uri.tryParse(
      ShowPayloadHelper.asStringValue(providers['link']) ?? '',
    ),
    _ => null,
  };

  return showDialog<void>(
    context: context,
    barrierColor: MyTvColors.zinc900.withValues(alpha: 0.4),
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) {
        final palette = MyTvPalette.of(context);
        final isPhone = MediaQuery.sizeOf(context).width < 640;
        Future<void> addAsSource(String name) async {
          setDialogState(() => adding = name);
          try {
            await onAddSource(name);
            added.add(name);
          } finally {
            if (context.mounted) setDialogState(() => adding = null);
          }
        }

        return Dialog(
          alignment: isPhone ? Alignment.bottomCenter : Alignment.center,
          insetPadding: EdgeInsets.fromLTRB(16, 16, 16, isPhone ? 96 : 16),
          backgroundColor: palette.surface,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 384,
              maxHeight: MediaQuery.sizeOf(context).height * 0.85,
            ),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              heading,
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                fontStyle: FontStyle.italic,
                                color: palette.text,
                              ),
                            ),
                            if (subheading != null)
                              Text(
                                subheading,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.textSecondary,
                                ),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close, size: 20),
                        color: palette.textTertiary,
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 16,
                        children: [
                          if (about != null) ...[
                            about,
                            Text(
                              'Where to watch',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: palette.text,
                              ),
                            ),
                          ],
                          if (groups.isEmpty)
                            Text(
                              'No streaming, rental or purchase options '
                              'in your region yet.',
                              style: TextStyle(
                                fontSize: 14,
                                fontStyle: FontStyle.italic,
                                color: palette.textTertiary,
                              ),
                            ),
                          for (final group in groups)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 4,
                              children: [
                                Text(
                                  _providerKindLabels[group.kind]!
                                      .toUpperCase(),
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 1,
                                    color: palette.textTertiary,
                                  ),
                                ),
                                for (final provider in group.providers)
                                  _ProviderRow(
                                    provider: provider,
                                    added: added.contains(provider.name),
                                    adding: adding == provider.name,
                                    onAdd:
                                        adding == null &&
                                            _watchOnKinds.contains(group.kind)
                                        ? () => addAsSource(provider.name)
                                        : null,
                                    offersAdd: _watchOnKinds.contains(
                                      group.kind,
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (actions != null) ...[
                    const SizedBox(height: 16),
                    actions(context),
                  ],
                  const SizedBox(height: 16),
                  Divider(height: 1, color: palette.border),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Expanded(child: JustWatchCredit()),
                      // TMDB data is written by whichever client stored the
                      // row, so only a web address is opened.
                      if (tmdbLink != null && tmdbLink.isScheme('https'))
                        TextButton.icon(
                          onPressed: () async {
                            try {
                              await launchUrl(
                                tmdbLink,
                                mode: LaunchMode.externalApplication,
                              );
                            } catch (e) {
                              debugPrint('Opening $tmdbLink failed: $e');
                            }
                          },
                          iconAlignment: IconAlignment.end,
                          icon: const Icon(Icons.open_in_new, size: 12),
                          label: const Text(
                            'Details on TMDB',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _ProviderRow extends StatelessWidget {
  const _ProviderRow({
    required this.provider,
    required this.added,
    required this.adding,
    required this.offersAdd,
    required this.onAdd,
  });

  final MovieProvider provider;

  /// Made a source while the dialog is open.
  final bool added;
  final bool adding;

  /// A service to watch on that is not a source, so Add as source shows.
  final bool offersAdd;

  /// Null while another add is running.
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final source =
        provider.source ?? (added ? (name: provider.name, active: true) : null);
    return Row(
      children: [
        Expanded(
          child: Text(
            provider.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14, color: palette.text),
          ),
        ),
        if (source == null && offersAdd)
          TextButton(
            onPressed: onAdd,
            style: TextButton.styleFrom(
              foregroundColor: palette.accent,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              minimumSize: const Size(0, 24),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              adding ? 'Adding…' : 'Add as source',
              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
            ),
          ),
        if (source != null)
          DecoratedBox(
            decoration: BoxDecoration(
              color: source.active
                  ? palette.positiveTint
                  : palette.warning.background,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Text(
                source.active ? 'YOUR SOURCE' : 'PAUSED',
                style: TextStyle(
                  fontSize: 8,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.8,
                  color: source.active
                      ? palette.positive
                      : palette.warning.foreground,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
