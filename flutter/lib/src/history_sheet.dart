/// The earlier texts of a draft.
library;

import 'package:design_system/design_system.dart';
import 'package:draft_studio/src/draft_session.dart';
import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:material_ui/material_ui.dart';

/// Lets the owner bring an earlier text of [session] back.
Future<DraftNotice?> pickVersion(
  BuildContext context,
  DraftSession session,
) async {
  var versions = const <Version>[];
  final notice = await session.work(DraftJob.load, (api, id) async {
    versions = await api.versions(id);
    return null;
  });
  if (notice != null || !context.mounted) return notice;
  final picked = await showModalBottomSheet<Version>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => HistorySheet([
      for (final version in versions.reversed)
        if (version.body.text != session.body.text) version,
    ]),
  );
  if (picked == null) return null;
  session.restore(picked.body);
  return DraftNotice.restored;
}

/// Shows [versions], newest first; closes with the one he wants back.
class HistorySheet extends StatelessWidget {
  /// Creates the sheet.
  const new(this.versions, {super.key});

  /// What to choose from.
  final List<Version> versions;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: FractionallySizedBox(
      heightFactor: 0.8,
      child: versions.isEmpty
          ? const EmptyState(
              icon: Icons.history,
              title: 'No earlier texts',
              message: 'Each save keeps the text it replaces.',
            )
          : ListView.separated(
              padding: const EdgeInsets.all(AppSpacing.md),
              itemCount: versions.length,
              separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
              itemBuilder: (_, index) => _VersionCard(versions[index]),
            ),
    ),
  );
}

/// The day and the time of [at], in short.
String momentOf(BuildContext context, DateTime at) {
  final words = MaterialLocalizations.of(context);
  final time = words.formatTimeOfDay(
    TimeOfDay.fromDateTime(at),
    alwaysUse24HourFormat: true,
  );
  return '${words.formatShortDate(at)}, $time';
}

class _VersionCard extends StatefulWidget {
  const new(this.version);

  final Version version;

  @override
  State<_VersionCard> createState() => _VersionCardState();
}

class _VersionCardState extends State<_VersionCard> {
  var _isWhole = false;

  @override
  Widget build(BuildContext context) => AppCard(
    onTap: () => setState(() => _isWhole = !_isWhole),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                momentOf(context, widget.version.at),
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            IconButton(
              tooltip: 'Bring this text back',
              onPressed: () => Navigator.of(context).pop(widget.version),
              icon: const Icon(Icons.restore),
            ),
          ],
        ),
        Text(
          widget.version.body.text,
          maxLines: _isWhole ? null : 3,
          overflow: _isWhole ? null : TextOverflow.ellipsis,
        ),
      ],
    ),
  );
}
