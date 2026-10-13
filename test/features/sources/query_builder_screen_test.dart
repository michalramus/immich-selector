import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/cache/cache_providers.dart';
import 'package:immich_selector/core/cache/disk_image_cache.dart';
import 'package:immich_selector/core/db/app_database.dart';
import 'package:immich_selector/core/immich/immich_client.dart';
import 'package:immich_selector/features/accounts/accounts_providers.dart';
import 'package:immich_selector/features/review/review_screen.dart';
import 'package:immich_selector/features/sources/query_builder_screen.dart';

import '../../support/fake_keychain.dart';
import '../../support/fake_transport.dart';

/// Stands in for the real disk cache - see `album_browser_screen_test.dart`
/// for why: real disk I/O never settles inside `pumpAndSettle`'s fake-async
/// zone, and real-disk correctness is already proven in
/// `disk_image_cache_test.dart`.
class _InMemoryImageCache extends DiskImageCache {
  _InMemoryImageCache() : super(directory: Directory.systemTemp, budgetBytes: 0);

  final Map<String, List<int>> _store = {};

  @override
  Future<List<int>> getOrFetch(
    String key,
    Future<List<int>> Function() fetch,
  ) async => _store[key] ??= await fetch();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTransport transport;

  const michalUser = {
    'id': 'user-michal',
    'name': 'Michal',
    'email': 'michal@example.com',
  };
  const partnerUser = {
    'id': 'user-partner',
    'name': 'Partner',
    'email': 'partner@example.com',
  };

  /// `/search/metadata`'s response shape - what actually building a Review
  /// Set (Start Review) pages through.
  Map<String, Object?> searchResponse({
    required int total,
    List<Map<String, Object?>> items = const [],
  }) => {
    'assets': {
      'items': items,
      'count': items.length,
      'total': total,
      'nextCursor': null,
    },
    'albums': {'items': <Object?>[], 'count': 0, 'total': 0},
  };

  /// `/search/statistics`'s response shape - what the live match-count
  /// preview hits, without ever fetching any Assets.
  Map<String, Object?> statisticsResponse({required int total}) => {
    'total': total,
  };

  /// Sets up a server plus one Account (Michal); an optional second
  /// (Partner) is added when [withSecondAccount] is true.
  Future<ProviderContainer> setUpAccounts({
    bool withSecondAccount = false,
  }) async {
    final db = AppDatabase(NativeDatabase.memory());
    transport = FakeTransport();
    FakeKeychain.install();
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        immichClientFactoryProvider.overrideWithValue(
          (baseUrl) => ImmichClient(baseUrl: baseUrl, transport: transport),
        ),
        diskImageCacheProvider.overrideWith(
          (ref) async => _InMemoryImageCache(),
        ),
      ],
    );
    // Order matters: addTearDown runs LIFO, so registering db.close() first
    // means container.dispose() runs first - cancelling accountListProvider's
    // live drift watch-subscription before the connection underneath it
    // closes (see review_session_controller_test.dart for the same reasoning).
    addTearDown(() => db.close());
    addTearDown(container.dispose);

    transport.stubJson('/server/version', {'major': 3, 'minor': 3, 'patch': 0});
    await container.read(accountsServiceProvider).setServerUrl('https://immich.example');
    transport.stubJson('/users/me', michalUser);
    await container.read(accountsServiceProvider).addAccount('secret-michal');

    if (withSecondAccount) {
      transport.stubJson('/users/me', partnerUser);
      await container.read(accountsServiceProvider).addAccount('secret-partner');
    }

    // Default stub so every account's preview/search finds nothing, unless a
    // test overrides it with a more specific response.
    transport.stubJson('/search/statistics', statisticsResponse(total: 0));
    transport.stubJson('/search/metadata', searchResponse(total: 0));

    return container;
  }

  Future<void> pumpBuilder(
    WidgetTester tester,
    ProviderContainer container,
  ) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: QueryBuilderScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows the match count from the stubbed search total', (
    tester,
  ) async {
    final container = await setUpAccounts();
    transport.stubJson('/search/statistics', statisticsResponse(total: 42));

    await pumpBuilder(tester, container);

    expect(find.textContaining('42'), findsOne);
  });

  testWidgets('both configured Accounts are selected by default', (
    tester,
  ) async {
    final container = await setUpAccounts(withSecondAccount: true);

    await pumpBuilder(tester, container);

    final michalCheckbox = tester.widget<CheckboxListTile>(
      find.byKey(const Key('query-account-user-michal')),
    );
    final partnerCheckbox = tester.widget<CheckboxListTile>(
      find.byKey(const Key('query-account-user-partner')),
    );
    expect(michalCheckbox.value, isTrue);
    expect(partnerCheckbox.value, isTrue);
  });

  testWidgets(
    'deselecting every Account disables Start Review and shows a prompt',
    (tester) async {
      final container = await setUpAccounts();

      await pumpBuilder(tester, container);
      await tester.ensureVisible(
        find.byKey(const Key('query-account-user-michal')),
      );
      await tester.tap(find.byKey(const Key('query-account-user-michal')));
      await tester.pumpAndSettle();

      final button = tester.widget<FilledButton>(
        find.byKey(const Key('query-start-review')),
      );
      expect(button.onPressed, isNull);
      expect(find.text('Select at least one Account.'), findsOne);
    },
  );

  testWidgets(
    'deselecting one of two Accounts excludes it from the search fan-out',
    (tester) async {
      final container = await setUpAccounts(withSecondAccount: true);

      await pumpBuilder(tester, container);
      await tester.ensureVisible(
        find.byKey(const Key('query-account-user-partner')),
      );
      transport.requests.clear();
      await tester.tap(find.byKey(const Key('query-account-user-partner')));
      await tester.pumpAndSettle();

      final apiKeysUsed = transport.requests
          .where((r) => r.path == '/search/statistics')
          .map((r) => r.headers['x-api-key'])
          .toSet();
      expect(apiKeysUsed, {'secret-michal'});
    },
  );

  testWidgets('picking a year chip sends that year as the takenAt bounds', (
    tester,
  ) async {
    final container = await setUpAccounts();
    // _year defaults to the current year, so switching to Year mode alone
    // already queries it; pick a different year so the chip tap below is
    // the thing that actually changes the query and fires a new request.
    final year = DateTime.now().year - 1;

    await pumpBuilder(tester, container);
    await tester.tap(find.text('Year'));
    await tester.pumpAndSettle();
    transport.requests.clear();
    await tester.ensureVisible(find.byKey(Key('query-year-chip-$year')));
    await tester.tap(find.byKey(Key('query-year-chip-$year')));
    await tester.pumpAndSettle();

    final request = transport.requests.last;
    final body = request.jsonBody! as Map;
    final filter = (body['filter']! as Map)['takenAt']! as Map;
    expect(filter['gte'], DateTime(year).toUtc().toIso8601String());
    expect(filter['lt'], DateTime(year + 1).toUtc().toIso8601String());
  });

  testWidgets(
    'choosing "Not in any Album" sends hasAlbums: false',
    (tester) async {
      final container = await setUpAccounts();

      await pumpBuilder(tester, container);
      await tester.ensureVisible(find.text('Not in any Album'));
      transport.requests.clear();
      await tester.tap(find.text('Not in any Album'));
      await tester.pumpAndSettle();

      final request = transport.requests.last;
      final body = request.jsonBody! as Map;
      final filter = body['filter']! as Map;
      expect(filter['hasAlbums'], {'eq': false});
    },
  );

  testWidgets(
    'choosing "In an Album" sends hasAlbums: true',
    (tester) async {
      final container = await setUpAccounts();

      await pumpBuilder(tester, container);
      await tester.ensureVisible(find.text('In an Album'));
      transport.requests.clear();
      await tester.tap(find.text('In an Album'));
      await tester.pumpAndSettle();

      final request = transport.requests.last;
      final body = request.jsonBody! as Map;
      final filter = body['filter']! as Map;
      expect(filter['hasAlbums'], {'eq': true});
    },
  );

  testWidgets(
    'Month mode shows the year picked in Year mode, not a stale one',
    (tester) async {
      final container = await setUpAccounts();
      final year = DateTime.now().year - 1;

      await pumpBuilder(tester, container);
      await tester.tap(find.text('Year'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(Key('query-year-chip-$year')));
      await tester.tap(find.byKey(Key('query-year-chip-$year')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Month'));
      await tester.tap(find.text('Month'));
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(
        find.byKey(const Key('query-month-year-field')),
      );
      expect(field.controller!.text, '$year');
    },
  );

  testWidgets(
    'typing a min file size debounces: no request mid-keystroke, one once settled',
    (tester) async {
      final container = await setUpAccounts();
      transport.stubJson('/search/statistics', statisticsResponse(total: 7));

      await pumpBuilder(tester, container);
      await tester.ensureVisible(find.byKey(const Key('query-min-size-field')));
      transport.requests.clear();

      // Three rapid keystrokes, none given time to settle - a per-keystroke
      // search would show up here if the debounce weren't working.
      await tester.enterText(find.byKey(const Key('query-min-size-field')), '5');
      await tester.pump();
      await tester.enterText(find.byKey(const Key('query-min-size-field')), '50');
      await tester.pump();
      await tester.enterText(find.byKey(const Key('query-min-size-field')), '500');
      await tester.pump();

      expect(
        transport.requests.where((r) => r.path == '/search/statistics'),
        isEmpty,
        reason: 'still within the debounce window',
      );

      await tester.pump(const Duration(milliseconds: 500));

      final searchRequests = transport.requests
          .where((r) => r.path == '/search/statistics')
          .toList();
      expect(searchRequests, hasLength(1));
      final filter = (searchRequests.single.jsonBody! as Map)['filter']! as Map;
      expect(filter['fileSizeInBytes'], {'gte': 500 * 1024 * 1024});
    },
  );

  testWidgets(
    'choosing "Newest first" reviews the latest Asset first',
    (tester) async {
      final container = await setUpAccounts();
      transport.stubJson(
        '/search/metadata',
        searchResponse(
          total: 2,
          items: [
            {
              'id': 'asset-old',
              'ownerId': 'user-michal',
              'originalFileName': 'old.jpg',
              'fileCreatedAt': '2024-01-01T00:00:00.000Z',
              'type': 'IMAGE',
            },
            {
              'id': 'asset-new',
              'ownerId': 'user-michal',
              'originalFileName': 'new.jpg',
              'fileCreatedAt': '2024-06-01T00:00:00.000Z',
              'type': 'IMAGE',
            },
          ],
        ),
      );

      await pumpBuilder(tester, container);
      await tester.ensureVisible(find.text('Newest first'));
      await tester.tap(find.text('Newest first'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('query-start-review')));
      await tester.tap(find.byKey(const Key('query-start-review')));
      await tester.pumpAndSettle();

      expect(find.text('new.jpg'), findsOne);
      expect(find.text('old.jpg'), findsNothing);
    },
  );

  testWidgets('Start Review pushes the Review screen', (tester) async {
    final container = await setUpAccounts();
    transport.stubJson('/search/metadata', searchResponse(total: 0));

    await pumpBuilder(tester, container);
    await tester.ensureVisible(find.byKey(const Key('query-start-review')));
    await tester.tap(find.byKey(const Key('query-start-review')));
    await tester.pumpAndSettle();

    expect(find.byType(ReviewScreen), findsOne);
    expect(find.text('Timeline Query'), findsWidgets);
  });
}
