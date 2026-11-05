// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/material.dart';

import '../theme/mytv_theme.dart';

/// The web's Source Reactivated summary: which shows came back into active
/// tracking when [sourceName] was turned back on, each with its badge. It
/// closes only from its own buttons, as on the web.
Future<void> showSourceReactivatedDialog({
  required BuildContext context,
  required String sourceName,
  required List<({String title, String badgeLabel})> shows,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.black38,
    builder: (context) =>
        _SourceReactivatedDialog(sourceName: sourceName, shows: shows),
  );
}

class _SourceReactivatedDialog extends StatelessWidget {
  const _SourceReactivatedDialog({
    required this.sourceName,
    required this.shows,
  });

  final String sourceName;
  final List<({String title, String badgeLabel})> shows;

  @override
  Widget build(BuildContext context) {
    final count = shows.length;
    final maxListHeight = MediaQuery.sizeOf(context).height * 0.55;

    return Dialog(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 672),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: MyTvColors.zinc200),
            boxShadow: myTvShadow2xl,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DecoratedBox(
                decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: MyTvColors.zinc200)),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 12, 24),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'SOURCE REACTIVATED',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 4,
                                color: MyTvColors.zinc500,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              '$sourceName is available again',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: MyTvColors.zinc900,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'We restored $count completed show${count == 1 ? '' : 's'} because new episodes aired while this source chain was unavailable.',
                              style: const TextStyle(
                                fontSize: 14,
                                height: 1.43,
                                color: MyTvColors.zinc600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close summary',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close, size: 20),
                        color: MyTvColors.zinc500,
                      ),
                    ],
                  ),
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxListHeight),
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(24),
                  itemCount: shows.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 16),
                  itemBuilder: (context, index) =>
                      _RestoredShowRow(show: shows[index]),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                child: Material(
                  color: MyTvColors.indigo600,
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => Navigator.of(context).pop(),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        'Got it',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RestoredShowRow extends StatelessWidget {
  const _RestoredShowRow({required this.show});

  final ({String title, String badgeLabel}) show;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: MyTvColors.zinc50,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: MyTvColors.zinc200),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  show.title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: MyTvColors.zinc900,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Restored to active tracking',
                  style: TextStyle(fontSize: 11, color: MyTvColors.zinc500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(
                color: MyTvColors.emerald100,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                show.badgeLabel.toUpperCase(),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 3,
                  color: MyTvColors.emerald700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
