/// The context the Claude tests start from.
library;

import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/json.dart';

/// A small text draft, with what a test wants changed.
Context ctx({
  String kind = 'text',
  String lang = 'en',
  String brief = 'A note',
  List<Json> intake = const [],
  String text = 'Hello world',
  String subject = '',
  (int, int)? sel,
  String instruction = '',
  String previous = '',
  List<String> assets = const [],
}) => Context(
  kind: kind,
  lang: lang,
  brief: brief,
  intake: intake,
  text: text,
  subject: subject,
  sel: sel,
  instruction: instruction,
  previous: previous,
  assets: assets,
);
