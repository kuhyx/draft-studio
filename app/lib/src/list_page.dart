import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/icons.dart';
import 'package:draft_studio_app/src/status.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:draft_studio_app/src/studio_bar.dart';
import 'package:material_ui/material_ui.dart';

typedef _Entry = ({DraftItem draft, String title});

final RegExp _strong = RegExp(
  r'([\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF])|[A-Za-z\u00C0-\u052F]',
);

/// Which way [words] read, by their first letter; null for no letter, so the
/// page's own direction holds. The browser's `dir=auto`.
TextDirection? directionOf(String words) => switch (_strong.firstMatch(words)) {
  null => null,
  final found when found[1] != null => TextDirection.rtl,
  _ => TextDirection.ltr,
};

/// The list of drafts: make a mail or a text, open one, move one to trash.
class ListPage extends StatefulWidget {
  /// Creates the screen.
  const new({super.key});

  @override
  State<ListPage> createState() => _ListPageState();
}

class _ListPageState extends State<ListPage> {
  final StatusLine _status = StatusLine();
  List<_Entry> _drafts = const [];
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Once: another language changes the words, not the drafts.
    if (_started) return;
    _started = true;
    unawaited(_start());
  }

  /// `ready` says that the words are there too, as on the old page.
  Future<void> _start() async {
    final Studio(:words, :browser) = Studio.of(context);
    await (words.loaded, _load()).wait;
    if (mounted) browser.mark('ready', '1');
  }

  Future<void> _load() => _status.guard(() async {
    final drafts = switch (await Studio.of(context).api.list()) {
      {'drafts': final List<Object?> rows} => [...rows.map(_entry)],
      _ => throw const FormatException('no list of drafts'),
    };
    if (!mounted) return;
    setState(() => _drafts = drafts);
    _status.value = PageStatus.saved;
  });

  /// A draft with nothing in it gets no name: the page shows no text of its
  /// own, so not the phone's "Empty draft" either.
  static _Entry _entry(Object? row) {
    final draft = DraftItem.fromJson(row);
    final json = row! as Map<String, Object?>;
    final named = [
      json['subject'],
      json['preview'],
      json['brief'],
    ].any((value) => value is String && value.trim().isNotEmpty);
    return (draft: draft, title: named ? draft.title : '');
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
                      _drafts[at].draft,
                      // Else a row keeps the identifier of the one trashed
                      // above it: the web semantics node is reused.
                      key: ValueKey(_drafts[at].draft.id),
                      title: _drafts[at].title,
                      showTime: !narrow,
                      onOpen: () => _open(_drafts[at].draft),
                      onTrash: () => unawaited(_trash(_drafts[at].draft)),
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
    required this.title,
    required this.showTime,
    required this.onOpen,
    required this.onTrash,
    super.key,
  });

  /// The draft.
  final DraftItem draft;

  /// Its first words; empty when it has none.
  final String title;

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
    final time = showTime
        ? Studio.of(context).browser.localTime(draft.updated)
        : null;
    // The card is one button for a screen reader; the trash lies over it, so
    // that it stays a button of its own.
    return Stack(
      alignment: AlignmentDirectional.centerEnd,
      children: [
        Semantics(
          container: true,
          button: true,
          identifier: 'open-${draft.id}',
          label: words.label('open'),
          value: title,
          hint: time,
          onTap: onOpen,
          excludeSemantics: true,
          child: AppCard(
            onTap: onOpen,
            padding: const EdgeInsetsDirectional.fromSTEB(24, 12, 64, 12),
            child: SizedBox(
              height: 48,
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
                      textDirection: directionOf(title),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                  if (time != null)
                    Text(
                      time,
                      style: theme.textTheme.bodySmall!.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.only(end: AppSpacing.sm),
          child: LineButton(icon: 'trash', label: 'delete', onPressed: onTrash),
        ),
      ],
    );
  }
}
