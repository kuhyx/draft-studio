import 'package:draft_studio/src/exports.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';

import 'support/editor_screen.dart';
import 'support/fake_server.dart';

class FakeSharing extends SharePlatform {
  final List<ShareParams> shared = [];
  PlatformException? error;

  @override
  Future<ShareResult> share(ShareParams params) async {
    if (error case final error?) throw error;
    shared.add(params);
    return const ShareResult('ok', ShareResultStatus.success);
  }
}

void main() {
  // The plugin keeps the first platform that it sees.
  final sharing = SharePlatform.instance = FakeSharing();
  setUpScreen();
  setUp(() {
    sharing.shared.clear();
    sharing.error = null;
  });

  test('a file is named after what the draft is about', () {
    expect(pdfName('Łódź: plan?', 'x'), 'Łódź-plan.pdf');
    expect(pdfName('', '\n# The **first** words'), 'The-first-words.pdf');
    expect(pdfName('a b c d e f g h i j', ''), 'a-b-c-d-e-f-g-h.pdf');
    expect(pdfName('?', ''), 'draft.pdf');
  });

  testWidgets('copies the approved text for WhatsApp', (tester) async {
    final copied = <Object?>[];
    PlatformException? error;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method != 'Clipboard.setData') return null;
        if (error case final error?) throw error;
        copied.add((call.arguments as Map)['text']);
        return null;
      },
    );
    await show(tester);
    await tester.enterText(field('Text'), 'one **two**');
    await more(tester, 'Copy for WhatsApp');
    expect(find.text(DraftNotice.notApproved.text), findsOneWidget);
    expect(copied, isEmpty);
    await tap(tester, 'Approve this text');
    await more(tester, 'Copy for WhatsApp');
    expect(find.text(DraftNotice.copied.text), findsOneWidget);
    expect(copied, ['one *two*']);
    error = PlatformException(code: 'x');
    await more(tester, 'Copy for WhatsApp');
    expect(find.text(DraftNotice.failed.text), findsOneWidget);
    await close(tester);
  });

  testWidgets('shares the approved text as a PDF', (tester) async {
    server.before = (path, _) {
      if (!path.endsWith('export.pdf')) return null;
      return server.approved
          ? http.Response.bytes([1, 2, 3], 200)
          : reply({'error': 'not-approved'}, 409);
    };
    await show(tester);
    await more(tester, 'Share as PDF');
    expect(find.text(DraftNotice.notApproved.text), findsOneWidget);
    expect(sharing.shared, isEmpty);
    await tap(tester, 'Approve this text');
    await more(tester, 'Share as PDF');
    final params = sharing.shared.single;
    expect(params.fileNameOverrides, ['Hello.pdf']);
    expect(params.files!.single.mimeType, 'application/pdf');
    expect(await params.files!.single.readAsBytes(), [1, 2, 3]);
    sharing.error = PlatformException(code: 'x');
    await more(tester, 'Share as PDF');
    expect(find.text(DraftNotice.failed.text), findsOneWidget);
    await close(tester);
  });
}
