/// The model step of the demo: the page shows the exact prompt, one tap copies
/// it, and the visitor pastes the reply of a chatbot of his own.
library;

// The server package has no public library.
// ignore_for_file: implementation_imports

import 'dart:async';

import 'package:design_system/design_system.dart';

import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/site/site_prompt.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Shows [prompt] over [context]; answers the fields of the pasted reply to
/// [call], or null when the visitor closes it.
Future<Json?> askChatbot(BuildContext context, SiteCall call, String prompt) =>
    showDialog<Json>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ChatbotDialog(call: call, prompt: prompt),
    );

/// The prompt to carry away and the field for the reply.
class ChatbotDialog extends StatefulWidget {
  /// Asks for the reply to [prompt].
  const new({required this.call, required this.prompt, super.key});

  /// What kind of answer is expected.
  final SiteCall call;

  /// The text for the chatbot.
  final String prompt;

  @override
  State<ChatbotDialog> createState() => _ChatbotDialogState();
}

class _ChatbotDialogState extends State<ChatbotDialog> {
  late final _prompt = TextEditingController(text: widget.prompt);
  final _reply = TextEditingController();
  Timer? _copied;
  bool _bad = false;

  @override
  void dispose() {
    _copied?.cancel();
    _prompt.dispose();
    _reply.dispose();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.prompt));
    if (!mounted) return;
    setState(() {
      _copied?.cancel();
      _copied = Timer(
        const Duration(milliseconds: 1500),
        () => setState(() => _copied = null),
      );
    });
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (mounted) _reply.text = data?.text ?? _reply.text;
  }

  void _apply() {
    try {
      Navigator.pop(context, parseReply(widget.call, _reply.text));
    } on FormatException {
      setState(() => _bad = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = Studio.wordsOf(context);
    Widget field(
      String label,
      TextEditingController text, {
      bool read = false,
    }) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Semantics(
        label: words.label(label),
        child: TextField(
          key: ValueKey(label),
          controller: text,
          readOnly: read,
          minLines: 4,
          maxLines: 6,
          decoration: InputDecoration(hintText: read ? null : '{ … }'),
        ),
      ),
    );
    return AlertDialog(
      contentPadding: const EdgeInsets.all(AppSpacing.md),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  LineButton(
                    icon: _copied == null ? 'text' : 'check',
                    label: 'copyPrompt',
                    look: LineButtonLook.primary,
                    onPressed: () => unawaited(_copy()),
                  ),
                  const Spacer(),
                  LineButton(
                    icon: 'x',
                    label: 'cancel',
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              field('promptText', _prompt, read: true),
              field('pasteReply', _reply),
              Row(
                children: [
                  LineButton(
                    icon: 'post',
                    label: 'pasteReply',
                    onPressed: () => unawaited(_paste()),
                  ),
                  Expanded(
                    child: _bad
                        ? Semantics(
                            liveRegion: true,
                            child: Text(
                              words.label('badReply'),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  LineButton(
                    icon: 'approve',
                    label: 'applyReply',
                    look: LineButtonLook.primary,
                    onPressed: _apply,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
