/// The ways out for an approved text, next to Gmail.
library;

import 'package:draft_studio/src/draft_session.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:draft_studio/src/whatsapp.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

/// Copies the approved text of [session] with the marks that WhatsApp knows.
Future<DraftNotice?> copyForWhatsapp(DraftSession session) async {
  String? text;
  final refusal = await session.work(DraftJob.load, (_, _) async {
    if (!session.isApproved) return DraftNotice.notApproved;
    text = session.body.text;
    return null;
  });
  if (text == null) return refusal;
  return await _orFailed(() async {
    await Clipboard.setData(ClipboardData(text: toWhatsapp(text!)));
    return DraftNotice.copied;
  });
}

/// Lets the owner send the approved text of [session] on as a PDF. The PC
/// makes it, and refuses a text that is not approved.
Future<DraftNotice?> sharePdf(DraftSession session) async {
  Uint8List? pdf;
  final refusal = await session.work(DraftJob.load, (api, id) async {
    pdf = await api.pdf(id);
    return null;
  });
  if (pdf == null) return refusal;
  final name = pdfName(session.subject, session.body.text);
  return await _orFailed(() async {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(pdf!, name: name, mimeType: 'application/pdf')],
        fileNameOverrides: [name],
      ),
    );
    return null;
  });
}

Future<DraftNotice?> _orFailed(Future<DraftNotice?> Function() act) async {
  try {
    return await act();
  } on PlatformException {
    return DraftNotice.failed;
  }
}

/// A file name from the [subject], or from the first words of the [text].
String pdfName(String subject, String text) {
  for (final line in [subject, ...text.split('\n')]) {
    final words = RegExp(
      r'[\p{L}\p{N}]+',
      unicode: true,
    ).allMatches(line).map((m) => m[0]!).take(8);
    if (words.isNotEmpty) return '${words.join('-')}.pdf';
  }
  return 'draft.pdf';
}
