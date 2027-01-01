/// The editor of one draft.
library;

import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:draft_studio/src/ask_bar.dart';
import 'package:draft_studio/src/draft_api.dart';
import 'package:draft_studio/src/draft_link.dart';
import 'package:draft_studio/src/draft_parts.dart';
import 'package:draft_studio/src/draft_session.dart';
import 'package:draft_studio/src/draft_text_controller.dart';
import 'package:draft_studio/src/editor_tools.dart';
import 'package:draft_studio/src/edits.dart';
import 'package:draft_studio/src/exports.dart';
import 'package:draft_studio/src/held_card.dart';
import 'package:draft_studio/src/history_sheet.dart';
import 'package:draft_studio/src/link_card.dart';
import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:draft_studio/src/picture_refs.dart';
import 'package:draft_studio/src/picture_strip.dart';
import 'package:draft_studio/src/proposal_card.dart';
import 'package:draft_studio/src/start_forms.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phone_claude/phone_claude.dart' show AnsweredByLabel;

/// Shows [session] and keeps it in touch with the server behind [link].
class DraftEditor extends StatefulWidget {
  /// Creates the editor.
  const new({
    required this.session,
    required this.link,
    this.leading,
    super.key,
  });

  /// The open draft.
  final DraftSession session;

  /// The way to the server.
  final DraftLink link;

  /// Stands first in the tools.
  final Widget? leading;

  /// How often to look for news while the app is on the screen.
  static const every = Duration(seconds: 15);

  @override
  State<DraftEditor> createState() => _DraftEditorState();
}

class _DraftEditorState extends State<DraftEditor> {
  late final DraftSession _session = widget.session;
  final _focus = FocusNode();
  late final _text = DraftTextController(_session, _focus);
  final _words = TextEditingController();
  late final AppLifecycleListener _life;
  final GlobalKey _changesKey = GlobalKey();
  final GlobalKey _answersKey = GlobalKey();
  final GlobalKey _heldKey = GlobalKey();
  Timer? _clock;
  LinkState? _link;

  /// What the owner writes to Claude now, if anything.
  DraftJob? _asking;

  /// The proposal he wants other words for.
  int? _revised;

  @override
  void initState() {
    super.initState();
    _session.held.onNews = _say;
    _life = AppLifecycleListener(
      onShow: _watch,
      onHide: () => _clock?.cancel(),
    );
    _watch();
    unawaited(_resume());
  }

  /// What the phone was asked when the draft was last left.
  Future<void> _resume() async {
    final notices = await _session.resume();
    if (mounted) notices.forEach(_say);
  }

  @override
  void dispose() {
    _session.held.onNews = null;
    _clock?.cancel();
    _life.dispose();
    _text.dispose();
    _focus.dispose();
    _words.dispose();
    super.dispose();
  }

  late Future<void> _first;

  void _watch() {
    _clock?.cancel();
    _clock = Timer.periodic(DraftEditor.every, (_) => unawaited(_refresh()));
    _first = _refresh();
  }

  /// Before the first look at the link a request would skip the PC.
  Future<T> _linked<T>(Future<T> Function() request) async {
    if (_link == null) await _first;
    return await request();
  }

  /// Whether a brief or the answers wait for the first look at the link.
  bool _sending = false;

  /// Sends a start once, however often the button is tapped meanwhile.
  Future<void> _start(Future<DraftNotice?> Function() request) async {
    if (_sending) return;
    setState(() => _sending = true);
    try {
      await _do(_linked(request));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Fetches what is new. Without an answer from the server it looks first
  /// whether the owner is still signed in.
  Future<void> _refresh() async {
    final isLost =
        _link != LinkState.open || _session.status == DraftStatus.offline;
    if (!isLost) {
      await _session.sync();
      return;
    }
    final link = await widget.link.check();
    if (!mounted) return;
    setState(() => _link = link);
    if (link != LinkState.open) return;
    await _session.connect(DraftApi(widget.link.client));
  }

  /// What the owner's words to Claude are about; null for the whole text.
  Range? get _scope {
    for (final proposal in _session.proposals) {
      if (proposal.id == _revised) return proposal.span;
    }
    return _text.selected;
  }

  String? get _about {
    final scope = _scope;
    if (scope == null) return null;
    final words = _session.body.text.substring(scope.$1, scope.$2).trim();
    return words.isEmpty ? 'Insertion' : words.replaceAll('\n', ' ');
  }

  void _open(DraftJob job, {int? revised, String words = ''}) => setState(() {
    _asking = job;
    _revised = revised;
    _words.text = words;
  });

  Future<void> _send() async {
    final job = _asking!;
    final words = _words.text.trim();
    if (words.isEmpty && job == DraftJob.ask) return;
    final (scope, revised) = (_scope, _revised);
    setState(() => _asking = null);
    final notice = await _linked(
      () => job == DraftJob.ask
          ? _session.ask(words, selection: scope)
          : _session.rewrite(words, selection: scope),
    );
    if (!mounted) return;
    if (notice != null) _say(notice);
    if (notice == null || notice == DraftNotice.shotMissing) {
      return _showNews(job == DraftJob.ask ? _answersKey : _changesKey);
    }
    if (notice == DraftNotice.held) {
      await _session.held.settled;
      return _lead(_heldKey);
    }
    // He does not have to write it twice.
    if (notice.isError && _asking == null) {
      _open(job, revised: revised, words: words);
    }
  }

  /// Leads to what came from Claude, but never away from his typing.
  void _showNews(GlobalKey key) {
    if (_focus.hasFocus) {
      showMark(
        context,
        const Row(
          spacing: AppSpacing.sm,
          children: [Icon(Icons.arrow_downward), Text('Answered')],
        ),
      );
      return;
    }
    _lead(key);
  }

  void _lead(GlobalKey key) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (key.currentContext case final news?) {
        Scrollable.ensureVisible(news, duration: AppDuration.slow);
      }
    });
  }

  Future<void> _do(Future<DraftNotice?> work) async {
    final notice = await work;
    if (notice != null && mounted) _say(notice);
  }

  void _say(DraftNotice notice) => showMark(
    context,
    Row(
      spacing: AppSpacing.sm,
      children: [
        Icon(notice.icon),
        Flexible(child: Text(notice.text)),
      ],
    ),
    error: notice.isError,
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_session, _session.held, _text]),
    builder: (context, _) => SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kProseMaxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: AppSpacing.md,
                    children: [
                      if (LinkCard.isNeeded(_link))
                        LinkCard(
                          state: _link,
                          link: widget.link,
                          onOpen: () => unawaited(_refresh()),
                        ),
                      ..._content(),
                    ],
                  ),
                ),
              ),
              if (_session.jobs.isNotEmpty)
                const AppProgress(semanticsLabel: 'Working'),
              // Under the text, not over it: no bar on top of the page.
              _tools(),
              if (_session.phase == DraftPhase.written)
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  child: AskBar(
                    asking: _asking,
                    about: _about,
                    words: _words,
                    onOpen: _open,
                    onSend: () => unawaited(_send()),
                    onClose: () => setState(() => _asking = null),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _tools() => EditorTools(
    leading: widget.leading,
    session: _session,
    onRefresh: () => unawaited(_refresh()),
    onDone: _do,
    more: [
      if (_session.phase == DraftPhase.written) ...[
        MenuLine(
          Icons.add_photo_alternate_outlined,
          'Picture',
          () => unawaited(_do(pickPicture(_session, caret: () => _text.caret))),
        ),
        MenuLine(
          Icons.history,
          'History',
          () => unawaited(_do(pickVersion(context, _session))),
        ),
        MenuLine(
          Icons.content_copy,
          'WhatsApp',
          () => unawaited(_do(copyForWhatsapp(_session))),
        ),
        MenuLine(
          Icons.picture_as_pdf_outlined,
          'PDF',
          () => unawaited(_do(sharePdf(_session))),
        ),
      ],
      if (_session.phase != DraftPhase.unknown)
        MenuLine(Icons.language, 'Language', () => unawaited(_askLang())),
    ],
  );

  List<Widget> _content() {
    final isBusy = _sending || _session.jobs.contains(DraftJob.brief);
    return switch (_session.phase) {
      DraftPhase.unknown => [_waiting()],
      DraftPhase.brief => [
        ..._held(),
        BriefForm(
          brief: _session.brief,
          isBusy: isBusy,
          onSend: (words) => unawaited(_start(() => _session.sendBrief(words))),
        ),
      ],
      DraftPhase.intake => [
        ..._held(),
        IntakeForm(
          questions: _session.intake,
          isBusy: isBusy,
          onSend: (answers) =>
              unawaited(_start(() => _session.sendAnswers(answers))),
        ),
      ],
      DraftPhase.written => _written(),
    };
  }

  List<Widget> _held() => [
    if (_session.held.list.isNotEmpty)
      _Section(
        key: _heldKey,
        title: 'Waiting',
        icon: Icons.pan_tool_outlined,
        children: [
          for (final answer in _session.held.list)
            HeldCard(
              key: ValueKey(answer.id),
              answers: _session.held,
              answer: answer,
              text: _session.body.text,
              onWork: _do,
            ),
        ],
      ),
  ];

  /// A draft of the list that this device never held.
  Widget _waiting() => switch (_session.status) {
    DraftStatus.offline => const EmptyState(
      icon: Icons.cloud_off,
      title: 'Offline',
      message: '',
    ),
    DraftStatus.refused => const EmptyState(
      icon: Icons.delete_outline,
      title: 'Gone',
      message: '',
    ),
    _ => const Center(child: AppProgress(semanticsLabel: 'Fetching the draft')),
  };

  Future<void> _askLang() async {
    final lang = await askLine(
      context,
      title: 'Language',
      value: _session.lang,
      hint: 'pl',
    );
    if (lang != null && mounted) _session.setLang(lang);
  }

  List<Widget> _written() => [
    if (_session.startedBy case final by?)
      AnsweredByLabel(by, languageCode: 'en'),
    if (_session.seed.isMail) ...[
      LineField(
        label: 'To',
        value: _session.to,
        onChanged: _session.setTo,
        keyboard: TextInputType.emailAddress,
      ),
      LineField(
        label: 'Subject',
        value: _session.subject,
        onChanged: _session.setSubject,
      ),
    ],
    // The field's own undo knows nothing of Claude's changes.
    Actions(
      actions: {
        UndoTextIntent: CallbackAction<UndoTextIntent>(
          onInvoke: (_) => _session.undo(),
        ),
        RedoTextIntent: CallbackAction<RedoTextIntent>(
          onInvoke: (_) => _session.redo(),
        ),
      },
      child: TextField(
        controller: _text,
        focusNode: _focus,
        onChanged: _session.type,
        minLines: 6,
        maxLines: null,
        keyboardType: TextInputType.multiline,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(labelText: 'Text'),
      ),
    ),
    if (picturesIn(_session.body.text).isNotEmpty)
      PictureStrip(session: _session, text: _session.body.text),
    ..._held(),
    if (_session.proposals.isNotEmpty)
      _Section(
        key: _changesKey,
        title: 'Changes',
        icon: Icons.auto_fix_high,
        children: [
          for (final proposal in _session.proposals)
            ProposalCard(
              key: ValueKey((proposal.id, proposal.rev)),
              session: _session,
              proposal: proposal,
              onChange: () => _open(DraftJob.rewrite, revised: proposal.id),
            ),
        ],
      ),
    if (_session.asks.isNotEmpty)
      _Section(
        key: _answersKey,
        title: 'Answers',
        icon: Icons.question_answer_outlined,
        children: [for (final ask in _session.asks.reversed) AnswerCard(ask)],
      ),
  ];
}

class _Section extends StatelessWidget {
  const new({
    required this.title,
    required this.icon,
    required this.children,
    super.key,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: AppSpacing.sm,
    children: [
      Row(
        spacing: AppSpacing.xs,
        children: [
          Icon(icon),
          Flexible(child: SectionHeader(title)),
        ],
      ),
      ...children,
    ],
  );
}
