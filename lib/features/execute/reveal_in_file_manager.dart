import 'dart:io';

/// Opens the OS file manager at [path] - macOS Finder selects the file
/// itself; Linux/Windows have no reliable "select" equivalent via a plain
/// shell command, so they open its containing folder instead.
///
/// Not behind a testing seam: shelling out to a real file manager isn't
/// something this project fakes (Testing Decisions, spec 0001 - "No other
/// production abstraction exists for the sake of testing"). Failures
/// (`Process.run` throwing, no file manager installed) are swallowed - this
/// is a convenience button, never a correctness path.
Future<void> revealInFileManager(String path) async {
  try {
    if (Platform.isMacOS) {
      await Process.run('open', ['-R', path]);
    } else if (Platform.isWindows) {
      await Process.run('explorer', ['/select,$path']);
    } else if (Platform.isLinux) {
      await Process.run('xdg-open', [File(path).parent.path]);
    }
  } catch (_) {
    // Best-effort only - see the doc comment above.
  }
}
