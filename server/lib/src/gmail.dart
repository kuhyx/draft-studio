/// Gmail draft upsert. Never sends: sending stays in Gmail, with kuhy.
///
/// The live path is [CliGmail] (`gmail_cli.dart`): a headless `claude -p`
/// limited to the connector's draft tools. [FakeGmail] is a JSON-file mailbox
/// for tests and the E2E run; it mirrors the connector: a draft with files is
/// replaced, never updated, and a file reference must name a file whose bytes
/// match its hash.
library;

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/gmail_cli.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/mail.dart';
import 'package:path/path.dart' as p;

export 'package:draft_studio_server/src/gmail_cli.dart' show CliGmail;
export 'package:draft_studio_server/src/mail.dart' show Gmail, GmailError;
export 'package:draft_studio_server/src/transcript.dart'
    show allowedTools, forbiddenTools;

final _ref = RegExp(r'^sha256:([0-9a-f]{64}):(/.+)$');

// What the connector does with a file reference: the file must exist and match
// the hash.
void _checkRef(String content) {
  final match = _ref.firstMatch(content);
  var ok = false;
  if (match != null) {
    try {
      final bytes = File(match[2]!).readAsBytesSync();
      ok = '${sha256.convert(bytes)}' == match[1];
    } on FileSystemException {
      ok = false;
    }
  }
  if (!ok) {
    final head = content.length > 80 ? content.substring(0, 80) : content;
    throw GmailError("bad file reference '$head'");
  }
}

/// A JSON-file mailbox for tests and the E2E run.
final class FakeGmail implements Gmail {
  /// Keeps the drafts in the file [path].
  new(this.path);

  /// The mailbox file.
  final String path;

  /// Mails sent: always 0, nothing here can send.
  final int sent = 0;

  /// All drafts in the fake mailbox.
  Map<String, Json> drafts() {
    final data = readJson(path) as Json? ?? {};
    return {for (final e in data.entries) e.key: e.value! as Json};
  }

  void _put(Map<String, Json> data) => writeJson(path, data);

  /// Updates in place when the id exists and the mail has no files, else makes
  /// a new draft.
  @override
  Future<Json> upsert(Mail mail, String gmailId, String studioId) async {
    for (final attachment in mail.attachments) {
      _checkRef(attachment['content']! as String);
    }
    final data = drafts();
    final keep = data.containsKey(gmailId) && mail.attachments.isEmpty;
    data.remove(gmailId);
    final id = keep ? gmailId : 'r-${tokenHex(4)}';
    data[id] = {
      'to': mail.to,
      'subject': mail.subject,
      'body': mail.text,
      'htmlBody': mail.html,
      'attachments': mail.attachments,
      'studioId': studioId,
    };
    _put(data);
    return {'id': id, 'created': !keep};
  }

  /// Simulates kuhy deleting the draft in Gmail.
  void delete(String draftId) => _put(drafts()..remove(draftId));
}

/// Picks the Gmail path from `DRAFT_STUDIO_GMAIL` (cli by default, fake for
/// tests).
Gmail makeGmail(String dataDir) =>
    switch (environment['DRAFT_STUDIO_GMAIL'] ?? 'cli') {
      'fake' => FakeGmail(p.join(dataDir, 'gmail-fake.json')),
      'cli' => CliGmail(binary: claudeBinary()),
      final mode => throw ValueError(
        "DRAFT_STUDIO_GMAIL must be cli or fake, not '$mode'",
      ),
    };
