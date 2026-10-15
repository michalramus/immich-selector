import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/immich/immich_asset.dart';
import 'package:immich_selector/features/execute/execute_plan.dart';
import 'package:immich_selector/features/review/marks_service.dart';
import 'package:immich_selector/features/review/review_set.dart';
import 'package:immich_selector/features/sources/album.dart';

ReviewEntry _entry(
  String assetId, {
  required String ownerId,
  String filename = 'IMG_0001.jpg',
}) => ReviewEntry(
  assetId: assetId,
  ownerId: ownerId,
  viewingAccountId: ownerId,
  filename: filename,
  capturedAt: DateTime(2026, 1, 1),
  mediaType: AssetType.image,
  isStacked: false,
);

void main() {
  test('kept/discarded/unreviewed totals match the Review Set', () {
    final reviewSet = ReviewSet([
      _entry('a1', ownerId: 'owner-1'),
      _entry('a2', ownerId: 'owner-1'),
      _entry('a3', ownerId: 'owner-1'),
    ]);
    final marks = {
      'a1': const MarkState(kept: true, reviewed: true),
      'a2': const MarkState(reviewed: true),
      // a3 left unreviewed
    };

    final plan = buildExecutePlan(
      reviewSet: reviewSet,
      marks: marks,
      accountIdsWithKeys: {'owner-1'},
      ownersForDisplay: const [],
    );

    expect(plan.kept, 1);
    expect(plan.discarded, 1);
    expect(plan.unreviewed, 1);
    expect(plan.locked, 0);
    expect(plan.unreviewedEntries.map((e) => e.assetId), ['a3']);
  });

  test('a Discard whose Owner has no key is Locked, not deletable', () {
    final reviewSet = ReviewSet([
      _entry('a1', ownerId: 'owner-with-key'),
      _entry('a2', ownerId: 'owner-without-key'),
    ]);
    final marks = {
      'a1': const MarkState(reviewed: true),
      'a2': const MarkState(reviewed: true),
    };

    final plan = buildExecutePlan(
      reviewSet: reviewSet,
      marks: marks,
      accountIdsWithKeys: {'owner-with-key'},
      ownersForDisplay: const [],
    );

    expect(plan.locked, 1);
    expect(plan.discarded, 2);
    expect(plan.lockedEntries.map((e) => e.assetId), ['a2']);
    expect(plan.deletableByOwner.keys, ['owner-with-key']);
    expect(plan.deletableByOwner['owner-with-key']!.map((e) => e.assetId), [
      'a1',
    ]);
  });

  test(
    'Locked detection uses accountIdsWithKeys, not an incomplete owners list',
    () {
      // Simulates a Timeline Query Stack-expanded member owned by someone
      // never included in the query's own accountIds (ADR-0005) - that
      // Owner is absent from ownersForDisplay entirely, yet must still be
      // Locked and named by its raw id.
      final reviewSet = ReviewSet([
        _entry('a1', ownerId: 'stack-owner-unknown'),
      ]);
      final marks = {'a1': const MarkState(reviewed: true)};

      final plan = buildExecutePlan(
        reviewSet: reviewSet,
        marks: marks,
        accountIdsWithKeys: const {},
        ownersForDisplay: const [],
      );

      expect(plan.locked, 1);
      expect(plan.owners.single.displayName, 'stack-owner-unknown');
      expect(plan.owners.single.hasAccount, isFalse);
    },
  );

  test('display names come from ownersForDisplay when available', () {
    final reviewSet = ReviewSet([_entry('a1', ownerId: 'owner-1')]);
    final marks = {'a1': const MarkState(reviewed: true)};

    final plan = buildExecutePlan(
      reviewSet: reviewSet,
      marks: marks,
      accountIdsWithKeys: {'owner-1'},
      ownersForDisplay: const [
        Owner(
          id: 'owner-1',
          displayName: 'Alice',
          assetCount: 1,
          hasAccount: true,
        ),
      ],
    );

    expect(plan.owners.single.displayName, 'Alice');
  });

  test('per-Owner breakdown counts each Owner independently', () {
    final reviewSet = ReviewSet([
      _entry('a1', ownerId: 'owner-1'),
      _entry('a2', ownerId: 'owner-1'),
      _entry('a3', ownerId: 'owner-2'),
    ]);
    final marks = {
      'a1': const MarkState(kept: true, reviewed: true),
      'a2': const MarkState(reviewed: true),
      // a3 unreviewed
    };

    final plan = buildExecutePlan(
      reviewSet: reviewSet,
      marks: marks,
      accountIdsWithKeys: {'owner-1', 'owner-2'},
      ownersForDisplay: const [],
    );

    final byId = {for (final o in plan.owners) o.ownerId: o};
    expect(byId['owner-1']!.kept, 1);
    expect(byId['owner-1']!.discarded, 1);
    expect(byId['owner-1']!.unreviewed, 0);
    expect(byId['owner-2']!.unreviewed, 1);
  });

  group('withUnreviewedTreatedAsDiscard', () {
    test(
      'folds Unreviewed entries into Discard, respecting each Owner\'s key',
      () {
        final reviewSet = ReviewSet([
          _entry('a1', ownerId: 'owner-with-key'),
          _entry('a2', ownerId: 'owner-without-key'),
        ]);
        final marks = <String, MarkState>{}; // both left Unreviewed

        final plan = buildExecutePlan(
          reviewSet: reviewSet,
          marks: marks,
          accountIdsWithKeys: {'owner-with-key'},
          ownersForDisplay: const [],
        );
        expect(plan.unreviewed, 2);
        expect(plan.discarded, 0);

        final effective = withUnreviewedTreatedAsDiscard(plan);

        expect(effective.unreviewed, 0);
        expect(effective.unreviewedEntries, isEmpty);
        expect(effective.discarded, 2);
        expect(effective.locked, 1);
        expect(
          effective.deletableByOwner['owner-with-key']!.map((e) => e.assetId),
          ['a1'],
        );
        expect(effective.lockedEntries.map((e) => e.assetId), ['a2']);

        final byId = {for (final o in effective.owners) o.ownerId: o};
        expect(byId['owner-with-key']!.discarded, 1);
        expect(byId['owner-with-key']!.unreviewed, 0);
        expect(byId['owner-without-key']!.discarded, 1);
      },
    );

    test('is a no-op when nothing is Unreviewed', () {
      final reviewSet = ReviewSet([_entry('a1', ownerId: 'owner-1')]);
      final marks = {'a1': const MarkState(kept: true, reviewed: true)};
      final plan = buildExecutePlan(
        reviewSet: reviewSet,
        marks: marks,
        accountIdsWithKeys: {'owner-1'},
        ownersForDisplay: const [],
      );

      expect(withUnreviewedTreatedAsDiscard(plan), same(plan));
    });
  });

  test('an Asset with no mark at all counts as Unreviewed', () {
    final reviewSet = ReviewSet([_entry('a1', ownerId: 'owner-1')]);

    final plan = buildExecutePlan(
      reviewSet: reviewSet,
      marks: const {},
      accountIdsWithKeys: {'owner-1'},
      ownersForDisplay: const [],
    );

    expect(plan.unreviewed, 1);
    expect(plan.hasUnreviewed, isTrue);
  });
}
