import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/features/shortcuts/shortcuts_screen.dart';

void main() {
  testWidgets('lists every shortcut group and entry', (tester) async {
    // ListView only builds what's near the viewport; tall enough (at a 1:1
    // pixel ratio, so physical and logical height match) that every group
    // and entry below is actually in the tree, not just scrolled past.
    tester.view.physicalSize = const Size(800, 5000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: ShortcutsScreen()));

    for (final group in shortcutGroups) {
      expect(find.text(group.title), findsOne);
      for (final entry in group.entries) {
        expect(find.text(entry.keys), findsOne);
        expect(find.text(entry.description), findsOne);
      }
    }
  });
}
