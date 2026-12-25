import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/icons.dart';
import 'package:draft_studio_app/src/status.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:draft_studio_app/src/studio_bar.dart';
import 'package:draft_studio_app/src/words.dart';
import 'package:material_ui/material_ui.dart';

/// The list of drafts: make a mail or a text, open one, move one to trash.
class ListPage extends StatefulWidget {
  /// Creates the screen.
  const new({super.key});

  @override
  State<ListPage> createState() => _ListPageState();
}

class _ListPageState extends State<ListPage> {
  final StatusLine _status = StatusLine();
  List<DraftItem> _drafts = const [];
  Words? _words;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final words = Studio.wordsOf(context);
    if (words == _words) return;
    _words = words;
    unawaited(_load());
  }

  Future<void> _load() async {
    final Studio(:api, :browser) = Studio.of(context);
    await _status.guard(() async {
      final drafts = switch (await api.list()) {
        {'drafts': final List<Object?> rows} => rows,
        final List<Object?> rows => rows,
        _ => throw const FormatException('no list of drafts'),
      };
      if (!mounted) return;
      setState(() => _drafts = [...drafts.map(DraftItem.fromJson)]);
      _status.value = PageStatus.saved;
    });
    if (mounted) browser.mark('ready', '1');
  }

  Future<void> _create({required bool isMail}) => _status.guard(() async {
    final studio = Studio.of(context);
    final made = await studio.api.create(isMail: isMail);
    if (!mounted) return;
    studio.browser.mark('ready', null);
    studio.go(made.id);
  });

  Future<void> _trash(DraftItem draft) => _status.guard(() async {
    await Studio.of(context).api.delete(draft.id);
    if (mounted) await _load();
  });

  void _open(DraftItem draft) => Studio.of(context)
    ..browser.mark('ready', null)
    ..go(draft.id);

  @override
  void dispose() {
    _status.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width <= 760;
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StudioBar(
            status: _status,
            tools: [
              LineButton(
                icon: 'mailPlus',
                label: 'newMail',
                look: LineButtonLook.primary,
                onPressed: () => unawaited(_create(isMail: true)),
              ),
              LineButton(
                icon: 'textPlus',
                label: 'newText',
                look: LineButtonLook.primary,
                onPressed: () => unawaited(_create(isMail: false)),
              ),
            ],
          ),
          Expanded(
            child: ListView.separated(
              padding: EdgeInsets.symmetric(
                vertical: narrow ? AppSpacing.sm : AppSpacing.lg,
              ),
              itemCount: _drafts.length,
              separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
              itemBuilder: (context, at) => Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 896),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: narrow ? AppSpacing.sm : AppSpacing.lg,
                    ),
                    child: DraftRow(
                      _drafts[at],
                      showTime: !narrow,
                      onOpen: () => _open(_drafts[at]),
                      onTrash: () => unawaited(_trash(_drafts[at])),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One draft in the list.
class DraftRow extends StatelessWidget {
  /// Shows [draft].
  const new(
    this.draft, {
    required this.showTime,
    required this.onOpen,
    required this.onTrash,
    super.key,
  });

  /// The draft.
  final DraftItem draft;

  /// Whether there is room for the time of the last change.
  final bool showTime;

  /// Opens it.
  final VoidCallback onOpen;

  /// Moves it to the trash.
  final VoidCallback onTrash;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final words = Studio.wordsOf(context);
    final title = draft.title;
    final format = MaterialLocalizations.of(context);
    final time = draft.updated.toLocal();
    return AppCard(
      onTap: onOpen,
      padding: const EdgeInsets.fromLTRB(24, 12, 8, 12),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              identifier: 'open-${draft.id}',
              label: words.label('open'),
              value: title,
              excludeSemantics: true,
              child: Row(
                spacing: AppSpacing.md,
                children: [
                  LineIcon(
                    draft.isMail ? 'mail' : 'text',
                    size: 24,
                    color: colors.onSurface,
                  ),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (showTime)
            Text(
              '${format.formatCompactDate(time)}, '
              '${format.formatTimeOfDay(TimeOfDay.fromDateTime(time))}',
              style: theme.textTheme.bodySmall!.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          const SizedBox(width: AppSpacing.sm),
          LineButton(icon: 'trash', label: 'delete', onPressed: onTrash),
        ],
      ),
    );
  }
}
