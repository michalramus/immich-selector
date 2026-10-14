import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import 'features/accounts/accounts_screen.dart';
import 'features/review/sessions_screen.dart';
import 'features/review/video_providers.dart';
import 'features/shortcuts/shortcuts_screen.dart';
import 'features/sources/album_browser_screen.dart';
import 'features/sources/query_builder_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Video review needs libmpv up before any player is built.
  MediaKit.ensureInitialized();

  final container = ProviderContainer();
  // Resolves the Reviewer's configured mute default before the first frame,
  // so videoPlaybackFactoryProvider's own read of it is never racing the
  // drift read that backs it — landing on the very first video of a cold
  // start must honour the real setting, not fall back to defaultVideoMuted
  // just because the DB hadn't answered yet.
  await container.read(videoMutedSettingProvider.future);

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const ImmichSelectorApp(),
    ),
  );
}

class ImmichSelectorApp extends StatelessWidget {
  const ImmichSelectorApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Immich Selector',
    theme: ThemeData(
      colorSchemeSeed: Colors.indigo,
      brightness: Brightness.light,
    ),
    darkTheme: ThemeData(
      colorSchemeSeed: Colors.indigo,
      brightness: Brightness.dark,
    ),
    home: const _HomeShell(),
  );
}

/// Switches between Settings (Accounts, cache and playback), the Album
/// browser and the keyboard-shortcuts reference.
///
/// No router: the app has only a few top-level destinations, so a plain
/// index-switched body is simpler than wiring one up for its own sake.
class _HomeShell extends StatefulWidget {
  const _HomeShell();

  @override
  State<_HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<_HomeShell> {
  // Sessions first: "Open Review Sessions are listed on launch" (#9) - it's
  // what a Reviewer returning to a multi-evening cull wants to land on.
  int _index = 0;

  static const _destinations = [
    NavigationRailDestination(
      icon: Icon(Icons.list_alt_outlined),
      label: Text('Sessions'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.photo_album_outlined),
      label: Text('Albums'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.filter_alt_outlined),
      label: Text('Timeline Query'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.settings_outlined),
      label: Text('Settings'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.keyboard_outlined),
      label: Text('Shortcuts'),
    ),
  ];

  static const _screens = [
    SessionsScreen(),
    AlbumBrowserScreen(),
    QueryBuilderScreen(),
    AccountsScreen(),
    ShortcutsScreen(),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Row(
      children: [
        NavigationRail(
          selectedIndex: _index,
          labelType: NavigationRailLabelType.all,
          onDestinationSelected: (index) => setState(() => _index = index),
          destinations: _destinations,
        ),
        const VerticalDivider(width: 1),
        Expanded(child: _screens[_index]),
      ],
    ),
  );
}
