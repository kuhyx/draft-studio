/// The mail a Gmail draft is written from, and what both ways to Gmail share.
library;

import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';

/// The Gmail draft could not be written.
class GmailError extends RuntimeError {
  /// Gmail failed because of [message].
  const new([super.message]);
}

/// The draft cannot become a mail, for example its images are too big.
class MailError extends ValueError {
  /// Refuses with the API error [code].
  const new(this.code) : super(code);

  /// The API error code.
  final String code;
}

/// One mail as the connector's `create_draft` takes it.
class Mail {
  /// A mail to write.
  const new({
    required this.to,
    required this.subject,
    required this.text,
    required this.html,
    this.attachments = const [],
  });

  /// The receivers.
  final List<String> to;

  /// The subject line.
  final String subject;

  /// The plain body.
  final String text;

  /// The HTML body; `<img src="cid:attN">` points at `attachments[N]`.
  final String html;

  /// Inline images whose `content` is a file reference
  /// (`sha256:<hex>:<absolute path>`).
  final List<Json> attachments;

  /// The `create_draft` fields without the empty ones.
  Json payload() => {
    if (to.isNotEmpty) 'to': to,
    if (subject.isNotEmpty) 'subject': subject,
    if (text.isNotEmpty) 'body': text,
    if (html.isNotEmpty) 'htmlBody': html,
    if (attachments.isNotEmpty) 'attachments': attachments,
  };
}

/// Creates or updates one Gmail draft per mail.
abstract interface class Gmail {
  /// Writes [mail] and returns `{"id", "created"}`.
  ///
  /// [gmailId] is the stored Gmail draft id ('' for none); [studioId] the
  /// draft the mail comes from, which the outbound hook checks.
  Future<Json> upsert(Mail mail, String gmailId, String studioId);
}
