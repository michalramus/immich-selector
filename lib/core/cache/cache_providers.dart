import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../features/accounts/accounts_providers.dart';
import 'disk_image_cache.dart';

part 'cache_providers.g.dart';

/// Used when the Reviewer has never set a budget.
const defaultCacheBudgetBytes = 2 * 1024 * 1024 * 1024;

@Riverpod(keepAlive: true)
Future<DiskImageCache> diskImageCache(Ref ref) async {
  final db = ref.watch(appDatabaseProvider);
  final budget = await db.cacheBudgetBytes() ?? defaultCacheBudgetBytes;
  final supportDir = await getApplicationCacheDirectory();
  return DiskImageCache(
    directory: Directory('${supportDir.path}/images'),
    budgetBytes: budget,
  );
}

/// The Reviewer's configured cache budget, or null to use
/// [defaultCacheBudgetBytes]. Read by the settings screen, separately from
/// [diskImageCacheProvider] itself so showing the current value never has to
/// touch the filesystem.
@riverpod
Future<int?> cacheBudgetBytes(Ref ref) =>
    ref.watch(appDatabaseProvider).cacheBudgetBytes();
