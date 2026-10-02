# Immich Selector

A desktop culling tool for [Immich](https://immich.app): review a set of photos
and videos one by one, mark the ones worth keeping, and trash everything else —
including Assets uploaded by other accounts, which Immich itself will not let you
delete in bulk.

See [`CONTEXT.md`](./CONTEXT.md) for the domain vocabulary, [`docs/adr/`](./docs/adr)
for recorded decisions, and [`docs/specs/`](./docs/specs) for the specification.

## Why it holds several API keys

Immich refuses to delete an Asset the authenticated user does not own — an admin
key cannot do it either. Clearing a shared Album therefore means acting as each
contributing Owner in turn, so this app holds one API key per Account and routes
every deletion to the Account that owns the Asset.

## Requirements

- An Immich server, version **3.2.0 or newer**. Older servers silently ignore the
  search filters this app relies on, so it refuses to connect to them.
- One Immich API key per account whose Assets you want to be able to delete.

## Running it

The Flutter SDK version is pinned with [fvm](https://fvm.app):

```sh
fvm install            # fetches the pinned Flutter version
fvm flutter pub get
fvm dart run build_runner build    # drift and riverpod code generation
fvm flutter run -d macos           # or -d linux, -d windows
```

### Linux prerequisites

macOS and Windows bundle everything they need. Linux pulls two libraries from the
distribution:

```sh
# Debian / Ubuntu
sudo apt install libmpv-dev mpv libsecret-1-0 libsecret-1-dev
```

- **libmpv** backs video playback (`media_kit`).
- **libsecret**, with a running Secret Service implementation such as
  gnome-keyring or KeePassXC, is where API keys are stored. Without it the app
  cannot keep your keys.

## Tests

```sh
fvm flutter test
```

The suite has a single seam: the Immich client is built around an injectable HTTP
transport, and tests inject a fake that serves recorded responses and records the
requests it was handed. Everything above that — Review Sets, marking, the
per-Owner deletion fan-out — runs its real production code. The database is real
SQLite in memory, timing is driven by `fake_async`, and the keychain is stubbed at
`flutter_secure_storage`'s own method channel rather than behind an app-level
abstraction.
