import 'package:flutter/material.dart';

/// One shortcut: the keys that trigger it, and what it does.
class ShortcutEntry {
  const ShortcutEntry(this.keys, this.description);

  final String keys;
  final String description;
}

/// One section of [ShortcutEntry]s under a heading.
class ShortcutGroup {
  const ShortcutGroup(this.title, this.entries);

  final String title;
  final List<ShortcutEntry> entries;
}

/// Every keyboard and mouse shortcut the Review screen responds to (#5),
/// grouped the way they're described in the app's own docs.
///
/// Hand-written rather than derived from the `CallbackShortcuts` bindings
/// themselves: those live in `review_screen.dart`'s private widget state and
/// are keyed on notifier methods, not on a human-readable description, so
/// there's nothing worth generating this from — keep this list in sync by
/// hand whenever a binding there changes.
const shortcutGroups = [
  ShortcutGroup('Navigation', [
    ShortcutEntry('→ / ←', 'Move to the next / previous Asset'),
    ShortcutEntry('G', 'Toggle between the viewer and the grid'),
    ShortcutEntry('N', 'Jump to the next Unreviewed Asset'),
    ShortcutEntry('I', 'Toggle the Asset info panel'),
    ShortcutEntry('Cmd + ↵', 'Open Execute'),
  ]),
  ShortcutGroup('Selection', [
    ShortcutEntry('Shift + → / ←', 'Extend the selection by one Asset'),
    ShortcutEntry('Cmd + Click', 'Add or remove one Asset from the selection'),
    ShortcutEntry('Cmd + A', 'Select every Asset in the Review Set'),
    ShortcutEntry(
      'Click / drag in the grid',
      'Select one Asset, or rubber-band select a block of them',
    ),
    ShortcutEntry('Click a filmstrip thumbnail', 'Jump straight to that Asset'),
  ]),
  ShortcutGroup('Marking', [
    ShortcutEntry(
      'Space',
      'Mark the selection Keep; press again on an all-Keep selection to clear it',
    ),
    ShortcutEntry('R', 'Mark the selection Reviewed, Keep unchanged'),
    ShortcutEntry('Shift + R', 'Reset the selection fully to Unreviewed'),
    ShortcutEntry('Cmd + Z', 'Undo the last mark or bulk action'),
    ShortcutEntry(
      'Right-click an Asset',
      'Open a menu with the same marking actions',
    ),
  ]),
  ShortcutGroup('View', [
    ShortcutEntry('= / -', 'Zoom in / out'),
    ShortcutEntry('0', 'Reset zoom to fit the window'),
    ShortcutEntry('1', 'Zoom to a fixed closer-look level'),
  ]),
  ShortcutGroup('Video', [
    ShortcutEntry('K', 'Pause / resume playback'),
    ShortcutEntry('J / L', 'Scrub backwards / forwards'),
    ShortcutEntry('M', 'Mute / unmute'),
    ShortcutEntry(
      'Drag the scrub bar',
      'Seek to any point, shown with elapsed and total time',
    ),
    ShortcutEntry(
      'On-screen transport buttons',
      'Mouse equivalents of K/J/L/M, below the scrub bar',
    ),
  ]),
];

/// A static reference for every Review screen shortcut — nothing here reads
/// or writes any Review Session, so it carries no state of its own.
class ShortcutsScreen extends StatelessWidget {
  const ShortcutsScreen({super.key});

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      for (final group in shortcutGroups) ...[
        Padding(
          padding: const EdgeInsets.only(bottom: 8, top: 16),
          child: Text(
            group.title,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        for (final entry in group.entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 220, child: _KeyChip(entry.keys)),
                Expanded(child: Text(entry.description)),
              ],
            ),
          ),
      ],
    ],
  );
}

class _KeyChip extends StatelessWidget {
  const _KeyChip(this.keys);

  final String keys;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(keys, style: const TextStyle(fontFamily: 'monospace')),
  );
}
