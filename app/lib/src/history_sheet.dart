import 'package:design_system/design_system.dart';
import 'package:draft_studio/drawings.dart';
import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/held_parts.dart';
import 'package:material_ui/material_ui.dart';

/// Shows the saved versions of the draft in [editor]; one can be put back.
Future<void> showHistory(BuildContext context, Editor editor) async {
  var entries = const <HistoryEntry>[];
  final notice = await editor.run(
    () => editor.session.work(DraftJob.load, (api, id) async {
      entries = await api.history(id);
      return null;
    }),
  );
  if (notice != null || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (_) => _History(editor, [
      for (final entry in entries.reversed)
        if (_isSaved(entry) || entry.question.isNotEmpty) entry,
    ]),
  );
}

bool _isSaved(HistoryEntry entry) => entry.number != null && entry.body != null;

class _History extends StatefulWidget {
  const new(this.editor, this.entries);

  final Editor editor;
  final List<HistoryEntry> entries;

  @override
  State<_History> createState() => _HistoryState();
}

class _HistoryState extends State<_History> {
  bool _restoring = false;

  Future<void> _restore(int number) async {
    setState(() => _restoring = true);
    final notice = await widget.editor.run(
      () => widget.editor.session.restoreVersion(number),
    );
    if (!mounted) return;
    if (notice == null) return Navigator.of(context).pop();
    setState(() => _restoring = false);
  }

  static String _time(DateTime at) => [
    at.hour,
    at.minute,
    at.second,
  ].map((part) => '$part'.padLeft(2, '0')).join(':');

  Widget _row(BuildContext context, HistoryEntry entry) {
    final muted = TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    final saved = _isSaved(entry);
    final words = saved
        ? entry.body!.text.substring(0, entry.body!.text.length.clamp(0, 160))
        : '${entry.question} - ${entry.answer}';
    return Row(
      spacing: AppSpacing.md,
      children: [
        Text(_time(entry.at), style: heldMono),
        if (!saved) const LineIcon('ask', size: 20),
        Expanded(
          child: Text(
            words.replaceAll('\n', ' '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: muted,
            textDirection: directionOf(words),
          ),
        ),
        if (saved)
          LineButton(
            key: Key('restore-${entry.number}'),
            icon: 'history',
            label: 'restore',
            onPressed: _restoring ? null : () => _restore(entry.number!),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    contentPadding: const EdgeInsets.all(AppSpacing.md),
    content: SizedBox(
      width: 960,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: LineButton(
                icon: 'x',
                label: 'close',
                autofocus: true,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: widget.entries.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                // A context of the row, so its colours follow a theme change.
                itemBuilder: (_, index) => Builder(
                  builder: (context) => _row(context, widget.entries[index]),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
