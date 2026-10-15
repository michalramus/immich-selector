import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/features/review/dwell_tracker.dart';

void main() {
  const duration = Duration(milliseconds: 250);

  test('fires onDwelled once the Dwell period elapses', () {
    fakeAsync((async) {
      final dwelled = <String>[];
      final tracker = DwellTracker(duration: duration, onDwelled: dwelled.add);

      tracker.currentChangedTo('asset-1');
      async.elapse(duration);

      expect(dwelled, ['asset-1']);
    });
  });

  test('restarting before the period elapses cancels the earlier Asset', () {
    fakeAsync((async) {
      final dwelled = <String>[];
      final tracker = DwellTracker(duration: duration, onDwelled: dwelled.add);

      tracker.currentChangedTo('asset-1');
      async.elapse(duration ~/ 2);
      tracker.currentChangedTo('asset-2');
      async.elapse(duration ~/ 2);

      expect(
        dwelled,
        isEmpty,
        reason: 'asset-1 never stayed current long enough',
      );

      async.elapse(duration ~/ 2);
      expect(dwelled, ['asset-2']);
    });
  });

  test('a long held run leaves every intermediate Asset un-dwelled', () {
    fakeAsync((async) {
      final dwelled = <String>[];
      final tracker = DwellTracker(duration: duration, onDwelled: dwelled.add);

      for (var i = 0; i < 50; i++) {
        tracker.currentChangedTo('asset-$i');
        async.elapse(const Duration(milliseconds: 5));
      }

      expect(dwelled, isEmpty);
    });
  });

  test('dispose cancels a pending timer', () {
    fakeAsync((async) {
      final dwelled = <String>[];
      final tracker = DwellTracker(duration: duration, onDwelled: dwelled.add);
      tracker.currentChangedTo('asset-1');
      tracker.dispose();
      async.elapse(duration);
      expect(dwelled, isEmpty);
    });
  });
}
