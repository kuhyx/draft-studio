import 'dart:async';

import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/status.dart';
import 'package:flutter/services.dart';

/// Marks the shown text as fit to send, or takes that back.
Future<void> toggleApproval(Editor editor) => editor.run(
  () => editor.session.setApproved(approved: !editor.session.isApproved),
);

/// Saves the approved text as PDF. An edit still waiting to be saved drops the
/// approval first, and then nothing comes out.
Future<void> downloadPdf(Editor editor) {
  final session = editor.session;
  final studio = editor.studio;
  return editor.run(
    () => session.work(DraftJob.load, (api, id) async {
      if (!session.isApproved) return null;
      if (studio.printPdf case final print?) {
        await print(id);
        return null;
      }
      final file = await api.export(id);
      studio.browser.download(file.name, 'application/pdf', file.bytes);
      studio.browser.mark('pdf', file.name);
      return null;
    }),
  );
}

/// Puts the saved, still approved text on the clipboard as WhatsApp text. The
/// server's text, not the field's: only what the approval covers may leave.
/// Answers whether it got there.
Future<bool> copyWhatsapp(Editor editor) async {
  var copied = false;
  final session = editor.session;
  await editor.run(
    () => session.work(DraftJob.load, (api, id) async {
      if (!session.isApproved) return null;
      final saved = await api.get(id);
      if (!saved.approved) {
        await session.sync();
        return null;
      }
      try {
        await Clipboard.setData(
          ClipboardData(text: toWhatsapp(saved.body.text)),
        );
      } on PlatformException {
        return DraftNotice.failed;
      }
      copied = true;
      return null;
    }),
  );
  return copied;
}

/// Puts the mail in Gmail's drafts.
Future<void> saveToGmail(Editor editor) async {
  final session = editor.session;
  var done = false;
  await editor.run(() async {
    final notice = await session.toGmail();
    if (notice != DraftNotice.inGmail) return notice;
    await session.sync();
    done = true;
    return notice;
  });
  if (!done) return;
  if (session.server?.json case {'meta': {'gmailDraftId': final String id}}) {
    editor.studio.browser.mark('gmail', id);
  }
  editor.status.value = PageStatus.done;
}
