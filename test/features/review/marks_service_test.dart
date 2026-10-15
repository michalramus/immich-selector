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
    // LIFO: marks.dispose() must run before db.close(), so it's registered
    // second — otherwise its live watchMarks() subscription outlives the
    // connection underneath it.
    addTearDown(() => db.close());
    addTearDown(marks.dispose);
  });

  Future<Map<String, MarkState>> current() => marks.watchMarks().first;

  test('toggleKeep marks Keep and implies Reviewed', () async {
    await marks.toggleKeep('asset-1');

    final mark = (await current())['asset-1']!;
    expect(mark.kept, isTrue);
    expect(mark.reviewed, isTrue);
  });

  test('toggling Keep again clears it but leaves Reviewed true', () async {
    await marks.toggleKeep('asset-1');
    await marks.toggleKeep('asset-1');

    final mark = (await current())['asset-1']!;
    expect(mark.kept, isFalse);
    expect(mark.reviewed, isTrue);
  });

  test('markReviewed does not touch an existing Keep', () async {
    await marks.toggleKeep('asset-1');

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
    await marks.toggleKeep('asset-1');

    await marks.undo();

    final mark = (await current())['asset-1']!;
    expect(mark.kept, isFalse);
    expect(
      mark.reviewed,
      isFalse,
      reason: 'back to fully Unreviewed, not just un-Kept',
    );
  });

  test('two toggleKeep calls then one undo only reverses the second', () async {
    await marks.toggleKeep('asset-1');
    await marks.toggleKeep('asset-1');

    await marks.undo();

    final mark = (await current())['asset-1']!;
    expect(
      mark.kept,
      isTrue,
      reason: 'back to the state after the first toggle',
    );
    expect(mark.reviewed, isTrue);
  });

  test('watchMarks emits updated maps as writes land', () async {
    final expectation = expectLater(
      marks.watchMarks().map((m) => m['asset-1']?.kept),
      emitsInOrder([null, true, false]),
    );
    await Future<void>.delayed(Duration.zero);

    await marks.toggleKeep('asset-1');
    await marks.toggleKeep('asset-1');

    await expectation;
  });

  test('two toggleKeep calls back-to-back toggle on then off, even before the '
      'database write (or its watch stream) has landed', () async {
    // Deliberately not awaited between calls: toggleKeep's own in-memory
    // state must already reflect the first call by the time the second
    // one reads it, rather than racing the drift stream's round trip —
    // see MarksService's class doc for why.
    final first = marks.toggleKeep('asset-1');
    final second = marks.toggleKeep('asset-1');
    await Future.wait([first, second]);

    final mark = (await current())['asset-1']!;
    expect(mark.kept, isFalse, reason: 'two toggles cancel out');
    expect(mark.reviewed, isTrue);
  });

  test(
    'stateOf reflects a write immediately, ahead of watchMarks catching up',
    () async {
      expect(marks.stateOf('asset-1'), MarkState.unreviewed);

      final toggling = marks.toggleKeep('asset-1');
      expect(
        marks.stateOf('asset-1').kept,
        isTrue,
        reason: 'stateOf must not race the DB write/stream round trip',
      );
      await toggling;
    },
  );

  test('setKeptBulk(true) marks every Asset Keep and Reviewed', () async {
    await marks.setKeptBulk(['asset-1', 'asset-2'], kept: true);

    final all = await current();
    expect(all['asset-1']!.kept, isTrue);
    expect(all['asset-1']!.reviewed, isTrue);
    expect(all['asset-2']!.kept, isTrue);
    expect(all['asset-2']!.reviewed, isTrue);
  });

  test(
    'setKeptBulk(false) clears Keep but leaves Reviewed as it was',
    () async {
      await marks.setKeptBulk(['asset-1', 'asset-2'], kept: true);

      await marks.setKeptBulk(['asset-1', 'asset-2'], kept: false);

      final all = await current();
      expect(all['asset-1']!.kept, isFalse);
      expect(
        all['asset-1']!.reviewed,
        isTrue,
        reason: 'becomes Discard, not Unreviewed',
      );
      expect(all['asset-2']!.kept, isFalse);
      expect(all['asset-2']!.reviewed, isTrue);
    },
  );

  test('markSelectionReviewed sets Reviewed without touching Keep', () async {
    await marks.setKeptBulk(['asset-1'], kept: true);

    await marks.markSelectionReviewed(['asset-1', 'asset-2']);

    final all = await current();
    expect(all['asset-1']!.kept, isTrue, reason: 'Keep is untouched by R');
    expect(all['asset-1']!.reviewed, isTrue);
    expect(all['asset-2']!.kept, isFalse);
    expect(all['asset-2']!.reviewed, isTrue);
  });

  test('markSelectionUnreviewed resets fully, clearing Keep too', () async {
    await marks.setKeptBulk(['asset-1'], kept: true);

    await marks.markSelectionUnreviewed(['asset-1', 'asset-2']);

    final all = await current();
    expect(
      all['asset-1']!.kept,
      isFalse,
      reason: 'shift+R forces a genuinely fresh look',
    );
    expect(all['asset-1']!.reviewed, isFalse);
    expect(all['asset-2']!.kept, isFalse);
    expect(all['asset-2']!.reviewed, isFalse);
  });

  test('one undo() call fully reverses a multi-Asset bulk action', () async {
    await marks.setKeptBulk(['asset-1', 'asset-2', 'asset-3'], kept: true);
    expect(marks.canUndo, isTrue);

    await marks.undo();

    final all = await current();
    expect(all['asset-1']?.kept ?? false, isFalse);
    expect(all['asset-1']?.reviewed ?? false, isFalse);
    expect(all['asset-2']?.kept ?? false, isFalse);
    expect(all['asset-2']?.reviewed ?? false, isFalse);
    expect(all['asset-3']?.kept ?? false, isFalse);
    expect(all['asset-3']?.reviewed ?? false, isFalse);
    expect(
      marks.canUndo,
      isFalse,
      reason: 'the whole bulk action was one undo step',
    );
  });

  test('a fresh instance sees already-persisted marks rather than defaulting '
      'everything to Unreviewed', () async {
    await marks.toggleKeep('asset-1');
    await current();

    final freshInstance = MarksService(database: db);
    addTearDown(freshInstance.dispose);
    // Lets the fresh instance's own watchMarks() subscription receive its
    // initial snapshot of what's already in the database.
    await Future<void>.delayed(Duration.zero);

    await freshInstance.toggleKeep('asset-1');

    final mark = (await current())['asset-1']!;
    expect(
      mark.kept,
      isFalse,
      reason: 'a fresh instance should un-Keep an already-Kept Asset, not re-Keep it',
    );
  });
}
