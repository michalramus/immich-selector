import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../accounts/accounts_providers.dart';
import 'marks_service.dart';

part 'marks_providers.g.dart';

@Riverpod(keepAlive: true)
MarksService marksService(Ref ref) {
  final service = MarksService(database: ref.watch(appDatabaseProvider));
  ref.onDispose(service.dispose);
  return service;
}

/// Every Asset's Review State across the whole app — global, not scoped to
/// one Review Session, matching how marks are keyed in the database.
@Riverpod(keepAlive: true)
Stream<Map<String, MarkState>> marks(Ref ref) =>
    ref.watch(marksServiceProvider).watchMarks();
