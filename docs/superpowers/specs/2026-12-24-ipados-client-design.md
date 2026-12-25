# iPadOS client: design

Approved 2026-12-24.

## Intent

A native iPadOS app that does what the Android app in `android/` does: it
turns an iPad into a second screen for a Linux computer running TabExtend.

## Goals and non-goals

- Feature parity with the Android app: pairing by QR code, pasted or opened
  `tabextend://` link and 6-digit code; finding computers with Bonjour
  (`_tabextend._tcp`), including a paired computer that changed address;
  automatic reconnect; sound; settings; stats.
- Input: multi-touch, Apple Pencil (as a pointer with hover and palm
  rejection, as the Android pen does), trackpad, mouse and hardware keyboard.
  Shortcuts iPadOS reserves (for example Cmd-Tab) stay on the iPad.
- Same security rules as `docs/security.md`: TLS 1.3 only, ALPN
  `tabextend/1`, both certificates pinned, the client key never leaves the
  device, links opened from outside the app need confirmation, all input
  from the network is size-limited and parsed without crashing.
- Not goals: extending a Mac, iPhone support, App Store release, pen
  pressure (the protocol has none), changes to the protocol.
- The Linux host should not change. If testing shows it must, say why in the
  pull request.

## Constraints

- iPadOS 26 or later. No paid Apple Developer membership: nothing may need a
  restricted entitlement (Bonjour browsing only needs `NSBonjourServices`
  and the local network usage text).
- The owner has no Linux computer. Testing uses `tabextend ... --test-pattern`
  in a Linux VM on the Mac.
- GPL-3.0-or-later, like the rest of the repository.

## Approaches

1. **SwiftUI with Apple frameworks only (chosen).** The protocol is written a
   third time, in Swift, and pinned to the same known bytes as the Rust and
   Kotlin tests.
2. **Share `crates/core` through a Rust FFI.** One copy of the protocol, but
   cross-compiled libraries and bindings make the build much more complex.
3. A browser client was not considered further: native code was asked for.

## Parts

In a new `ios/` directory.

| Part | Uses | Mirrors (Android) |
|------|------|-------------------|
| Protocol, pairing code, pairing link, stream size, input mapping | a local Swift package with no UI, tested with `swift test` | `Protocol.kt`, `PairingCode.kt`, `Pairing.kt`, `StreamSize.kt`, `InputTranslator.kt` |
| Connection and reconnect | Network.framework (`NWConnection`, custom verify block) | `StreamSession.kt`, `Tls.kt` |
| Client key and self-signed certificate | Keychain / Secure Enclave P-256; software key where there is no Enclave (simulator) | Android Keystore |
| Video | H.264 Annex B to `CMSampleBuffer`, `AVSampleBufferDisplayLayer` or VideoToolbox, shown immediately; request a keyframe after a loss | `VideoDecoder.kt` |
| Sound | `AVAudioEngine`, 48 kHz stereo S16, drop rather than lag | `AudioPlayer.kt` |
| Discovery | `NWBrowser` | `Discovery.kt` |
| Keyboard | HID usage codes mapped to Linux evdev codes | `KeyEvent.scanCode` |
| Screens | SwiftUI; idle timer off and system bars hidden while streaming | `Screens.kt`, `MainActivity.kt` |

iOS has no API that issues a certificate. Writing the small DER encoding by
hand or using Apple's `swift-certificates` package is the builder's call.

The app is suspended in the background, so it disconnects and reconnects on
return. The host keeps the monitor for 10 seconds.

## Testing

- `swift test` for the package, including the known-byte vectors from
  `crates/core/src/protocol.rs` and the pairing vectors.
- Simulator against the test-pattern host: pair by link and by code, see the
  picture, reconnect after a host restart, send input (the test pattern
  records it).
- A real iPad is needed to check Pencil, camera, sound latency and frame
  rate. State in the pull request what was not checked.

## Left to the builder

Project layout inside `ios/` (prefer a committed Xcode project that needs no
extra generator), app icon, wording, and a short `docs/` page on building and
installing with a free Apple ID.

## 2026-12-25: iPhone

The same app now runs on iPhone (iOS 26 or later), with no new features. On a
phone the picture keeps clear of the Dynamic Island or notch (the rule, and the
Home-button exception, are in `Geometry.swift`), the monitor reports about 153
points per inch instead of 132, and a change of size during pairing no longer
reconnects.
