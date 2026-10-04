import 'dart:async';

/// Earns Reviewed for whichever Asset has stayed current for the Dwell
/// period (ADR-0004) — restarted every time the current Asset changes, so a
/// held arrow key leaves everything it passed over Unreviewed.
class DwellTracker {
  DwellTracker({required this.duration, required this.onDwelled});

  final Duration duration;
  final void Function(String assetId) onDwelled;

  Timer? _timer;

  /// Call whenever the current Asset changes, including the first one.
  void currentChangedTo(String assetId) {
    _timer?.cancel();
    _timer = Timer(duration, () => onDwelled(assetId));
  }

  void dispose() => _timer?.cancel();
}
