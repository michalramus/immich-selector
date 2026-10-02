# Flutter with media_kit for the desktop app

This is a keyboard-driven culling tool that must decode large images quickly and
scrub video frame-accurately on macOS, Linux and Windows. We chose Flutter with
**media_kit** (libmpv) for playback, deliberately ruling out web technology:
Electron was excluded outright, and SwiftUI — the strongest option on performance
— would have locked the tool to macOS.

## Considered Options

- **SwiftUI + AVKit**: best native performance and the least work for video, but
  macOS only.
- **Rust + egui/iced**: cross-platform and fast, but video playback would be
  hand-rolled, which is most of the work in a culling tool.
- **Flutter + `video_player`**: the obvious Flutter choice, but its macOS
  implementation is barely maintained and its API cannot carry the `x-api-key`
  header Immich requires.

## Consequences

Linux carries system dependencies the other platforms do not: `libmpv-dev` and
`mpv` for media_kit, and `libsecret` for Keychain-equivalent storage. macOS and
Windows bundle their playback libraries. Linux packaging must document these.
