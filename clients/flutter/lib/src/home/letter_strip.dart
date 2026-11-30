// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../local/local_models.dart';
import '../shows/list_controls.dart';
import '../theme/mytv_theme.dart';

/// Scrolls to a title in a list that builds only the cards near the screen.
///
/// - Each card is wrapped in a [TitleAnchor], which registers while built.
/// - A built card is scrolled to exactly, below the pinned headers.
/// - For one not built, the position is estimated from the height of the
///   cards that are, and tried again once those around it are built. Cards
///   differ little in height, so a few tries reach it.
/// - A newer jump ends the one before, so dragging down the strip follows
///   the finger.
class TitleJumper {
  static const _maxTries = 20;

  final Map<String, BuildContext> _built = {};
  int _jump = 0;

  Future<void> jumpTo(List<String> ids, String id) async {
    final jump = ++_jump;
    final target = ids.indexOf(id);
    for (var tries = 0; tries < _maxTries; tries++) {
      final context = _built[id];
      if (context != null && context.mounted) {
        await Scrollable.ensureVisible(context);
        return;
      }
      if (!_estimate(ids, target)) return;
      await WidgetsBinding.instance.endOfFrame;
      if (jump != _jump) return;
    }
  }

  bool _estimate(List<String> ids, int target) {
    final built = [
      for (var i = 0; i < ids.length; i++)
        if (_built[ids[i]] case final context? when context.mounted)
          (index: i, context: context),
    ];
    if (built.isEmpty) return false;
    final first = built.first;
    final last = built.last;
    final position = Scrollable.of(first.context).position;
    double top(BuildContext context) =>
        (context.findRenderObject()! as RenderBox)
            .localToGlobal(Offset.zero)
            .dy;
    final near = target < first.index ? first : last;
    final span = last.index - first.index;
    final height = span > 0
        ? (top(last.context) - top(first.context)) / span
        : near.context.size!.height;
    position.jumpTo(
      (position.pixels +
              top(near.context) +
              (target - near.index) * height -
              // Aim for the middle of the screen, so a small error either
              // way still builds the card.
              position.viewportDimension / 2)
          .clamp(position.minScrollExtent, position.maxScrollExtent),
    );
    return true;
  }
}

class TitleAnchor extends StatefulWidget {
  const TitleAnchor({
    super.key,
    required this.jumper,
    required this.id,
    required this.child,
  });

  final TitleJumper jumper;
  final String id;
  final Widget child;

  @override
  State<TitleAnchor> createState() => _TitleAnchorState();
}

class _TitleAnchorState extends State<TitleAnchor> {
  @override
  void initState() {
    super.initState();
    widget.jumper._built[widget.id] = context;
  }

  @override
  void didUpdateWidget(TitleAnchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    _unregister(oldWidget);
    widget.jumper._built[widget.id] = context;
  }

  @override
  void dispose() {
    _unregister(widget);
    super.dispose();
  }

  // Another card may have taken the id over already.
  void _unregister(TitleAnchor anchor) {
    if (anchor.jumper._built[anchor.id] == context) {
      anchor.jumper._built.remove(anchor.id);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Draws the letter strip over the right edge of a page whose list is sorted
/// by title. Empty [titles] (another sort) shows none.
class LetterStripLayer extends StatefulWidget {
  const LetterStripLayer({
    super.key,
    required this.titles,
    required this.builder,
  });

  final List<LocalShow> titles;
  final Widget Function(TitleJumper jumper) builder;

  @override
  State<LetterStripLayer> createState() => _LetterStripLayerState();
}

class _LetterStripLayerState extends State<LetterStripLayer> {
  final _jumper = TitleJumper();

  @override
  Widget build(BuildContext context) {
    final targets = letterTargets(widget.titles);
    return Stack(
      children: [
        Positioned.fill(child: widget.builder(_jumper)),
        if (targets.length > 1)
          Positioned(
            top: 0,
            bottom: 0,
            right: 0,
            width: 16,
            child: Center(
              child: FractionallySizedBox(
                heightFactor: 0.6,
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: targets.length * 16.0,
                    ),
                    child: _LetterStrip(targets: targets, onJump: _jumpTo),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  void _jumpTo(LetterTarget target) => unawaited(
    _jumper.jumpTo([for (final show in widget.titles) show.id], target.id),
  );
}

class _LetterStrip extends StatelessWidget {
  const _LetterStrip({required this.targets, required this.onJump});

  final List<LetterTarget> targets;
  final ValueChanged<LetterTarget> onJump;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        void jumpAt(Offset position) {
          final index = (position.dy / constraints.maxHeight * targets.length)
              .floor();
          onJump(targets[index.clamp(0, targets.length - 1)]);
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) => jumpAt(details.localPosition),
          onVerticalDragUpdate: (details) => jumpAt(details.localPosition),
          child: Column(
            children: [
              for (final target in targets)
                Expanded(
                  child: Semantics(
                    button: true,
                    label: 'Jump to ${target.letter}',
                    onTap: () => onJump(target),
                    excludeSemantics: true,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        target.letter,
                        style: TextStyle(
                          fontSize: 9,
                          height: 1,
                          fontWeight: FontWeight.w900,
                          color: palette.accent,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
