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
import 'package:draft_studio/src/edits.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:draft_studio/src/proposal_card.dart';
import 'package:material_ui/material_ui.dart';

/// Shows [session] and keeps it in touch with the server behind [link].
class DraftEditor extends StatefulWidget {
  /// Creates the editor.
  const new({required this.session, required this.link, super.key});

  /// The open draft.
  final DraftSession session;

  /// The way to the server.
  final DraftLink link;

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
  Timer? _clock;
  LinkState? _link;

  /// What the owner writes to Claude now, if anything.
  DraftJob? _asking;

  /// The proposal he wants other words for.
  int? _revised;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(
      onShow: _watch,
      onHide: () => _clock?.cancel(),
    );
    _watch();
  }

  @override
  void dispose() {
    _clock?.cancel();
    _life.dispose();
    _text.dispose();
    _focus.dispose();
    _words.dispose();
    super.dispose();
  }

  void _watch() {
    _clock?.cancel();
    _clock = Timer.periodic(DraftEditor.every, (_) => unawaited(_refresh()));
    unawaited(_refresh());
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

  void _signIn() {
    final navigator = Navigator.of(context);
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Draft Studio')),
          body: widget.link.signInPage(
            onOpen: () {
              navigator.pop();
              unawaited(_refresh());
            },
          ),
        ),
      ),
    );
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
    return words.isEmpty ? 'The new words' : words.replaceAll('\n', ' ');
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
    final notice = job == DraftJob.ask
        ? await _session.ask(words, selection: scope)
        : await _session.rewrite(words, selection: scope);
    if (!mounted) return;
    if (notice == null) return _showNews(job);
    _say(notice);
    // He does not have to write it twice.
    if (notice.isError && _asking == null) {
      _open(job, revised: revised, words: words);
    }
  }

  /// Leads to what came from Claude, but never away from his typing.
  void _showNews(DraftJob job) {
    if (_focus.hasFocus) {
      showToast(context, 'Claude answered. Look below your text.');
      return;
    }
    final key = job == DraftJob.ask ? _answersKey : _changesKey;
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

  void _say(DraftNotice notice) =>
      (notice.isError ? showError : showToast)(context, notice.text);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_session, _text]),
    builder: (context, _) => SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kProseMaxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _tools(),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: AppSpacing.md,
                    children: _content(),
                  ),
                ),
              ),
              if (_session.jobs.isNotEmpty)
                const LinearProgressIndicator(semanticsLabel: 'Working'),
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

  Widget _tools() {
    final isApproved = _session.isApproved;
    final jobs = _session.jobs;
    return Row(
      children: [
        StatusButton(
          status: _session.status,
          onPressed: () => unawaited(_refresh()),
        ),
        const Spacer(),
        IconButton(
          tooltip: 'Undo',
          onPressed: _session.canUndo ? _session.undo : null,
          icon: const Icon(Icons.undo),
        ),
        IconButton(
          tooltip: 'Redo',
          onPressed: _session.canRedo ? _session.redo : null,
          icon: const Icon(Icons.redo),
        ),
        IconButton(
          tooltip: isApproved ? 'Take the approval back' : 'Approve this text',
          isSelected: isApproved,
          onPressed: jobs.contains(DraftJob.approve)
              ? null
              : () =>
                    unawaited(_do(_session.setApproved(approved: !isApproved))),
          icon: const Icon(Icons.check_circle_outline),
          selectedIcon: const Icon(Icons.check_circle),
        ),
        if (_session.seed.isMail)
          IconButton(
            tooltip: 'Put it in your Gmail drafts',
            onPressed: jobs.contains(DraftJob.gmail)
                ? null
                : () => unawaited(_do(_session.toGmail())),
            icon: const Icon(Icons.outgoing_mail),
          ),
      ],
    );
  }

  List<Widget> _content() => [
    if (_link == LinkState.signIn)
      AppBanner(
        'Sign in to save this on your PC and to ask Claude.',
        tone: AppPillTone.warning,
        icon: Icons.lock_outline,
        action: IconButton(
          tooltip: 'Sign in',
          onPressed: _signIn,
          icon: const Icon(Icons.login),
        ),
      ),
    if (_link == LinkState.notConfigured)
      const AppBanner(
        'This version of the app cannot reach your PC. '
        'Your text stays on this device.',
        tone: AppPillTone.warning,
        icon: Icons.cloud_off,
      ),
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
    if (_session.proposals.isNotEmpty)
      _Section(
        key: _changesKey,
        title: "Claude's changes",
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
        title: "Claude's answers",
        children: [for (final ask in _session.asks.reversed) AnswerCard(ask)],
      ),
  ];
}

class _Section extends StatelessWidget {
  const new({required this.title, required this.children, super.key});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: AppSpacing.sm,
    children: [SectionHeader(title), ...children],
  );
}
