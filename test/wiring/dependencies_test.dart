import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/db/app_database.dart';
import 'package:immich_selector/features/accounts/accounts_providers.dart';
import 'package:media_kit/media_kit.dart';

/// Proves the three load-bearing packages are wired, so a dependency that fails
/// to resolve or generate is caught here rather than in a feature's tests.
void main() {
  test('riverpod codegen produces usable providers', () {
    // Overriding bypasses the provider's own dispose, so close it here.
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);

    expect(container.read(accountsServiceProvider), isNotNull);
  });

  test('drift opens a database and applies the schema', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    expect(await db.allAccounts(), isEmpty);
    expect(db.schemaVersion, 2);
  });

  test('media_kit can describe a remote asset with auth headers', () {
    // Immich authenticates by header only, so the player must carry them.
    final media = Media(
      'https://immich.example/api/assets/abc/video/playback',
      httpHeaders: const {'x-api-key': 'secret'},
    );

    expect(media.httpHeaders, containsPair('x-api-key', 'secret'));
  });
}
