import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/db/app_database.dart';
import 'package:immich_selector/features/review/marks_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late MarksService marks;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    marks = MarksService(database: db);
  });
  tearDown(() => db.close());

  Future<Map<String, MarkState>> current() => marks.watchMarks().first;

  test('toggleKeep marks Keep and implies Reviewed', () async {
    await marks.toggleKeep('asset-1', MarkState.unreviewed);

    final mark = (await current())['asset-1']!;
    expect(mark.kept, isTrue);
    expect(mark.reviewed, isTrue);
  });

  test('toggling Keep again clears it but leaves Reviewed true', () async {
    await marks.toggleKeep('asset-1', MarkState.unreviewed);
    final afterFirst = (await current())['asset-1']!;

    await marks.toggleKeep('asset-1', afterFirst);
    final afterSecond = (await current())['asset-1']!;

    expect(afterSecond.kept, isFalse);
    expect(afterSecond.reviewed, isTrue);
  });

  test('markReviewed does not touch an existing Keep', () async {
    await marks.toggleKeep('asset-1', MarkState.unreviewed);

    await marks.markReviewed('asset-1');

    final mark = (await current())['asset-1']!;
    expect(mark.kept, isTrue);
    expect(mark.reviewed, isTrue);
  });

  test('undo with an empty stack is a no-op', () async {
    await marks.undo();

    expect(await current(), isEmpty);
    expect(marks.canUndo, isFalse);
  });

  test('undo after one toggleKeep restores the exact prior state', () async {
    await marks.toggleKeep('asset-1', MarkState.unreviewed);

    await marks.undo();

    final mark = (await current())['asset-1']!;
    expect(mark.kept, isFalse);
    expect(mark.reviewed, isFalse, reason: 'back to fully Unreviewed, not just un-Kept');
  });

  test('two toggleKeep calls then one undo only reverses the second', () async {
    await marks.toggleKeep('asset-1', MarkState.unreviewed);
    final afterFirst = (await current())['asset-1']!;
    await marks.toggleKeep('asset-1', afterFirst);

    await marks.undo();

    final mark = (await current())['asset-1']!;
    expect(mark.kept, isTrue, reason: 'back to the state after the first toggle');
    expect(mark.reviewed, isTrue);
  });

  test('watchMarks emits updated maps as writes land', () async {
    final expectation = expectLater(
      marks.watchMarks().map((m) => m['asset-1']?.kept),
      emitsInOrder([null, true, false]),
    );
    await Future<void>.delayed(Duration.zero);

    await marks.toggleKeep('asset-1', MarkState.unreviewed);
    final afterFirst = (await current())['asset-1']!;
    await marks.toggleKeep('asset-1', afterFirst);

    await expectation;
  });
}
