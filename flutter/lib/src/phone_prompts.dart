/// What a model on the phone is told: the words of the server's prompt source,
/// generated into `phone/`.
library;

import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/phone/keepimg.dart';
import 'package:draft_studio/src/phone/links.dart';
import 'package:draft_studio/src/phone/phoneprompts.dart';
import 'package:draft_studio/src/phone/promptbase.dart';
import 'package:draft_studio/src/picture_refs.dart';
import 'package:flutter/foundation.dart';
import 'package:phone_claude/phone_claude.dart' show PhoneLocal;

export 'package:draft_studio/src/phone/promptbase.dart'
    show Context, maxIntakeRounds;

/// One question for the phone.
@immutable
class PhoneCall {
  /// Creates it.
  const new({
    required this.system,
    required this.prompt,
    required this.schema,
    this.local,
  });

  /// The rules.
  final String system;

  /// The task and the context.
  final String prompt;

  /// The shape of the answer.
  final Json schema;

  /// The same, shorter, for the small model; null when it is too much for it.
  final PhoneLocal? local;
}

/// The four things that a phone can be asked.
class PhonePrompts {
  /// Creates them.
  const new();

  PhoneCall _call(String task, Context context, Json schema) => PhoneCall(
    system: phoneSystem,
    prompt: phonePrompt(task, context),
    schema: schema,
    local: localFits(context)
        ? PhoneLocal(system: localSystem, prompt: localPrompt(task, context))
        : null,
  );

  /// A question about the span: `answer`.
  PhoneCall ask(Context context) => _call(askTask, context, askSchema);

  /// Other words for the span: `replacement`.
  PhoneCall rewrite(Context context) =>
      _call(rewriteTask(context), context, phoneRewriteSchema);

  /// What must be answered first: `lang` and `questions`.
  PhoneCall intake(Context context) => _call(intakeTask, context, intakeSchema);

  /// The first text: `text` and `subject`.
  PhoneCall draft(Context context) =>
      _call(draftTask, context, phoneDraftSchema);

  /// [answer] as the server would keep it: the pictures of the [baselines] that
  /// the model lost are back, and links that neither the [owner]'s words nor
  /// his pictures hold are cut. Throws a [FormatException] when one stays.
  String clean(
    String answer, {
    required String owner,
    List<String> baselines = const [],
    String instruction = '',
  }) {
    var (text, lost) = restore(answer, baselines, instruction, const {});
    for (final MapEntry(:key, :value) in lost.entries) {
      text = text.replaceAll('[[[IMG:$key]]]', value);
    }
    try {
      return stripInvented(text, picturesIn(owner), kuhy: owner).$1;
    } on LinkError catch (error) {
      throw FormatException('$error');
    }
  }
}
