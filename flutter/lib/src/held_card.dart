/// What an answer of Claude waits for, with the buttons that let it go on.
library;

import 'package:design_system/design_system.dart';
import 'package:draft_studio/src/held.dart';
import 'package:draft_studio/src/held_answers.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:draft_studio/src/picture_strip.dart';
import 'package:material_ui/material_ui.dart';

/// Hears of each thing that the owner starts.
typedef OnHeldWork = ValueChanged<Future<DraftNotice?>>;

/// Shows one [answer] that waits.
class HeldCard extends StatelessWidget {
  /// Creates the card.
  const new({
    required this.answers,
    required this.answer,
    required this.text,
    required this.onWork,
    super.key,
  });

  /// Takes the decisions.
  final HeldAnswers answers;

  /// What waits.
  final HeldAnswer answer;

  /// The text of the draft, to say what the answer is about.
  final String text;

  /// Hears of each decision.
  final OnHeldWork onWork;

  String get _about => switch (answer.span) {
    (final from, final to) when from < to && to <= text.length =>
      'About: ${text.substring(from, to).replaceAll('\n', ' ')}',
    _ => 'About the whole text',
  };

  @override
  Widget build(BuildContext context) {
    final isRunning = answers.isRunning(answer.id);
    final retry = IconButton(
      tooltip: 'Try again',
      onPressed: isRunning ? null : () => onWork(answers.retry(answer)),
      icon: const Icon(Icons.refresh),
    );
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacing.md,
        children: [
          Text(
            _about,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final request in answer.requests)
            _Request(
              key: ValueKey(request.id),
              answers: answers,
              request: request,
              onWork: onWork,
            ),
          for (final origin in answer.logins)
            _Line(
              answers.isLoggingIn(answer, origin)
                  ? 'Log in to ${Uri.parse(origin).host} in the window on '
                        'your PC.'
                  : 'Claude needs you logged in to ${Uri.parse(origin).host}.',
              actions: [
                IconButton(
                  tooltip: 'Open the login window on your PC',
                  onPressed: isRunning || answers.isLoggingIn(answer, origin)
                      ? null
                      : () => onWork(answers.login(answer, origin)),
                  icon: const Icon(Icons.login),
                ),
                retry,
              ],
            ),
          if (answer.isBusy)
            _Line('Another screenshot runs on your PC.', actions: [retry]),
          if (answer.failed.isNotEmpty)
            _Line(
              'No screenshot could be taken: ${answer.failed.join(', ')}.',
              actions: [
                IconButton(
                  tooltip: 'Do without this answer',
                  onPressed: isRunning
                      ? null
                      : () => onWork(answers.dismiss(answer)),
                  icon: const Icon(Icons.close),
                ),
                retry,
              ],
            ),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const new(this.words, {required this.actions});

  final String words;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(words)),
      ...actions,
    ],
  );
}

class _Request extends StatefulWidget {
  const new({
    required this.answers,
    required this.request,
    required this.onWork,
    super.key,
  });

  final HeldAnswers answers;
  final HeldRequest request;
  final OnHeldWork onWork;

  @override
  State<_Request> createState() => _RequestState();
}

class _RequestState extends State<_Request> {
  /// What the owner decided about each write; nothing goes before he did.
  late final List<bool?> _picks = List.filled(
    widget.request.writes.length,
    null,
  );

  void _send(List<bool> picks) =>
      widget.onWork(widget.answers.decide(widget.request, picks));

  VoidCallback? _rest({required bool isAllowed}) =>
      _isLocked || !_picks.contains(null)
      ? null
      : () => setState(() {
          for (final (index, pick) in _picks.indexed) {
            _picks[index] = pick ?? isAllowed;
          }
        });

  bool get _isLocked => widget.answers.isRunning(widget.request.id);

  @override
  Widget build(BuildContext context) {
    final _Request(:answers, :request) = widget;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.sm,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppSpacing.md,
          children: [
            PictureThumb(answers.shot(request)),
            Expanded(
              child: Text(
                request.writes.isEmpty
                    ? '${request.why} ${request.detail}'
                    : request.why,
              ),
            ),
          ],
        ),
        if (request.writes.isEmpty)
          _Buttons([
            TextButton(
              onPressed: _isLocked ? null : () => _send([false]),
              child: const Text('Deny'),
            ),
            FilledButton(
              onPressed: _isLocked ? null : () => _send([true]),
              child: const Text('Allow'),
            ),
          ])
        else ...[
          for (final (index, write) in request.writes.indexed) ...[
            Text(
              '${write.method} ${write.url}'
              '${write.isPreflight ? ' (the page asks first if it may)' : ''}',
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: SegmentedButton<bool>(
                emptySelectionAllowed: true,
                segments: const [
                  ButtonSegment(value: false, label: Text('Deny')),
                  ButtonSegment(value: true, label: Text('Allow')),
                ],
                selected: {?_picks[index]},
                onSelectionChanged: _isLocked
                    ? null
                    : (now) => setState(() => _picks[index] = now.firstOrNull),
              ),
            ),
          ],
          _Buttons([
            TextButton(
              onPressed: _rest(isAllowed: false),
              child: const Text('Deny the rest'),
            ),
            TextButton(
              onPressed: _rest(isAllowed: true),
              child: const Text('Allow the rest'),
            ),
            FilledButton(
              onPressed: _isLocked || _picks.contains(null)
                  ? null
                  : () => _send([..._picks.nonNulls]),
              child: const Text('Send'),
            ),
          ]),
        ],
      ],
    );
  }
}

class _Buttons extends StatelessWidget {
  const new(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.end,
    spacing: AppSpacing.sm,
    runSpacing: AppSpacing.sm,
    children: children,
  );
}
