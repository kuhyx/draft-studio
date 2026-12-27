/// Writes with a model on the phone, when the PC is unreachable.
library;

import 'dart:convert';

import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/phone_prompts.dart';
import 'package:phone_claude/phone_claude.dart';

export 'package:draft_studio/src/phone_prompts.dart';

/// An answer of the phone: the fields its schema asked for.
typedef PhoneReply = ({String job, AnsweredBy by, Json data});

/// Asks Claude Code on the phone, then the small model there.
class PhoneWriter {
  /// Creates it; [phone] is the plugin unless a test brings its own.
  const new({this.phone, this.prompts = const PhonePrompts()});

  /// The phone, or null for [PhoneClaude.instance].
  final PhoneClaude? phone;

  /// What the model is told.
  final PhonePrompts prompts;

  /// Sends [call] under [id]; the same id joins a run. Throws a
  /// [PhoneClaudeException] when the phone cannot answer, a [FormatException]
  /// on an answer of another shape.
  Future<PhoneReply> run(PhoneCall call, {required String id}) async {
    final answer = await _ask(id, call);
    final data = answer.data ?? jsonDecode(_bare(answer.text));
    if (data is! Map) throw const FormatException('not an object');
    final fields = data.cast<String, Object?>();
    for (final name in call.schema['required']! as List) {
      if (!fields.containsKey(name)) {
        throw FormatException('no $name');
      }
    }
    return (job: id, by: answer.by, data: fields);
  }

  /// Without a short form the call is too much for the small model, so only
  /// Claude may take it: the model would get all of it.
  Future<PhoneAnswer> _ask(String job, PhoneCall call) async {
    final short = call.local != null;
    try {
      return await (phone ?? PhoneClaude.instance).ask(
        PhoneAsk(
          id: job,
          system: call.system,
          prompt: call.prompt,
          schema: call.schema,
          local: call.local,
          engine: short ? PhoneEngine.auto : PhoneEngine.claude,
        ),
      );
    } on PhoneClaudeException catch (error) {
      const told = {
        'not_installed',
        'not_logged_in',
        'not_set_up',
        'busy_update',
      };
      if (short || told.contains(error.code)) rethrow;
      throw const PhoneClaudeException('too_long');
    }
  }

  /// [text] without the fence that a small model likes to put around JSON.
  static String _bare(String text) {
    final from = text.indexOf('{');
    final to = text.lastIndexOf('}');
    return from < 0 || to < from ? text : text.substring(from, to + 1);
  }
}
