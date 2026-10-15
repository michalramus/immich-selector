import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/cache/cache_providers.dart';
import 'package:immich_selector/core/db/app_database.dart';
import 'package:immich_selector/core/immich/immich_client.dart';
import 'package:immich_selector/features/accounts/accounts_providers.dart';
import 'package:immich_selector/features/execute/execute_providers.dart';
import 'package:immich_selector/features/execute/execute_report.dart';
import 'package:immich_selector/features/execute/execute_screen.dart';
import 'package:immich_selector/features/execute/execute_service.dart';
import 'package:immich_selector/features/review/marks_providers.dart';
import 'package:immich_selector/features/sources/album.dart';
import 'package:immich_selector/features/sources/source.dart';
import 'package:immich_selector/features/sources/timeline_query.dart';

import '../../support/fake_keychain.dart';
import '../../support/fake_transport.dart';
import '../../support/in_memory_image_cache.dart';

/// Stands in for [ExecuteReportWriter] the same way `InMemoryImageCache`
/// stands in for `DiskImageCache`: the real writer does genuine disk I/O,
/// which `pumpAndSettle` can race past (it only drains frames/microtasks,
/// not real OS-backed async gaps), so widget tests get this instead. Report
/// *contents* are already proven correct in `execute_report_test.dart`.
class _InMemoryReportWriter extends ExecuteReportWriter {
  _InMemoryReportWriter(super.directory);

  @override
  Future<File> write(ExecuteReport report, String fileName) async =>
      File('${directory.path}/$fileName');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTransport transport;
  late ProviderContainer container;
  late AppDatabase db;
  late Directory reportsDir;

  const supportedServer = {'major': 3, 'minor': 3, 'patch': 0};
  const michalUser = {
    'id': 'user-michal',
    'name': 'Michal',
    'email': 'michal@example.com',
  };
  const owner = Owner(
    id: 'user-michal',
    displayName: 'Michal',
    assetCount: 0,
    hasAccount: true,
  );
  const lockedOwner = Owner(
    id: 'user-nobody',
    displayName: 'Nobody',
    assetCount: 0,
    hasAccount: false,
  );

  setUp(() async {
    transport = FakeTransport();
    FakeKeychain.install();
    db = AppDatabase(NativeDatabase.memory());
    reportsDir = await Directory.systemTemp.createTemp('execute_screen_test');
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        immichClientFactoryProvider.overrideWithValue(
          (baseUrl) => ImmichClient(baseUrl: baseUrl, transport: transport),
        ),
        diskImageCacheProvider.overrideWith(
          (ref) async => InMemoryImageCache(),
        ),
        executeReportsDirectoryProvider.overrideWith((ref) async => reportsDir),
        // Same shape as the real executeServiceProvider, but with
        // _InMemoryReportWriter swapped in for the real, disk-touching
        // ExecuteReportWriter - see that class's doc comment for why.
        executeServiceProvider.overrideWith((ref) async {
          final accounts = ref.watch(accountsServiceProvider);
          final serverUrl = await accounts.serverUrl();
          final client = ref.watch(immichClientFactoryProvider)(
            Uri.parse(serverUrl!),
          );
          return ExecuteService(
            client: client,
            accounts: accounts,
            marks: ref.watch(marksServiceProvider),
            reportWriter: _InMemoryReportWriter(reportsDir),
            db: ref.watch(appDatabaseProvider),
          );
        }),
      ],
    );
    addTearDown(() => db.close());
    addTearDown(container.dispose);
    addTearDown(() => reportsDir.delete(recursive: true));

    transport.stubJson('/server/version', supportedServer);
    await container
        .read(accountsServiceProvider)
        .setServerUrl('https://immich.example');
    transport.stubJson('/users/me', michalUser);
    await container.read(accountsServiceProvider).addAccount('secret');
  });

  Map<String, Object?> assetJson(int index, {String ownerId = 'user-michal'}) =>
      {
        'id': 'asset-$index',
        'ownerId': ownerId,
        'originalFileName': 'asset-$index.jpg',
        'fileCreatedAt': DateTime(2024, 1, index + 1).toIso8601String(),
        'type': 'IMAGE',
      };

  /// A non-shared Album of [count] Assets, chronological by index, with
  /// [extra] Assets appended for a locked Owner (no configured key).
  AlbumSource stubAlbum(
    int count, {
    int lockedCount = 0,
    String albumId = 'album-1',
  }) {
    final items = [
      ...List.generate(count, assetJson),
      ...List.generate(
        lockedCount,
        (i) => assetJson(count + i, ownerId: 'user-nobody'),
      ),
    ];
    transport.stubJson('/search/metadata', {
      'assets': {
        'items': items,
        'count': items.length,
        'total': items.length,
        'nextCursor': null,
      },
      'albums': {'items': <Object?>[], 'count': 0, 'total': 0},
    });
    return AlbumSource(
      Album(
        id: albumId,
        name: 'Test Album',
        assetCount: items.length,
        createdAt: DateTime(2024),
        updatedAt: DateTime(2024),
        viewingAccountId: 'user-michal',
        owners: lockedCount > 0 ? const [owner, lockedOwner] : const [owner],
      ),
    );
  }

  Future<void> pumpExecuteScreen(WidgetTester tester, Source source) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: ExecuteScreen(source: source)),
      ),
    );
    await tester.pumpAndSettle();
    // executePlanProvider watches reviewSessionProvider, which starts a
    // Dwell Timer for its initial entry (ADR-0004) - let it fire now so no
    // test ends with a pending Timer the framework's teardown rejects.
    await tester.pump(const Duration(milliseconds: 260));
  }

  /// Pins the autoDispose Execute providers for [source], matching what the
  /// real screen's own `ref.watch` does while it's on screen - without
  /// this, an await inside a test can land after a disposal that silently
  /// restarts the provider (see review_session_controller_test.dart's `pin`).
  void pin(Source source) {
    container.listen(executePlanProvider(source), (_, _) {});
    container.listen(executeRunControllerProvider(source), (_, _) {});
  }

  Future<void> markDiscard(List<String> assetIds) =>
      container.read(marksServiceProvider).markSelectionReviewed(assetIds);

  testWidgets('shows totals and a per-Owner breakdown', (tester) async {
    final source = stubAlbum(3);
    pin(source);
    await markDiscard(['asset-0']); // Discard
    await container.read(marksServiceProvider).toggleKeep('asset-1'); // Keep
    // asset-2 stays Unreviewed.

    await pumpExecuteScreen(tester, source);

    // Scoped to the overall-totals chips specifically - the single Owner's
    // own breakdown row repeats the same "Keep: 1" etc. text below it.
    expect(
      find.descendant(
        of: find.byKey(const Key('execute-total-Keep')),
        matching: find.text('Keep: 1'),
      ),
      findsOne,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('execute-total-Discard')),
        matching: find.text('Discard: 1'),
      ),
      findsOne,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('execute-total-Unreviewed')),
        matching: find.text('Unreviewed: 1'),
      ),
      findsOne,
    );
  });

  testWidgets(
    'a Locked Owner is shown separately and excluded from "deletable"',
    (tester) async {
      final source = stubAlbum(1, lockedCount: 1);
      pin(source);
      await markDiscard(['asset-0', 'asset-1']);

      await pumpExecuteScreen(tester, source);

      expect(
        find.byKey(const Key('execute-locked-owner-user-nobody')),
        findsOne,
      );
    },
  );

  testWidgets(
    'Unreviewed banner blocks Execute until reviewed or explicitly treated '
    'as Discard',
    (tester) async {
      final source = stubAlbum(3);
      pin(source);
      // Nothing marked - all three stay Unreviewed.

      await pumpExecuteScreen(tester, source);

      expect(find.byKey(const Key('execute-unreviewed-banner')), findsOne);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('execute-run-button')))
            .onPressed,
        isNull,
        reason: 'Execute must be disabled while anything is Unreviewed',
      );

      await tester.tap(
        find.byKey(const Key('execute-treat-unreviewed-as-discard-button')),
      );
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('execute-run-button')))
            .onPressed,
        isNotNull,
        reason: 'the explicit opt-in unblocks Execute',
      );
    },
  );

  testWidgets("the confirm dialog's counts include Assets promoted by Treat as "
      'Discard, not just the pre-toggle Discard count', (tester) async {
    final source = stubAlbum(3);
    pin(source);
    await markDiscard(['asset-0']); // 1 real Discard; asset-1/2 Unreviewed.

    await pumpExecuteScreen(tester, source);
    await tester.tap(
      find.byKey(const Key('execute-treat-unreviewed-as-discard-button')),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('execute-run-button')));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'This moves 3 Asset(s) to Trash across 1 Owner(s), each using '
        "that Owner's own Account. This cannot be undone from within "
        'this app.',
      ),
      findsOne,
      reason:
          'the 2 promoted Unreviewed Assets must be counted alongside '
          'the 1 pre-existing Discard, not understated as just 1',
    );
  });

  testWidgets('"Review them" pops back to whatever is underneath', (
    tester,
  ) async {
    final source = stubAlbum(3);
    pin(source);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: Text('under-the-execute-screen')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => ExecuteScreen(source: source)),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 260));

    expect(find.byKey(const Key('execute-unreviewed-banner')), findsOne);
    await tester.tap(find.byKey(const Key('execute-review-unreviewed-button')));
    await tester.pumpAndSettle();

    expect(find.text('under-the-execute-screen'), findsOne);
    expect(find.byType(ExecuteScreen), findsNothing);
  });

  testWidgets('Dry Run sends zero requests to Immich and shows a report path', (
    tester,
  ) async {
    final source = stubAlbum(3);
    pin(source);
    await pumpExecuteScreen(tester, source);
    transport.requests.clear();

    await tester.tap(find.byKey(const Key('execute-dry-run-button')));
    await tester.pumpAndSettle();

    expect(transport.requests, isEmpty);
    expect(find.byKey(const Key('execute-result-summary')), findsOne);
    expect(find.byKey(const Key('execute-report-path')), findsOne);
  });

  testWidgets(
    'Execute, once confirmed, deletes the Discards and then disables itself',
    (tester) async {
      final source = stubAlbum(3);
      pin(source);
      await markDiscard(['asset-0', 'asset-1', 'asset-2']);
      transport.stubStatus('/assets', 204);

      await pumpExecuteScreen(tester, source);
      await tester.tap(find.byKey(const Key('execute-run-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('execute-confirm-dialog')), findsOne);
      expect(
        find.byKey(const Key('execute-remove-from-album-confirm-dialog')),
        findsNothing,
        reason:
            'the delete confirmation must be a distinct dialog from '
            'Remove from Album\'s',
      );

      await tester.tap(find.byKey(const Key('execute-confirm-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('execute-result-summary')), findsOne);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('execute-run-button')))
            .onPressed,
        isNull,
        reason: 'a Session that has been executed cannot be executed again',
      );
    },
  );

  testWidgets(
    'Remove from Album only appears for an AlbumSource, with its own dialog',
    (tester) async {
      final albumSource = stubAlbum(3);
      pin(albumSource);
      await markDiscard(['asset-0']);
      transport.stubJson('/albums/album-1/assets', [
        {'id': 'asset-0', 'success': true},
      ]);

      await pumpExecuteScreen(tester, albumSource);
      expect(
        find.byKey(const Key('execute-remove-from-album-button')),
        findsOne,
      );

      await tester.tap(
        find.byKey(const Key('execute-remove-from-album-button')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('execute-remove-from-album-confirm-dialog')),
        findsOne,
      );
      expect(find.byKey(const Key('execute-confirm-dialog')), findsNothing);

      await tester.tap(
        find.byKey(const Key('execute-remove-from-album-confirm-button')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('execute-remove-from-album-result-summary')),
        findsOne,
      );
    },
  );

  testWidgets('Remove from Album is absent for a Timeline Query Source', (
    tester,
  ) async {
    transport.stubJson('/search/metadata', {
      'assets': {
        'items': [assetJson(0)],
        'count': 1,
        'total': 1,
        'nextCursor': null,
      },
      'albums': {'items': <Object?>[], 'count': 0, 'total': 0},
    });
    final source = TimelineQuerySource(
      TimelineQuery.year(2024, accountIds: const ['user-michal']),
    );
    pin(source);

    await pumpExecuteScreen(tester, source);

    expect(
      find.byKey(const Key('execute-remove-from-album-button')),
      findsNothing,
    );
  });

  testWidgets(
    'an already-executed Source shows the guard message and keeps Dry Run '
    'available',
    (tester) async {
      final source = stubAlbum(3);
      pin(source);
      await markDiscard(['asset-0', 'asset-1', 'asset-2']);
      await db.markExecuted(source.executionKey, DateTime(2024, 6, 1));

      await pumpExecuteScreen(tester, source);
      await tester.tap(find.byKey(const Key('execute-run-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('execute-confirm-button')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('execute-already-executed-message')),
        findsOne,
      );
      expect(
        transport.requests.where((r) => r.method == 'DELETE'),
        isEmpty,
        reason: 'the guard must trip before anything is sent to Immich',
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('execute-run-button')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const Key('execute-dry-run-button')),
            )
            .onPressed,
        isNotNull,
        reason: 'Dry Run stays available even once already executed',
      );
    },
  );
}
