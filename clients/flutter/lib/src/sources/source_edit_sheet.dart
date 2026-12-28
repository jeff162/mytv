// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../local/local_models.dart';
import '../theme/mytv_theme.dart';
import '../theme/panel_dialog.dart';
import 'source_form_widgets.dart';
import 'source_helper.dart';

/// What the Edit sheet saves. The links are null unless chosen.
class SourceEdit {
  const SourceEdit({
    required this.name,
    required this.type,
    required this.networkName,
    required this.aliasForSourceId,
    required this.providedBySourceId,
  });

  final String name;
  final String type;
  final String? networkName;
  final String? aliasForSourceId;
  final String? providedBySourceId;
}

/// The web's Edit Source sheet: name, type, network, and whether the
/// source stands alone, is the same as another, or is provided by one.
/// [onSave] resolves to whether it saved; on failure it reports the error
/// and the sheet stays open, as on the web. [onNotice] shows a refusal.
Future<void> showSourceEditSheet({
  required BuildContext context,
  required LocalSource source,
  required List<LocalSource> sources,
  required Future<bool> Function(SourceEdit edit) onSave,
  required ValueChanged<String> onNotice,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.black38,
    builder: (context) => _SourceEditSheet(
      source: source,
      sources: sources,
      onSave: onSave,
      onNotice: onNotice,
    ),
  );
}

enum _Relationship { none, alias, provider }

class _SourceEditSheet extends StatefulWidget {
  const _SourceEditSheet({
    required this.source,
    required this.sources,
    required this.onSave,
    required this.onNotice,
  });

  final LocalSource source;
  final List<LocalSource> sources;
  final Future<bool> Function(SourceEdit edit) onSave;
  final ValueChanged<String> onNotice;

  @override
  State<_SourceEditSheet> createState() => _SourceEditSheetState();
}

class _SourceEditSheetState extends State<_SourceEditSheet> {
  late final TextEditingController _name = TextEditingController(
    text: widget.source.name,
  );
  late final TextEditingController _network = TextEditingController(
    text: widget.source.networkName ?? '',
  );
  late String _type = widget.source.type == 'ota' ? 'ota' : 'streaming';
  late _Relationship _relationship;
  String? _relatedSourceId;
  bool _saving = false;
  late final Object _openedWith;

  Object get _values =>
      (_name.text, _network.text, _type, _relationship, _relatedSourceId);

  bool get _unsaved => _values != _openedWith;

  @override
  void initState() {
    super.initState();
    final aliasFor = SourceHelper.normalizeOptionalValue(
      widget.source.aliasForSourceId,
    );
    final providedBy = SourceHelper.normalizeOptionalValue(
      widget.source.providedBySourceId,
    );
    _relationship = aliasFor != null
        ? _Relationship.alias
        : providedBy != null
        ? _Relationship.provider
        : _Relationship.none;
    _relatedSourceId = aliasFor ?? providedBy;
    _openedWith = _values;
  }

  @override
  void dispose() {
    _name.dispose();
    _network.dispose();
    super.dispose();
  }

  bool get _canSave =>
      !_saving &&
      (_relationship == _Relationship.none || _relatedSourceId != null);

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      widget.onNotice('Source name is required.');
      return;
    }
    setState(() => _saving = true);
    final saved = await widget.onSave(
      SourceEdit(
        name: name,
        type: _type,
        networkName: _type == 'ota'
            ? SourceHelper.normalizeOptionalValue(_network.text)
            : null,
        aliasForSourceId: _relationship == _Relationship.alias
            ? _relatedSourceId
            : null,
        providedBySourceId: _relationship == _Relationship.provider
            ? _relatedSourceId
            : null,
      ),
    );
    if (!mounted) return;
    if (saved) {
      Navigator.of(context).pop();
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final options = [
      for (final source in widget.sources)
        if (source.id != widget.source.id) source,
    ];
    // A link to a source no longer listed shows as unchosen.
    final selectedId = options.any((s) => s.id == _relatedSourceId)
        ? _relatedSourceId
        : null;
    final palette = MyTvPalette.of(context);

    return PanelDialog(
      title: 'Edit Source',
      subtitle: widget.source.name,
      unsaved: _unsaved,
      busy: _saving,
      actions: [
        PanelSaveButton(
          busy: _saving,
          onPressed: _unsaved && _canSave ? _save : null,
        ),
      ],
      maxWidth: 512,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          Text(
            'Use “Same as” for synonyms like Max and HBO Max. Use “Provided by” for channels that only exist through a provider like DirecTV or Fubo.',
            style: TextStyle(
              fontSize: 14,
              height: 1.43,
              color: palette.textMedium,
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SourceFieldLabel('Service Name'),
              TextField(
                controller: _name,
                onChanged: (_) => setState(() {}),
                style: sourceFieldText(context),
                decoration: sourceFieldDecoration(context),
              ),
            ],
          ),
          SourceTypeToggle(
            value: _type,
            onChanged: (type) => setState(() => _type = type),
          ),
          if (_type == 'ota')
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SourceFieldLabel('Network (Optional)'),
                TextField(
                  controller: _network,
                  onChanged: (_) => setState(() {}),
                  style: sourceFieldText(context),
                  decoration: sourceFieldDecoration(context),
                ),
              ],
            ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SourceFieldLabel('Relationship'),
              Row(
                spacing: 8,
                children: [
                  for (final (value, label) in const [
                    (_Relationship.none, 'Standalone'),
                    (_Relationship.alias, 'Same as'),
                    (_Relationship.provider, 'Provided by'),
                  ])
                    Expanded(
                      child: _ChoiceButton(
                        label: label,
                        selected: _relationship == value,
                        onTap: () => setState(() {
                          _relationship = value;
                          if (value == _Relationship.none) {
                            _relatedSourceId = null;
                          }
                        }),
                      ),
                    ),
                ],
              ),
            ],
          ),
          if (_relationship != _Relationship.none)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SourceFieldLabel(
                  _relationship == _Relationship.alias
                      ? 'Matches Source'
                      : 'Underlying Provider',
                ),
                DropdownButtonFormField<String>(
                  initialValue: selectedId,
                  isExpanded: true,
                  hint: const Text('Select a source'),
                  // The dropdown replaces the theme's text
                  // style rather than merging, losing the font.
                  style: Theme.of(
                    context,
                  ).textTheme.titleMedium?.merge(sourceFieldText(context)),
                  decoration: sourceFieldDecoration(context),
                  borderRadius: BorderRadius.circular(12),
                  items: [
                    for (final option in options)
                      DropdownMenuItem(
                        value: option.id,
                        child: Text(
                          option.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (id) => setState(() => _relatedSourceId = id),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// One of the Standalone / Same as / Provided by buttons.
class _ChoiceButton extends StatelessWidget {
  const _ChoiceButton({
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
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(color: selected ? palette.focus : palette.borderStrong),
    );
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? palette.accentTint : palette.surface,
        shape: shape,
        child: InkWell(
          onTap: onTap,
          customBorder: shape,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: selected ? palette.accent : palette.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
