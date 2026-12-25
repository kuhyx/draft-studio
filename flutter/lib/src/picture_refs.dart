/// The pictures that a text names.
library;

final RegExp _ref = RegExp(r'!\[([^\]\n]*)\]\(assets\/([^)\n]*)\)');
final RegExp _name = RegExp(
  r'^[A-Za-z0-9][A-Za-z0-9_-]*\.(png|jpe?g|gif|webp)$',
);

/// The most that the server takes.
const int maxPictureBytes = 10 * 1024 * 1024;

/// Whether the server can have a picture called [name].
bool isPictureName(String name) => _name.hasMatch(name);

/// The names of the pictures in [text], in order, each once.
Set<String> picturesIn(String text) => {
  for (final match in _ref.allMatches(text)) match[2]!,
};

/// Every place in [text] that names a picture: its name, the words that stand
/// for it, and the end of its line.
List<({String name, String alt, int lineEnd})> pictureRefs(String text) => [
  for (final match in _ref.allMatches(text))
    (
      name: match[2]!,
      alt: match[1]!,
      lineEnd: switch (text.indexOf('\n', match.start)) {
        -1 => text.length,
        final end => end,
      },
    ),
];

/// The [text] with the picture [name] on a line of its own at [at].
String withPicture(String text, int at, String name) {
  final (before, after) = (text.substring(0, at), text.substring(at));
  final above = before.isEmpty || before.endsWith('\n') ? '' : '\n';
  final below = after.startsWith('\n') ? '' : '\n';
  return '$before$above![](assets/$name)$below$after';
}
