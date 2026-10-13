import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/db/app_database.dart';
import 'package:immich_selector/features/accounts/accounts_providers.dart';
import 'package:immich_selector/features/review/video_providers.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
  });

  tearDown(() {
    container.dispose();
    db.close();
  });

  group('videoMutedSettingProvider', () {
    test(
      'a fresh read is unresolved - this is the race videoPlaybackFactoryProvider '
      'cannot await itself, since the Review screen builds it synchronously',
      () async {
        await db.setDefaultMuted(false);

        // Reading before anything has awaited videoMutedSettingProvider's
        // own Future: drift answers via a microtask even for an in-memory
        // database, so this is loading, not the Reviewer's real setting.
        expect(container.read(videoMutedSettingProvider).value, isNull);
      },
    );

    test(
      'once awaited - as main() now does before the first frame - the real '
      'configured value is reliably available synchronously afterwards',
      () async {
        await db.setDefaultMuted(false);

        final resolved = await container.read(
          videoMutedSettingProvider.future,
        );

        expect(resolved, isFalse);
        expect(container.read(videoMutedSettingProvider).value, isFalse);
      },
    );

    test('awaiting before a preference was ever set resolves to null, not '
        'a default - defaultVideoMuted is applied by videoPlaybackFactoryProvider, '
        'not baked into the setting itself', () async {
      final resolved = await container.read(videoMutedSettingProvider.future);

      expect(resolved, isNull);
    });
  });
}
