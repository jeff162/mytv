// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../device/native_share.dart';
import '../local/local_models.dart';
import '../shows/media_type_widgets.dart';
import '../shows/poster_image.dart';
import '../shows/show_payload_helper.dart';
import '../shows/title_identity.dart';
import '../sources/source_helper.dart';
import '../theme/mytv_theme.dart';
import 'sent_record.dart';
import 'share_bundle.dart';

/// A profile on the household server that can receive shows directly.
class ShareRecipient {
  const ShareRecipient({required this.id, required this.label});

  final String id;
  final String label;
}

/// A friend who can be tagged on a Friends share: the contact's name and
/// the friend's own profile id, which the sent record is keyed by.
class ShareFriend {
  const ShareFriend({required this.profileId, required this.name});

  final String profileId;
  final String name;
}

/// "Alice", "Alice and Bob", "Alice, Bob and Carol".
String joinNames(List<String> names) {
  if (names.length <= 1) return names.join();
  return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

/// The mark on a show that picked household recipients already have, in
/// the web's wording (`alreadyHasLabel`).
String alreadyHasLabel(List<String> names) =>
    '${joinNames(names)} ${names.length == 1 ? 'has' : 'have'} this';

/// The message after a household send: who it went to, and who was left
/// out because they already had every show, in the web's wording
/// (`householdSendMessage`).
String householdSendMessage(List<String> sentNames, List<String> skippedNames) {
  final skipped = skippedNames.isEmpty
      ? ''
      : '${joinNames(skippedNames)} already '
            '${skippedNames.length == 1 ? 'has' : 'have'} all of these';
  if (sentNames.isEmpty) return '$skipped, so nothing was sent.';
  final sent = 'Sent to ${joinNames(sentNames)}.';
  return skipped.isEmpty ? sent : '$sent $skipped.';
}

/// Who the sheet can send to in the household, or why it cannot:
/// [unavailableMessage] says why, and [canRetry] whether trying the server
/// again could change that (offline, as opposed to having no server).
typedef HouseholdShareState = ({
  List<ShareRecipient> recipients,
  String? unavailableMessage,
  bool canRetry,
});

/// A built share code and the readable contents it carries.
typedef ShareCode = ({String code, ShareBundle bundle});

/// A failure the share sheet shows to the user as written.
class ShareSheetError implements Exception {
  const ShareSheetError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The web's message around a share code, telling the friend what to do.
String shareCodeMessage(String code) =>
    'Hey! Here are some TV recommendations for you in MyTV:\n\n$code\n\n'
    "(Copy this code and click 'Import' in your MyTV app)";

/// Opens the Share sheet, ported from the web `ShareModal`:
/// - Friends (the default) builds an encrypted code on this device and ends
///   on Bundle Ready, which lists the code's readable contents, because the
///   code itself means nothing to the sender. Works offline. With [friends],
///   an optional Tag Friends step comes before the code: each tagged friend
///   who already got some of the picked shows (by [sent], the profile's
///   sent record) gets a summary line, and a warning when every show is a
///   repeat. Copying or sharing the message calls [onRecordSent] once per
///   code with the friends tagged, because a code can be made and dropped
///   with Back, and one never copied went nowhere.
/// - Household sends the shows to other profiles on the household server.
///   Choosing the tab calls [recheckHousehold], which tries the server and
///   gives the current [HouseholdShareState]. When sending is not possible
///   the tab says why in place of its choices, with Retry where trying again
///   could help, so a send is not set up only to be refused. Once
///   recipients are picked, [checkHousehold] says which listed shows each
///   already has (recipient id to show ids), and those shows are marked;
///   the server leaves them out of the send.
///
/// Errors from [onCreateCode] and [onSendHousehold] are shown inside the
/// sheet, since a toast would sit behind it. The sheet closes after a
/// household send; [onSendHousehold] reports success, and throws a
/// [ShareSheetError] when nothing was sent, which keeps the sheet open.
///
/// With [canGoBack], the first step has a Back arrow, for a page the sheet
/// can return to with the picks kept (Library's share mode, to add more
/// shows). The returned future then gives the shows still picked; it gives
/// null when the sheet was closed or the shows were sent.
Future<Set<String>?> showShareSheet({
  required BuildContext context,
  required List<LocalShow> shows,
  required Set<String> selectedShowIds,
  required List<LocalSource> sources,
  required String? Function(String? path) posterUrlForPath,
  required HouseholdShareState household,
  Future<HouseholdShareState> Function()? recheckHousehold,
  required Future<ShareCode> Function(List<LocalShow> shows) onCreateCode,
  required Future<void> Function(
    List<LocalShow> shows,
    List<String> recipientIds,
  )
  onSendHousehold,
  Future<Map<String, List<String>>> Function(
    List<LocalShow> shows,
    List<String> recipientIds,
  )?
  checkHousehold,
  List<ShareFriend> friends = const [],
  List<SentRecord> sent = const [],
  Future<void> Function(List<LocalShow> shows, List<ShareFriend> friends)?
  onRecordSent,
  bool canGoBack = false,
}) {
  return showDialog<Set<String>>(
    context: context,
    // Like the web, only the X or Done closes it.
    barrierDismissible: false,
    builder: (context) => _ShareSheet(
      shows: shows,
      selectedShowIds: selectedShowIds,
      sources: sources,
      posterUrlForPath: posterUrlForPath,
      household: household,
      recheckHousehold: recheckHousehold,
      onCreateCode: onCreateCode,
      onSendHousehold: onSendHousehold,
      checkHousehold: checkHousehold,
      friends: friends,
      sent: sent,
      onRecordSent: onRecordSent,
      canGoBack: canGoBack,
    ),
  );
}

enum _ShareMode { friends, household }

class _ShareSheet extends StatefulWidget {
  const _ShareSheet({
    required this.shows,
    required this.selectedShowIds,
    required this.sources,
    required this.posterUrlForPath,
    required this.household,
    required this.recheckHousehold,
    required this.onCreateCode,
    required this.onSendHousehold,
    required this.checkHousehold,
    required this.friends,
    required this.sent,
    required this.onRecordSent,
    required this.canGoBack,
  });

  final List<LocalShow> shows;

  /// The shows ticked when the sheet opens: all of a Library share-mode
  /// selection, none when opened from the Recs header, as on the web.
  final Set<String> selectedShowIds;
  final List<LocalSource> sources;
  final String? Function(String? path) posterUrlForPath;
  final HouseholdShareState household;
  final Future<HouseholdShareState> Function()? recheckHousehold;
  final Future<ShareCode> Function(List<LocalShow> shows) onCreateCode;
  final Future<void> Function(List<LocalShow> shows, List<String> recipientIds)
  onSendHousehold;
  final Future<Map<String, List<String>>> Function(
    List<LocalShow> shows,
    List<String> recipientIds,
  )?
  checkHousehold;
  final List<ShareFriend> friends;
  final List<SentRecord> sent;
  final Future<void> Function(List<LocalShow> shows, List<ShareFriend> friends)?
  onRecordSent;

  /// Whether the first step offers Back to the page that opened the sheet.
  final bool canGoBack;

  @override
  State<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<_ShareSheet> {
  _ShareMode _mode = _ShareMode.friends;
  late final Set<String> _selectedShowIds = {...widget.selectedShowIds};
  final Set<String> _selectedRecipientIds = {};
  late HouseholdShareState _household = widget.household;
  bool _checkingHousehold = false;
  bool _busy = false;
  String? _error;
  ShareCode? _result;
  bool _copied = false;
  Timer? _copiedTimer;

  /// Whether the Friends flow is on its Tag Friends step.
  bool _taggingFriends = false;
  final Set<String> _taggedFriendIds = {};

  /// The sent record, plus what this sheet has recorded since it opened.
  late final List<SentRecord> _sent = [...widget.sent];

  /// Whether the current code's send has been recorded, so copying and
  /// sharing the same code record it once.
  bool _sendRecorded = false;

  /// The "Suggestions only" switch, null until the user flips it: until then
  /// it is on whenever it is offered.
  bool? _suggestionsOnly;

  /// Whether the picker offers "Suggestions only": when it lists the whole
  /// library (opened with nothing picked, as from the Recs header) and some
  /// show is marked "Suggest to others", so the filtered list is never empty.
  late final bool _offerSuggestionsOnly =
      widget.selectedShowIds.isEmpty && widget.shows.any(_suggestsToOthers);

  bool get _suggestionsOnlyOn =>
      _offerSuggestionsOnly && (_suggestionsOnly ?? true);

  static bool _suggestsToOthers(LocalShow show) =>
      ShowPayloadHelper.asBoolValue(
        ShowPayloadHelper.decodeObjectMap(show.rawJson)['suggestToOthers'],
      ) ??
      false;

  /// The shows the picker lists. Picked shows stay listed with "Suggested
  /// only" on, so the count matches what is shown.
  List<LocalShow> get _listedShows => [
    for (final show in widget.shows)
      if (!_suggestionsOnlyOn ||
          _suggestsToOthers(show) ||
          _selectedShowIds.contains(show.id))
        show,
  ];

  /// For each show id, the picked recipients who already have the show.
  Map<String, List<String>> _alreadyHas = const {};

  /// Counts household checks, so a slow answer to an earlier pick does not
  /// replace a later one.
  int _householdCheck = 0;

  List<ShareFriend> get _taggedFriends => [
    for (final friend in widget.friends)
      if (_taggedFriendIds.contains(friend.profileId)) friend,
  ];

  /// One line per tagged friend who already got some of the picked shows.
  List<({String text, bool allRepeats})> get _friendSummaries {
    final shows = [
      for (final show in _selectedShows) ShowPayloadHelper.titleKeyOfShow(show),
    ];
    return [
      for (final friend in _taggedFriends)
        if (sentSummary(
              friend.name,
              countSentToFriend(shows, _sent, friend.profileId),
              shows.length,
            )
            case final text?)
          (
            text: text,
            allRepeats:
                countSentToFriend(shows, _sent, friend.profileId) >=
                shows.length,
          ),
    ];
  }

  /// Marks the listed shows the picked recipients already have. Every
  /// listed show is checked, not only the picked ones, so the marks are
  /// there whichever order the user picks in. The marks are a courtesy:
  /// the server leaves those shows out of the send either way.
  Future<void> _refreshAlreadyHas() async {
    final check = widget.checkHousehold;
    final token = ++_householdCheck;
    if (check == null || _selectedRecipientIds.isEmpty) {
      setState(() => _alreadyHas = const {});
      return;
    }
    Map<String, List<String>> byRecipient;
    try {
      byRecipient = await check(widget.shows, _selectedRecipientIds.toList());
    } on Object {
      byRecipient = const {};
    }
    if (!mounted || token != _householdCheck) return;
    final byShow = <String, List<String>>{};
    for (final recipient in _household.recipients) {
      for (final showId in byRecipient[recipient.id] ?? const <String>[]) {
        byShow.putIfAbsent(showId, () => []).add(recipient.label);
      }
    }
    setState(() => _alreadyHas = byShow);
  }

  /// Records the send for the friends tagged, the first time this code is
  /// copied or shared.
  Future<void> _recordSend() async {
    final record = widget.onRecordSent;
    final friends = _taggedFriends;
    if (_sendRecorded || record == null || friends.isEmpty) return;
    _sendRecorded = true;
    final shows = _selectedShows;
    try {
      await record(shows, friends);
    } on Object catch (error) {
      _sendRecorded = false;
      if (mounted) {
        setState(
          () => _error = "Couldn't remember who this was sent to: $error",
        );
      }
      return;
    }
    _sent.addAll([
      for (final friend in friends)
        for (final show in shows)
          (
            friendProfileId: friend.profileId,
            mediaType: ShowPayloadHelper.extractMediaTypeFromShow(show),
            tmdbId: ShowPayloadHelper.extractTmdbIdFromShow(show),
            title: show.title,
          ),
    ]);
  }

  List<LocalShow> get _selectedShows => [
    for (final show in widget.shows)
      if (_selectedShowIds.contains(show.id)) show,
  ];

  bool get _householdBlocked =>
      _mode == _ShareMode.household && _household.unavailableMessage != null;

  bool get _canSend =>
      !_busy &&
      _selectedShowIds.isNotEmpty &&
      (_mode == _ShareMode.friends ||
          (_household.unavailableMessage == null &&
              _selectedRecipientIds.isNotEmpty));

  Future<void> _recheckHousehold() async {
    final recheck = widget.recheckHousehold;
    if (recheck == null || _checkingHousehold) return;
    setState(() => _checkingHousehold = true);
    final HouseholdShareState state;
    try {
      state = await recheck();
    } finally {
      if (mounted) setState(() => _checkingHousehold = false);
    }
    if (!mounted) return;
    final ids = {for (final recipient in state.recipients) recipient.id};
    setState(() {
      _household = state;
      _selectedRecipientIds.removeWhere((id) => !ids.contains(id));
    });
    unawaited(_refreshAlreadyHas());
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  Future<void> _send() async {
    if (!_canSend) return;
    // Friends with a friend list: tagging comes before the code. It is
    // optional, so the step's own Send goes on with none tagged.
    if (_mode == _ShareMode.friends &&
        !_taggingFriends &&
        widget.friends.isNotEmpty) {
      setState(() {
        _taggingFriends = true;
        _error = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_mode == _ShareMode.friends) {
        final result = await widget.onCreateCode(_selectedShows);
        if (!mounted) return;
        setState(() {
          _result = result;
          _sendRecorded = false;
        });
      } else {
        await widget.onSendHousehold(
          _selectedShows,
          _selectedRecipientIds.toList(),
        );
        if (!mounted) return;
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = error is ShareSheetError
            ? error.message
            : 'Unable to share: $error',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Opens the device's share sheet with the full message. Where the
  /// sheet cannot open, copies instead.
  Future<void> _shareNatively(BuildContext anchor) async {
    final result = _result;
    if (result == null) return;
    final opened = await shareTextNatively(
      shareCodeMessage(result.code),
      anchor: anchor,
      subject: 'TV recommendations from ${result.bundle.senderName}',
    );
    if (opened) {
      await _recordSend();
    } else {
      await _copy();
    }
  }

  Future<void> _copy() async {
    final result = _result;
    if (result == null) return;
    await Clipboard.setData(ClipboardData(text: shareCodeMessage(result.code)));
    await _recordSend();
    if (!mounted) return;
    _copiedTimer?.cancel();
    setState(() => _copied = true);
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    // Tailwind `sm` breakpoint: below it the web shows a tall bottom sheet.
    final isPhone = size.width < 640;
    final result = _result;
    final palette = MyTvPalette.of(context);
    final picking = result == null && !_taggingFriends;
    final body = SingleChildScrollView(
      child: result != null
          ? _buildResult(result)
          : _taggingFriends
          ? _buildFriends()
          : _buildPicker(),
    );

    return Dialog(
      alignment: isPhone ? Alignment.bottomCenter : Alignment.center,
      insetPadding: const EdgeInsets.all(16),
      backgroundColor: palette.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 24,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 512,
          maxHeight: size.height * .85,
        ),
        child: SizedBox(
          height: isPhone ? size.height * .85 : null,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(),
                const SizedBox(height: 24),
                if (picking) ...[
                  _buildModeToggle(),
                  const SizedBox(height: 24),
                  // Household recipients sit above the show list, so they
                  // stay in view however many shows are listed.
                  if (_mode == _ShareMode.household) ...[
                    _buildRecipients(),
                    const SizedBox(height: 24),
                  ],
                ],
                if (!_householdBlocked) ...[
                  // Above the scrolling list, so the count and the
                  // Suggestions only switch stay in view as the user picks.
                  if (picking) _buildPickerLabel(),
                  if (isPhone) Expanded(child: body) else Flexible(child: body),
                  if (result == null) _buildFooter(),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Back one step, with every choice kept: from Bundle Ready to the step
  /// before it (Tag Friends when there are friends, else the picker), and
  /// from Tag Friends to the picker. A code left behind is dropped; unless
  /// it was copied, it was never sent anywhere.
  void _backOneStep() {
    _copiedTimer?.cancel();
    setState(() {
      if (_result != null) {
        _result = null;
        _copied = false;
      } else {
        _taggingFriends = false;
      }
      _error = null;
    });
  }

  Widget _buildHeader() {
    final palette = MyTvPalette.of(context);
    final tagging = _result == null && _taggingFriends;
    return Row(
      children: [
        if (_result != null || _taggingFriends || widget.canGoBack) ...[
          IconButton(
            tooltip: 'Back',
            onPressed: _result != null || _taggingFriends
                ? _backOneStep
                : () => Navigator.of(context).pop({..._selectedShowIds}),
            visualDensity: VisualDensity.compact,
            icon: Icon(
              Icons.chevron_left,
              size: 20,
              color: palette.textTertiary,
            ),
          ),
          const SizedBox(width: 4),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tagging ? 'TAG FRIENDS' : 'SHARE TITLES',
                style: TextStyle(
                  fontSize: 20,
                  height: 1,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 2,
                  color: palette.text,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                tagging
                    ? 'OPTIONAL — TO AVOID REPEATS'
                    : 'SEND YOUR FAVORITES TO A FRIEND',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.25,
                  color: palette.textSecondary,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Close',
          onPressed: () => Navigator.of(context).pop(),
          icon: Icon(Icons.close, size: 20, color: palette.textTertiary),
        ),
      ],
    );
  }

  Widget _buildModeToggle() {
    final palette = MyTvPalette.of(context);
    Widget button(String label, _ShareMode mode) {
      final selected = _mode == mode;
      return Expanded(
        child: Material(
          color: selected ? palette.accent : palette.surfaceMuted,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              setState(() {
                _mode = mode;
                _error = null;
              });
              if (mode == _ShareMode.household) unawaited(_recheckHousehold());
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: selected ? palette.onAccent : palette.textSecondary,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        button('Friends', _ShareMode.friends),
        const SizedBox(width: 8),
        button('Household', _ShareMode.household),
      ],
    );
  }

  Widget _buildPickerLabel() {
    return _SectionLabel(
      icon: Icons.share_outlined,
      text: 'SELECT TITLES (${_selectedShowIds.length})',
      trailing: _offerSuggestionsOnly
          ? _SuggestionsOnlySwitch(
              value: _suggestionsOnlyOn,
              onChanged: (value) => setState(() => _suggestionsOnly = value),
            )
          : null,
    );
  }

  Widget _buildPicker() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final show in _listedShows)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _ShowPickRow(
              title: show.title,
              mediaType: ShowPayloadHelper.extractMediaTypeFromShow(show),
              subtitle: SourceHelper.displaySourceName(
                show.service,
                widget.sources,
              ),
              posterUrl: ShowPayloadHelper.posterUrl(
                ShowPayloadHelper.decodeObjectMap(show.rawJson),
                widget.posterUrlForPath,
                tmdbSize: ShowPayloadHelper.cardPosterSize,
              ),
              note: switch (_alreadyHas[show.id]) {
                final names? when _mode == _ShareMode.household =>
                  alreadyHasLabel(names),
                _ => null,
              },
              selected: _selectedShowIds.contains(show.id),
              onTap: () => setState(() {
                if (!_selectedShowIds.remove(show.id)) {
                  _selectedShowIds.add(show.id);
                }
              }),
            ),
          ),
      ],
    );
  }

  /// The optional Tag Friends step: pills like the Household recipients,
  /// with a line for each tagged friend who already got some of the shows.
  Widget _buildFriends() {
    final palette = MyTvPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionLabel(
          icon: Icons.people_outline,
          text:
              'TAG FRIENDS (${_taggedFriendIds.length}/${widget.friends.length})',
        ),
        const _Note(
          "Tap the friends you're sending this to, and MyTV will remember "
          'what each one got and warn you before you send them the same '
          'titles again. The code is the same either way.',
        ),
        const SizedBox(height: 16),
        for (final summary in _friendSummaries)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              summary.text,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: summary.allRepeats
                    ? palette.warning.foreground
                    : palette.textSecondary,
              ),
            ),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final friend in widget.friends)
              _RecipientPill(
                label: friend.name,
                selected: _taggedFriendIds.contains(friend.profileId),
                onTap: () => setState(() {
                  if (!_taggedFriendIds.remove(friend.profileId)) {
                    _taggedFriendIds.add(friend.profileId);
                  }
                }),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildRecipients() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionLabel(
          icon: Icons.person_outline,
          text: 'SEND TO (${_selectedRecipientIds.length})',
        ),
        if (_household.unavailableMessage case final message?)
          _UnavailableNote(
            message: _checkingHousehold ? 'Checking the connection…' : message,
            onRetry: _household.canRetry && !_checkingHousehold
                ? () => unawaited(_recheckHousehold())
                : null,
          )
        else if (_household.recipients.isEmpty)
          const _Note(
            'No other household profiles are available to share with.',
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final recipient in _household.recipients)
                _RecipientPill(
                  label: recipient.label,
                  selected: _selectedRecipientIds.contains(recipient.id),
                  onTap: () {
                    setState(() {
                      if (!_selectedRecipientIds.remove(recipient.id)) {
                        _selectedRecipientIds.add(recipient.id);
                      }
                    });
                    unawaited(_refreshAlreadyHas());
                  },
                ),
            ],
          ),
      ],
    );
  }

  Widget _buildFooter() {
    final count = _selectedShowIds.length;
    final shows = '$count ${count == 1 ? 'TITLE' : 'TITLES'}';
    final palette = MyTvPalette.of(context);
    final tagged = _taggedFriendIds.length;
    final label = _busy
        ? 'SENDING...'
        : _taggingFriends
        ? tagged == 0
              ? 'SEND WITHOUT TAGGING'
              : '${_friendSummaries.any((s) => s.allRepeats) ? 'SEND ANYWAY' : 'SEND'} '
                    '(TAG $tagged)'
        : _mode == _ShareMode.friends
        ? 'SEND TO FRIENDS ($shows)'
        : 'SHARE LOCALLY ($shows)';
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: palette.danger),
              ),
            ),
          Opacity(
            opacity: _canSend ? 1 : .5,
            child: Material(
              color: palette.accent,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: _canSend ? _send : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (!_busy) ...[
                        Icon(
                          Icons.send_outlined,
                          size: 18,
                          color: palette.onAccent,
                        ),
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.5,
                            color: palette.onAccent,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResult(ShareCode result) {
    final bundle = result.bundle;
    final count = bundle.shows.length;
    final palette = MyTvPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: palette.statusWatching.background,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.check,
                  size: 16,
                  color: palette.statusWatching.foreground,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                'BUNDLE READY',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 2,
                  color: palette.text,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Text(
              nativeShareAvailable
                  ? 'Share or copy the message and send it with your favorite '
                        'messaging app. Your friend opens it with Import in MyTV.'
                  : 'Copy the message and send it with your favorite messaging '
                        'app. Your friend opens it with Import in MyTV.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: palette.textSecondary),
            ),
          ),
          const SizedBox(height: 24),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: palette.surfaceInset,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: palette.borderStrong),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SectionLabel(
                  icon: Icons.share_outlined,
                  text:
                      'FROM ${bundle.senderName.toUpperCase()} · '
                      '$count ${count == 1 ? 'TITLE' : 'TITLES'}',
                ),
                for (final show in bundle.shows)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _BundleShowRow(
                      title: show.title,
                      mediaType: show.mediaType,
                      service: show.service,
                      posterUrl: ShowPayloadHelper.posterUrl({
                        'posterUrl': show.posterUrl,
                      }, widget.posterUrlForPath),
                    ),
                  ),
                const SizedBox(height: 8),
                if (nativeShareAvailable) ...[
                  Builder(
                    builder: (anchor) => FilledButton.icon(
                      onPressed: () => _shareNatively(anchor),
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.inverse,
                        foregroundColor: palette.onInverse,
                        minimumSize: const Size.fromHeight(44),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.5,
                        ),
                      ),
                      icon: const Icon(Icons.share_outlined, size: 14),
                      label: const Text('SHARE MESSAGE'),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Material(
                  color: palette.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: palette.borderStrong),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: _copy,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            _copied ? Icons.check : Icons.copy,
                            size: 14,
                            color: _copied ? palette.success : palette.text,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _copied ? 'COPIED' : 'COPY FULL MESSAGE',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.5,
                              color: palette.text,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(
              'DONE',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w900,
                letterSpacing: 2.4,
                color: palette.textTertiary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.icon, required this.text, this.trailing});

  final IconData icon;
  final String text;

  /// A control at the right end of the row.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final color = MyTvPalette.of(context).textTertiary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w900,
                letterSpacing: 1,
                color: color,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// The picker's "Suggestions only" switch, small enough to sit in its label
/// row, as on the web.
class _SuggestionsOnlySwitch extends StatelessWidget {
  const _SuggestionsOnlySwitch({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: InkWell(
        onTap: () => onChanged(!value),
        borderRadius: BorderRadius.circular(12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'SUGGESTIONS ONLY',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w900,
                letterSpacing: 1,
                color: MyTvPalette.of(context).textTertiary,
              ),
            ),
            const SizedBox(width: 4),
            SizedBox(
              height: 20,
              child: FittedBox(
                // Colored by the theme's switch theme.
                child: Switch(
                  value: value,
                  onChanged: onChanged,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Why household sending is not possible, with Retry where it could help.
class _UnavailableNote extends StatelessWidget {
  const _UnavailableNote({required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Note(message),
        if (onRetry != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('Retry'),
            ),
          ),
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 12,
        color: MyTvPalette.of(context).textSecondary,
      ),
    );
  }
}

class _Poster extends StatelessWidget {
  const _Poster({required this.url, this.overlay});

  final String? url;
  final Widget? overlay;

  @override
  Widget build(BuildContext context) {
    final url = this.url;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 40,
        height: 56,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: MyTvPalette.of(context).surfaceMuted),
            if (url != null && url.isNotEmpty)
              PosterImage(
                url: url,
                width: 40,
                height: 56,
                placeholder: const SizedBox.shrink(),
                loading: const SizedBox.shrink(),
              ),
            ?overlay,
          ],
        ),
      ),
    );
  }
}

TextStyle _rowTitleStyle(MyTvPalette palette) =>
    TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: palette.text);

TextStyle _rowSubtitleStyle(MyTvPalette palette) => TextStyle(
  fontSize: 10,
  fontWeight: FontWeight.w900,
  letterSpacing: 1,
  color: palette.textTertiary,
);

class _ShowPickRow extends StatelessWidget {
  const _ShowPickRow({
    required this.title,
    required this.mediaType,
    required this.subtitle,
    required this.posterUrl,
    required this.selected,
    required this.onTap,
    this.note,
  });

  final String title;
  final MediaType mediaType;
  final String subtitle;
  final String? posterUrl;
  final bool selected;
  final VoidCallback onTap;

  /// A line under the service, such as who already has the show.
  final String? note;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final note = this.note;
    return _SelectableRow(
      selected: selected,
      onTap: onTap,
      padding: const EdgeInsets.all(8),
      children: [
        _Poster(
          url: posterUrl,
          overlay: selected
              ? ColoredBox(
                  color: palette.accent.faded(.8),
                  child: Icon(Icons.check, size: 20, color: palette.onAccent),
                )
              : null,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _rowTitleStyle(
                  palette,
                ).copyWith(color: selected ? palette.accentStrong : null),
              ),
              _TypeAndService(mediaType: mediaType, service: subtitle),
              if (note != null)
                Text(
                  note,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: palette.warning.foreground,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The web's recipient pill: solid indigo with a check when picked.
class _RecipientPill extends StatelessWidget {
  const _RecipientPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final foreground = selected ? palette.onAccent : palette.textStrong;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? palette.accent : palette.surfaceMuted,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                Icon(
                  selected ? Icons.check : Icons.person_outline,
                  size: 12,
                  color: foreground,
                ),
                Flexible(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: foreground,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The web picker's row: indigo tint and border when selected.
class _SelectableRow extends StatelessWidget {
  const _SelectableRow({
    required this.selected,
    required this.onTap,
    required this.padding,
    required this.children,
  });

  final bool selected;
  final VoidCallback onTap;
  final EdgeInsets padding;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Material(
      color: selected ? palette.accentTint : palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: selected ? palette.accentFaint : palette.border,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: padding,
          child: Row(children: children),
        ),
      ),
    );
  }
}

class _BundleShowRow extends StatelessWidget {
  const _BundleShowRow({
    required this.title,
    required this.mediaType,
    required this.service,
    required this.posterUrl,
  });

  final String title;
  final MediaType mediaType;
  final String? service;
  final String? posterUrl;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Row(
      children: [
        _Poster(url: posterUrl),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _rowTitleStyle(palette),
              ),
              _TypeAndService(mediaType: mediaType, service: service),
            ],
          ),
        ),
      ],
    );
  }
}

/// A listed title's TV or Movie badge, since a series and a film can share
/// a name, then its service when it has one.
class _TypeAndService extends StatelessWidget {
  const _TypeAndService({required this.mediaType, required this.service});

  final MediaType mediaType;
  final String? service;

  @override
  Widget build(BuildContext context) {
    final service = this.service;
    return Row(
      spacing: 6,
      children: [
        MediaTypeBadge(mediaType: mediaType),
        if (service != null && service.isNotEmpty)
          Flexible(
            child: Text(
              service.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _rowSubtitleStyle(MyTvPalette.of(context)),
            ),
          ),
      ],
    );
  }
}
