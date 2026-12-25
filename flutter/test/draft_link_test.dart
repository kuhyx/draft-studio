import 'package:draft_studio/src/draft_link.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:relay_http_flutter/relay_http_flutter.dart';
import 'package:rtdb_relay/rtdb_relay.dart';
import 'package:shared_preferences/shared_preferences.dart';

const config = RelayFirebaseConfig(
  apiKey: 'key',
  databaseUrl: 'https://fake',
  syncUid: 'uid',
  serverClientId: 'id',
);

class FakeAuth extends Fake implements RelayAuth {
  bool signedIn = true;

  @override
  Future<bool> hasSession() async => signedIn;
}

class FakeGate extends Fake implements E2eGate {
  bool Function() answer = () => true;

  @override
  Future<bool> unlock() async => answer();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final auth = FakeAuth();
  final gate = FakeGate();
  final client = RelayHttpClient(
    client: RtdbClient(
      layout: relayHttpLayout(RelayLink.root),
      databaseUrl: config.databaseUrl,
      idToken: () async => '',
      httpClient: MockClient((_) async => http.Response('null', 200)),
    ),
  );
  RelayDoor door([RelayFirebaseConfig config = config]) =>
      RelayDoor(config: config, auth: auth, gate: gate, client: client);

  test('on the PC the server is simply there', () async {
    final client = http.Client();
    final link = DirectLink(client);
    expect(await link.check(), LinkState.open);
    expect(link.client, client);
    expect(link.signInPage(onOpen: () {}), isA<SizedBox>());
  });

  test('the phone needs a sign-in and the passphrase', () async {
    var opened = 0;
    final link = RelayLink(() async {
      opened++;
      return door();
    });
    auth.signedIn = false;
    expect(await link.check(), LinkState.signIn);
    auth.signedIn = true;
    gate.answer = () => false;
    expect(await link.check(), LinkState.signIn);
    gate.answer = () => throw http.ClientException('x');
    expect(await link.check(), LinkState.offline);
    gate.answer = () => true;
    expect(await link.check(), LinkState.open);
    expect(link.client, client);
    expect(opened, 1);
  });

  test('a build without settings, or a phone without files', () async {
    const none = RelayFirebaseConfig(
      apiKey: '',
      databaseUrl: '',
      syncUid: '',
      serverClientId: '',
    );
    expect(
      await RelayLink(() async => door(none)).check(),
      LinkState.notConfigured,
    );
    // No plugin of the phone runs here.
    SharedPreferences.setMockInitialValues({});
    expect(await RelayLink.to(config).check(), isNot(LinkState.open));
  });

  testWidgets('the sign-in page says when he is in', (tester) async {
    final link = RelayLink(() async => door());
    await link.check();
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(home: link.signInPage(onOpen: () => opened++)),
    );
    await tester.pumpAndSettle();
    expect(opened, 1);
  });
}
