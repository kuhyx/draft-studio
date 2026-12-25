import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/imgdata.dart';
import 'support/temp.dart';

Matcher _refused(String code) =>
    throwsA(isA<AssetError>().having((e) => e.code, 'code', code));

void main() {
  late Store store;
  late String d;
  late String folder;
  setUp(() {
    store = tempStore();
    d = store.create('text')['id']! as String;
    folder = p.join(store.root, 'drafts', d, 'assets');
  });

  String text() => store.get(d)['text']! as String;
  final notFound = throwsA(isA<AssetNotFound>());

  test('the magic bytes name the type', () {
    expect(sniffImage(png()), 'png');
    expect(sniffImage(jpeg), 'jpg');
    expect(sniffImage(gif), 'gif');
    expect(sniffImage([...ascii.encode('GIF87a'), 0, 0]), 'gif');
    expect(sniffImage(webp), 'webp');
    expect(sniffImage(svg), isNull);
    expect(sniffImage(ascii.encode('RIFF\x00\x00\x00\x00WAVEfmt ')), isNull);
    expect(sniffImage(const []), isNull);
  });

  test('an asset is stored under its draft', () {
    final name = store.addAsset(d, 'My Photo.png', png());
    expect(name, matches(r'^My-Photo-[0-9a-f]{12}\.png$'));
    expect(File(p.join(folder, name)).readAsBytesSync(), png());
    final (data, type) = store.asset(d, name);
    expect(data, png());
    expect(type, 'image/png');
    expect(store.listAssets(d), [
      {'name': name, 'size': png().length, 'type': 'image/png'},
    ]);
  });

  test('an asset is not a version', () {
    store
      ..save(d, {'text': 'hi'})
      ..addAsset(d, 'a.png', png());
    expect((store.get(d)['meta']! as Map)['version'], 1);
    expect(
      [
        for (final h in store.history(d))
          if (h.containsKey('text')) h['v'],
      ],
      [0, 1],
    );
    expect(store.history(d).last['type'], 'asset');
  });

  test('the same bytes are stored once', () {
    final first = store.addAsset(d, 'one.png', png());
    expect(store.addAsset(d, 'other-name.png', png()), first);
    expect(store.addAsset(d, 'one.png', png(rgb: [1, 2, 3])), isNot(first));
    expect(store.listAssets(d), hasLength(2));
  });

  test('names are made safe', () {
    const raws = [
      '../../etc/passwd.png',
      r'..\..\win.png',
      '/abs/x.png',
      '.hidden.png',
      'a b?c*.png',
    ];
    for (final (i, raw) in raws.indexed) {
      final name = store.addAsset(d, raw, png(rgb: [i, 0, 0]));
      expect(name, matches(assetNameRe), reason: raw);
      expect(File(p.join(folder, name)).existsSync(), isTrue);
    }
    String add(String name, int shade) =>
        store.addAsset(d, name, png(rgb: [shade, shade, shade]));
    expect(add('', 9), startsWith('image-'));
    expect(add('żółw.png', 8), startsWith('w-'));
    expect(add('ąę.png', 6), startsWith('image-'));
    expect(add('${'x' * 300}.png', 7).length, lessThanOrEqualTo(100));
  });

  test('the extension follows the sniffed type', () {
    expect(store.addAsset(d, 'photo.png', jpeg), endsWith('.jpg'));
    expect(store.addAsset(d, 'photo.jpeg', [...jpeg, 1]), endsWith('.jpeg'));
    expect(store.addAsset(d, 'anim', gif), endsWith('.gif'));
    expect(store.addAsset(d, 'w.WEBP', webp), endsWith('.webp'));
  });

  test('a bad type or size is refused', () {
    expect(() => store.addAsset(d, 'x.svg', svg), _refused('bad-image'));
    expect(
      () => store.addAsset(d, 'big.png', [
        ...png(),
        ...List.filled(maxAssetBytes, 0),
      ]),
      _refused('too-large'),
    );
    expect(store.listAssets(d), isEmpty);
  });

  test('a lookup refuses traversal', () {
    store.save(d, {'text': 'secret'});
    for (final bad in [
      '../draft.md',
      '..',
      'meta.json',
      '../meta.json',
      '.x.png',
      'a/b.png',
      'nope.png',
      '',
    ]) {
      expect(() => store.asset(d, bad), notFound, reason: bad);
    }
    expect(() => store.asset('../etc', 'x.png'), throwsA(isA<DraftNotFound>()));
    expect(
      () => store.addAsset('missing00', 'x.png', png()),
      throwsA(isA<DraftNotFound>()),
    );
  });

  test('wrong bytes or a link out of the folder are not served', () {
    Directory(folder).createSync();
    File(p.join(folder, 'evil.png')).writeAsBytesSync(svg);
    expect(() => store.asset(d, 'evil.png'), notFound);
    final outside = File(p.join(tempDir(), 'out.png'))..writeAsBytesSync(png());
    Link(p.join(folder, 'out.png')).createSync(outside.path);
    expect(() => store.asset(d, 'out.png'), notFound);
  });

  test('the list skips junk', () {
    expect(store.listAssets(d), isEmpty);
    final name = store.addAsset(d, 'a.png', png());
    File(p.join(folder, 'half.png.tmp')).writeAsStringSync('x');
    File(p.join(folder, 'notes.txt')).writeAsStringSync('x');
    Directory(p.join(folder, 'sub.png')).createSync();
    File(p.join(folder, 'fake.png')).writeAsStringSync('not an image');
    expect([for (final a in store.listAssets(d)) a['name']], [name]);
  });

  test('a short hash clash never overwrites', () {
    final data = png(rgb: [5, 5, 5]);
    final digest = '${sha256.convert(data)}';
    Directory(folder).createSync();
    final squatter = File(p.join(folder, 'a-${digest.substring(0, 12)}.png'))
      ..writeAsBytesSync(png(rgb: [6, 6, 6]));
    final name = store.addAsset(d, 'a.png', data);
    expect(name, '$digest.png');
    expect(squatter.readAsBytesSync(), png(rgb: [6, 6, 6]));
    expect(store.asset(d, name).$1, data);
  });

  test('trash and restore keep the assets', () {
    final name = store.addAsset(d, 'a.png', png());
    store
      ..save(d, {'text': '![](assets/$name)'})
      ..save(d, {'text': 'gone'})
      ..restore(d, 1);
    expect(text(), '![](assets/$name)');
    expect(store.asset(d, name).$1, png());
    store.delete(d);
    final trashed = Directory(p.join(store.root, 'trash')).listSync().single;
    expect(File(p.join(trashed.path, 'assets', name)).readAsBytesSync(), png());
  });
}
