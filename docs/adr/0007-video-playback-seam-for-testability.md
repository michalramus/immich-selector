# A `VideoPlayback` seam around media_kit, for testability

ADR-0001 chose media_kit for video so this app could decode and seek large
originals well. Its `Player` talks to libmpv over FFI, not a Flutter method
channel — unlike `flutter_secure_storage`, whose channel `flutter_test` can
mock, which is why `ApiKeyStore` (ADR-0006) needed no app-level abstraction
at all. Constructing a real `Player` requires `Mpv.framework` to be present,
which only exists inside a built app bundle: confirmed by trying it under
`flutter test`, which throws immediately —

```
Exception: Cannot find Mpv.framework/Mpv. Please ensure it's presence in the
Frameworks folder of the application.
```

#6 requires a test proving `space` marks a video Keep without ever touching
playback. That test cannot run against a real `Player` under any circumstance,
in this repository or any other Flutter desktop app using media_kit.

We introduce `VideoPlayback` (`features/review/video_playback.dart`): an
interface covering exactly what the Review screen needs — open, play/pause,
seek, position/duration streams, and the widget that renders the picture.
`MediaKitVideoPlayback` is the production implementation; a `FakeVideoPlayback`
in tests records what it was asked to do, with no native player behind it.
`ReviewSession`'s own `VideoPlaybackFactory` provider is what tests override.

## Considered Options

- **No abstraction, test only the surrounding code**: rejected. There would be
  no way to land on a video Asset in a widget test at all — the moment a
  `Player` is constructed, the test process throws — so `space`'s behaviour on
  a video would be asserted nowhere, contradicting the spec's own testing
  decision that the keymap is exercised through real key events.
- **Integration tests only, against a built app**: would prove playback works,
  but not the specific thing #6's acceptance criteria call out — that `space`
  never reaches playback — without running the whole opt-in Immich-backed
  integration suite for what is otherwise a pure keymap-routing question.

## Consequences

This is the one deliberate exception to "no abstraction exists for the sake
of testing" (see the spec's Testing Decisions): the HTTP transport seam exists
because Immich's request shape is itself worth asserting on; this one exists
because the native boundary is simply unreachable from `flutter_test`, with no
equivalent of the method-channel mocking trick available. `MediaKitVideoPlayback`
itself — the two-line wrapper calling into `Player` — is therefore the one
piece of this feature with no automated coverage; it is as thin as the
interface allows, specifically so there is as little as possible left
unverified there.
