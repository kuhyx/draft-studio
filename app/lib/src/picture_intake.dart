import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/browser.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/graft_layout.dart';
import 'package:draft_studio_app/src/grafted_text.dart';
import 'package:flutter/widgets.dart';

/// The kinds of picture that the server takes.
const Set<String> pictureTypes = {
  'image/png',
  'image/jpeg',
  'image/gif',
  'image/webp',
};

/// Sends the pictures of [incoming] to the server and names them in [text],
/// each on a line of its own: at the cursor for a paste, under the pointer
/// for a drop on the text. All of them are one step for the undo.
Future<void> takePictures(
  Editor editor,
  GraftedText text,
  RenderGraftLayout? layout,
  IncomingFiles incoming,
) async {
  final IncomingFiles(:files, :at) = incoming;
  // A paste elsewhere on the page is not for the text.
  if (at == null && !editor.textFocus.hasFocus) return;
  final pictures = [
    for (final file in files)
      if (pictureTypes.contains(file.type)) file,
  ];
  if (pictures.isEmpty) {
    if (at != null) editor.fail('bad-image');
    return;
  }
  final letters = layout?.letters;
  // The owner may type on while they are on their way.
  final point = at == null ? null : Offset(at.x, at.y);
  final spot = Spot(
    // A drop beside the text goes where the cursor is.
    point != null &&
            letters != null &&
            (letters.localToGlobal(Offset.zero) & letters.size).contains(point)
        ? text.toBody(letters.getPositionForPoint(point).offset)
        : text.caret,
  );
  text.spots.add(spot);
  final names = <String>[];
  String? error;
  await editor.run(
    () => editor.session.work(DraftJob.picture, (api, id) async {
      for (final (:name, type: _, :bytes) in pictures) {
        if (bytes.length > maxPictureBytes) {
          error = 'too-large';
          continue;
        }
        try {
          names.add(await api.addPicture(id, name, bytes));
        } on Exception catch (failure) {
          error = failure is DraftApiException ? failure.code : 'server';
        }
      }
      return null;
    }),
  );
  text.spots.remove(spot);
  if (names.isNotEmpty) _name(editor.session, text, spot.at, names);
  if (error case final code?) editor.fail(code);
}

void _name(DraftSession session, GraftedText text, int at, List<String> names) {
  final body = session.body.text;
  final before = at > 0 && body[at - 1] != '\n' ? '\n' : '';
  final after = at == body.length || body[at] != '\n' ? '\n' : '';
  final lines = [for (final name in names) '![](assets/$name)'].join('\n');
  final now = body.replaceRange(at, at, '$before$lines$after');
  session.type(now);
  // The cursor goes to the line after the pictures.
  text
    ..follow(now)
    ..moveTo(at + before.length + lines.length + 1);
}
