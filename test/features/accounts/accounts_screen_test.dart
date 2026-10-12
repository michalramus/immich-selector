import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/db/app_database.dart';
import 'package:immich_selector/core/immich/immich_client.dart';
import 'package:immich_selector/features/accounts/accounts_providers.dart';
import 'package:immich_selector/features/accounts/accounts_screen.dart';
import 'package:immich_selector/features/accounts/accounts_service.dart';
import 'package:immich_selector/features/accounts/api_key_store.dart';

import '../../support/fake_keychain.dart';
import '../../support/fake_transport.dart';

void main() {
  late AppDatabase db;
  late FakeTransport transport;
  late AccountsService service;

  const supportedServer = {'major': 3, 'minor': 3, 'patch': 0};
  const michal = {
    'id': 'user-michal',
    'name': 'Michal',
    'email': 'michal@example.com',
  };
  const partner = {
    'id': 'user-partner',
    'name': 'Partner',
    'email': 'partner@example.com',
  };

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    transport = FakeTransport();
    FakeKeychain.install();
    service = AccountsService(
      database: db,
      keyStore: ApiKeyStore(),
      clientFactory: (baseUrl) =>
          ImmichClient(baseUrl: baseUrl, transport: transport),
    );
  });
  tearDown(() => db.close());

  /// Mounts the screen, runs [body], then unmounts inside the test body.
  ///
  /// The unmount has to happen here rather than in a tear-down: drift schedules
  /// a zero-duration timer when a watch-stream closes, and the test framework
  /// checks for pending timers the moment the body returns.
  void screenTest(
    String description,
    Future<void> Function(WidgetTester tester) body,
  ) {
    testWidgets(description, (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountsServiceProvider.overrideWithValue(service),
            // cacheBudgetBytesProvider reads the database directly, not
            // through AccountsService, so it needs the same `db` too.
            appDatabaseProvider.overrideWithValue(db),
          ],
          child: const MaterialApp(home: AccountsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await body(tester);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  Future<void> connect(WidgetTester tester) async {
    transport.stubJson('/server/version', supportedServer);
    await tester.enterText(
      find.widgetWithText(TextField, 'Immich server URL'),
      'immich.example',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
    await tester.pumpAndSettle();
  }

  Future<void> addKey(WidgetTester tester, String key) async {
    await tester.enterText(find.byType(TextField).last, key);
    await tester.tap(find.widgetWithText(FilledButton, 'Add Account'));
    await tester.pumpAndSettle();
  }

  screenTest('shows the version of the server it connected to', (tester) async {
    await connect(tester);

    expect(find.text('Connected to Immich 3.3.0'), findsOne);
  });

  screenTest('an unreachable server says so', (tester) async {
    transport.stubUnreachable();

    await tester.enterText(
      find.widgetWithText(TextField, 'Immich server URL'),
      'nope.example',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Could not reach the server'), findsOne);
  });

  screenTest('a server too old is refused with its version named', (
    tester,
  ) async {
    transport.stubJson('/server/version', {'major': 3, 'minor': 1, 'patch': 0});

    await tester.enterText(
      find.widgetWithText(TextField, 'Immich server URL'),
      'old.example',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
    await tester.pumpAndSettle();

    expect(find.textContaining('version 3.1.0'), findsOne);
  });

  screenTest('no Account can be added before a server is set', (tester) async {
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Add Account'),
    );
    expect(button.onPressed, isNull);
  });

  screenTest('shows the name and email of the key that was pasted', (
    tester,
  ) async {
    await connect(tester);
    transport.stubJson('/users/me', michal);

    await addKey(tester, 'secret');

    expect(find.text('Michal'), findsOne);
    expect(find.text('michal@example.com'), findsOne);
  });

  screenTest('a refused key says the key is wrong, not the server', (
    tester,
  ) async {
    await connect(tester);
    transport.stubStatus('/users/me', 401);

    await addKey(tester, 'wrong');

    expect(find.textContaining('refused this API key'), findsOne);
    expect(find.text('Michal'), findsNothing);
  });

  screenTest('one Account shows no multi-Account framing', (tester) async {
    await connect(tester);
    transport.stubJson('/users/me', michal);
    await addKey(tester, 'secret');

    expect(find.text('Account'), findsOne);
    expect(find.text('Accounts'), findsNothing);
  });

  screenTest('a second Account turns the section plural', (tester) async {
    await connect(tester);
    transport.stubJson('/users/me', michal);
    await addKey(tester, 'secret-1');
    transport.stubJson('/users/me', partner);
    await addKey(tester, 'secret-2');

    expect(find.text('Accounts'), findsOne);
    expect(find.text('Michal'), findsOne);
    expect(find.text('Partner'), findsOne);
  });

  screenTest('an Account can be renamed', (tester) async {
    await connect(tester);
    transport.stubJson('/users/me', michal);
    await addKey(tester, 'secret');

    await tester.tap(find.byTooltip('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Me');
    await tester.tap(find.widgetWithText(TextButton, 'Rename'));
    await tester.pumpAndSettle();

    expect(find.text('Me'), findsOne);
    expect(find.text('michal@example.com'), findsOne);
  });

  screenTest('an Account can be removed', (tester) async {
    await connect(tester);
    transport.stubJson('/users/me', michal);
    await addKey(tester, 'secret');

    await tester.tap(find.byTooltip('Remove'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Remove'));
    await tester.pumpAndSettle();

    expect(find.text('Michal'), findsNothing);
  });

  screenTest('shows the default cache size when none is set', (tester) async {
    expect(
      find.widgetWithText(TextField, 'Cache size (GB)'),
      findsOne,
    );
    final field = tester.widget<TextField>(
      find.widgetWithText(TextField, 'Cache size (GB)'),
    );
    expect(field.controller!.text, '2.0');
  });

  // The Cache section sits below the fold; ListView only builds the children
  // it needs to lay out, so the "Save" button isn't in the Element tree
  // until something scrolls it into range.
  Future<void> scrollCacheSectionIntoView(WidgetTester tester) async {
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
  }

  screenTest('a cache size can be changed and is persisted', (tester) async {
    await scrollCacheSectionIntoView(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'Cache size (GB)'),
      '5',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(await db.cacheBudgetBytes(), 5 * 1024 * 1024 * 1024);
  });

  screenTest('an invalid cache size is rejected with no change saved', (
    tester,
  ) async {
    await scrollCacheSectionIntoView(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'Cache size (GB)'),
      'not a number',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('cache-error')), findsOne);
    expect(await db.cacheBudgetBytes(), isNull);
  });

  // The Playback section sits even further below the fold than Cache.
  Future<void> scrollPlaybackSectionIntoView(WidgetTester tester) async {
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pumpAndSettle();
  }

  screenTest('defaults to muted when no preference is set (#6)', (
    tester,
  ) async {
    await scrollPlaybackSectionIntoView(tester);

    final switchTile = tester.widget<SwitchListTile>(
      find.byKey(const Key('default-muted-switch')),
    );
    expect(switchTile.value, isTrue);
  });

  screenTest('turning off "videos start muted" is persisted', (tester) async {
    await scrollPlaybackSectionIntoView(tester);

    await tester.tap(find.byKey(const Key('default-muted-switch')));
    await tester.pumpAndSettle();

    expect(await db.defaultMuted(), isFalse);
    final switchTile = tester.widget<SwitchListTile>(
      find.byKey(const Key('default-muted-switch')),
    );
    expect(switchTile.value, isFalse);
  });
}
