/// The pictures of a text, small.
library;

import 'package:design_system/design_system.dart';
import 'package:draft_studio/src/draft_session.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:draft_studio/src/picture_refs.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

/// Lets the owner choose a picture for [session]; it goes where [caret] says.
Future<DraftNotice?> pickPicture(
  DraftSession session, {
  required int Function() caret,
}) async {
  try {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
    );
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    return await session.addPicture(file.name, bytes, caret: caret);
  } on PlatformException {
    return DraftNotice.failed;
  }
}

/// Shows the pictures that [text] names. One that is missing shows as that.
class PictureStrip extends StatelessWidget {
  /// Creates the strip.
  const new({required this.session, required this.text, super.key});

  /// The draft that has the pictures.
  final DraftSession session;

  /// The words that name them.
  final String text;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: AppSpacing.sm,
    runSpacing: AppSpacing.sm,
    children: [
      for (final name in picturesIn(text))
        PictureThumb(session.picture(name), key: ValueKey(name)),
    ],
  );
}

/// A small [picture] that a tap enlarges.
class PictureThumb extends StatelessWidget {
  /// Creates it. Null instead of bytes says that the picture is missing.
  const new(this.picture, {super.key});

  /// The bytes.
  final Future<Uint8List?> picture;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 96,
    child: FutureBuilder(
      future: picture,
      builder: (context, now) => switch (now) {
        AsyncSnapshot(data: final bytes?) => _Picture(bytes),
        AsyncSnapshot(hasError: true) => const _Frame(
          'Your PC does not answer: the picture is there',
          Icons.cloud_off,
        ),
        AsyncSnapshot(connectionState: ConnectionState.done) =>
          const _Missing(),
        _ => const Center(
          child: CircularProgressIndicator(semanticsLabel: 'Fetching'),
        ),
      },
    ),
  );
}

class _Picture extends StatelessWidget {
  const new(this.bytes);

  final Uint8List bytes;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Enlarge',
    child: AppCard(
      padding: EdgeInsets.zero,
      onTap: () => showPicture(context, bytes),
      child: Image.memory(
        bytes,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const _Missing(),
      ),
    ),
  );
}

/// Shows [bytes] as large as the screen allows.
Future<void> showPicture(BuildContext context, Uint8List bytes) =>
    showDialog<void>(
      context: context,
      builder: (context) => Dialog.fullscreen(
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(maxScale: 8, child: Image.memory(bytes)),
            ),
            SafeArea(
              child: IconButton.filledTonal(
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        ),
      ),
    );

class _Missing extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => const _Frame(
    'This picture is missing',
    Icons.image_not_supported_outlined,
    color: AppPalette.danger,
  );
}

class _Frame extends StatelessWidget {
  const new(this.message, this.icon, {this.color});

  final String message;
  final IconData icon;
  final Color? color;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: message,
    child: DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(
          color: color ?? Theme.of(context).colorScheme.outline,
          width: 2,
        ),
      ),
      child: Icon(icon, color: color),
    ),
  );
}
