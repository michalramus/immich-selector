import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/cache/cache_providers.dart';
import 'package:immich_selector/core/db/app_database.dart';
import 'package:immich_selector/core/immich/immich_client.dart';
import 'package:immich_selector/features/accounts/accounts_providers.dart';
import 'package:immich_selector/features/execute/execute_providers.dart';
import 'package:immich_selector/features/sources/album.dart';
import 'package:immich_selector/features/sources/source.dart';

import '../../support/fake_keychain.dart';
import '../../support/fake_transport.dart';
import '../../support/in_memory_image_cache.dart';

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

  setUp(() async {
    transport = FakeTransport();
    FakeKeychain.install();
    db = AppDatabase(NativeDatabase.memory());
    reportsDir = await Directory.systemTemp.createTemp('execute_providers_test');
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        immichClientFactoryProvider.overrideWithValue(
          (baseUrl) => ImmichClient(baseUrl: baseUrl, transport: transport),
        ),
        diskImageCacheProvider.overrideWith((ref) async => InMemoryImageCache()),
        executeReportsDirectoryProvider.overrideWith((ref) async => reportsDir),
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

  Map<String, Object?> assetJson(int index) => {
    'id': 'asset-$index',
    'ownerId': 'user-michal',
    'originalFileName': 'asset-$index.jpg',
    'fileCreatedAt': DateTime(2024, 1, index + 1).toIso8601String(),
    'type': 'IMAGE',
  };

  Source stubAlbum(int count, {String albumId = 'album-1'}) {
    transport.stubJson('/search/metadata', {
      'assets': {
        'items': List.generate(count, assetJson),
        'count': count,
        'total': count,
        'nextCursor': null,
      },
      'albums': {'items': <Object?>[], 'count': 0, 'total': 0},
    });
    return AlbumSource(
      Album(
        id: albumId,
        name: 'Test Album',
        assetCount: count,
        createdAt: DateTime(2024),
        updatedAt: DateTime(2024),
        viewingAccountId: 'user-michal',
        owners: const [owner],
      ),
    );
  }

  test(
    'executePlanProvider wires the Review Set, marks and known-keyed '
    'Accounts into buildExecutePlan',
    () async {
      final source = stubAlbum(3);

      final plan = await container.read(executePlanProvider(source).future);

      // Nothing has been marked, so every Asset is still Unreviewed - this
      // alone proves the provider carried the real Review Set and the real
      // (empty) marks map through, not a stub.
      expect(plan.kept, 0);
      expect(plan.discarded, 0);
      expect(plan.unreviewed, 3);
      expect(plan.locked, 0);
      expect(plan.owners.single.ownerId, 'user-michal');
      expect(plan.owners.single.hasAccount, isTrue);
    },
  );

  test(
    'accountIdsWithKeysProvider reflects the Accounts this app holds a key for',
    () async {
      final ids = await container.read(accountIdsWithKeysProvider.future);
      expect(ids, {'user-michal'});
    },
  );

  test('runDryRun succeeds and sends zero requests to Immich', () async {
    final source = stubAlbum(3);
    // executeRunControllerProvider is autoDispose: without a persistent
    // listener, it can dispose itself mid-await and silently restart,
    // throwing when a later `state =` runs against the disposed Ref. Pin it
    // the same way the real Execute screen's `ref.watch` would for as long
    // as it's on screen (see review_session_controller_test.dart's `pin`).
    container.listen(executeRunControllerProvider(source), (_, _) {});
    await container.read(executePlanProvider(source).future);
    transport.requests.clear();

    final notifier = container.read(executeRunControllerProvider(source).notifier);
    await notifier.runDryRun();

    final phase = container.read(executeRunControllerProvider(source));
    expect(phase, isA<ExecuteRunSucceeded>());
    expect((phase as ExecuteRunSucceeded).result.dryRun, isTrue);
    expect(
      transport.requests,
      isEmpty,
      reason: 'a dry run must never send a delete to Immich',
    );
  });

  test(
    'runReal on an already-executed Source lands in ExecuteRunAlreadyExecuted, '
    'distinct from a generic failure',
    () async {
      final source = stubAlbum(3);
      container.listen(executeRunControllerProvider(source), (_, _) {});
      final executedAt = DateTime(2024, 6, 1);
      await db.markExecuted(source.executionKey, executedAt);

      final notifier = container.read(executeRunControllerProvider(source).notifier);
      await notifier.runReal(treatUnreviewedAsDiscard: true);

      final phase = container.read(executeRunControllerProvider(source));
      expect(phase, isA<ExecuteRunAlreadyExecuted>());
      expect((phase as ExecuteRunAlreadyExecuted).executedAt, executedAt);
      expect(
        transport.requests.where((r) => r.method == 'DELETE'),
        isEmpty,
        reason: 'the already-executed guard must trip before anything is sent',
      );
    },
  );

  test(
    'a provider throwing before service.run() is called still lands in '
    'ExecuteRunFailed, not an uncaught error',
    () async {
      // A deliberately unconfigured server - executeServiceProvider's own
      // "No server configured" StateError is read inside _run's try block
      // (ahead of reviewSessionProvider, which is never reached here), so
      // this exercises the real throw this fix guards against rather than a
      // synthetic one.
      final freshDb = AppDatabase(NativeDatabase.memory());
      addTearDown(freshDb.close);
      final freshContainer = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(freshDb),
          immichClientFactoryProvider.overrideWithValue(
            (baseUrl) => ImmichClient(baseUrl: baseUrl, transport: transport),
          ),
          diskImageCacheProvider.overrideWith((ref) async => InMemoryImageCache()),
        ],
      );
      addTearDown(freshContainer.dispose);

      final source = AlbumSource(
        Album(
          id: 'album-unconfigured',
          name: 'Unconfigured',
          assetCount: 0,
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
          viewingAccountId: 'user-michal',
          owners: const [owner],
        ),
      );
      freshContainer.listen(executeRunControllerProvider(source), (_, _) {});

      final notifier = freshContainer.read(
        executeRunControllerProvider(source).notifier,
      );
      await notifier.runDryRun();

      expect(
        freshContainer.read(executeRunControllerProvider(source)),
        isA<ExecuteRunFailed>(),
      );
    },
  );
}
