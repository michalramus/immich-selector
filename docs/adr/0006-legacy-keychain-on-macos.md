# macOS stores API keys in the legacy keychain

`flutter_secure_storage` defaults to Apple's data-protection keychain, which in a
sandboxed macOS app requires the **Keychain Sharing** entitlement. That entitlement
requires a provisioning profile, and on a free Apple Developer account Xcode
answers by embedding a machine-specific development profile — so the built app only
launches on the Mac that compiled it. We pass `usesDataProtectionKeychain: false`
on macOS instead, using the legacy keychain, which needs no entitlement and no
provisioning.

## Considered Options

- **Add `keychain-access-groups` and sign with a development certificate**: the
  package's documented default path. Rejected: it made `flutter build macos` fail
  outright here ("Runner has entitlements that require signing with a development
  certificate"), and fixing that would tie every macOS build to one machine and an
  Apple account, for a capability this app has no use for.
- **Store keys somewhere other than the keychain**: rejected outright. An API key
  that can delete photos does not belong in a file this app writes.

## Consequences

Keys live in the older file-based keychain rather than the data-protection one.
This app shares keys with no other app and uses no App Group, so Keychain Sharing
was buying nothing. Switching back later would orphan any keys already stored,
since the two keychains are separate stores — an Account would appear configured
while its key had vanished, which `revalidate` reports as a revoked key.

Only macOS is affected. Linux uses the Secret Service and Windows its credential
store, both unchanged.
