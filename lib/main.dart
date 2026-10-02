import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import 'features/accounts/accounts_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Video review needs libmpv up before any player is built.
  MediaKit.ensureInitialized();
  runApp(const ProviderScope(child: ImmichSelectorApp()));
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
    home: const AccountsScreen(),
  );
}
