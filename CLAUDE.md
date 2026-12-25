# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

TabExtend turns a tablet into a wireless extended monitor for a Linux desktop. A Rust host creates a virtual monitor, encodes it as H.264 and streams it over TLS; a native tablet app (Kotlin in `android/`, Swift in `ios/`) decodes it and sends touch, pen, mouse and keyboard input back.

## Commands

### Host (Rust, Linux only except `core`)

```sh
cargo test -p tabextend-core                  # pure logic, no system libraries, runs anywhere
cargo test --workspace                        # needs GStreamer, GTK 4 and libadwaita
cargo test -p tabextend-core known_bytes      # tests whose name contains "known_bytes"
cargo test -p tabextend-host --test end_to_end pairs_streams   # one end-to-end test
cargo fmt --all --check
cargo clippy --workspace --all-targets -- -D warnings
cargo deny check                              # advisories, licenses, sources
shellcheck scripts/*.sh data/install.sh tests/desktops/*.sh tests/desktops/*/session.sh
```

`.github/workflows/ci.yml` lists the Ubuntu packages to install; `docs/setup.md` covers other distributions. Tests marked `#[ignore]` need a real desktop or PipeWire. `tests/desktops/run.sh sway` runs the real-desktop test headless in Podman, as CI does; the Hyprland and KDE variants also need a Mesa GPU.

```sh
cargo run -p tabextend-host -- doctor               # check this machine: encoders, portals
cargo run -p tabextend-host -- pair --test-pattern  # stream without a desktop session
cargo run -p tabextend-app                          # the GTK app
```

### Android (from `android/`, JDK 21 and the Android SDK)

```sh
./gradlew testDebugUnitTest lintDebug assembleDebug
./gradlew testDebugUnitTest --tests '*ProtocolTest'
```

### iPadOS and iOS (macOS with Xcode, version 26 or later)

```sh
swift test --package-path ios/TabExtendKit                        # logic and networking, no simulator
swift test --package-path ios/TabExtendKit --filter ProtocolTests
xcodebuild test -project ios/TabExtend.xcodeproj -scheme TabExtend \
  -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)'   # or an iPhone, e.g. name=iPhone 17e
ios/testhost/run.sh start    # test-pattern host in a Colima VM, at 127.0.0.1:47420 for the simulator
```

`ios/TabExtend.xcodeproj` is generated from `ios/project.yml` and committed. Change `project.yml`, then run `xcodegen generate` in `ios/`; edits made to the project file are lost. One app serves iPad and iPhone: check layout changes on both. CI does not build `ios/`.

## Architecture

`docs/architecture.md` has diagrams of every flow. The parts that span several files:

- **Decisions in `crates/core`, I/O in `crates/host`.** Logic that decides something takes plain values and lives in `core` with unit tests; `host` gathers facts and passes them in. `crates/app` (GTK) and the `tabextend` CLI are thin front ends that both start the host through `runner.rs`.
- **Three capture backends behind one trait.** `CaptureBackend` in `capture.rs` supplies both the frames and the place input goes. `runner.rs` picks one: the test pattern, `wlroots.rs` for Sway and Hyprland (which drives the compositor directly), or the desktop portal with libei input for GNOME and KDE.
- **The protocol exists three times:** `crates/core/src/protocol.rs` (the reference), `Protocol.kt` and `ios/TabExtendKit/Sources/TabExtendKit/Protocol.swift`. Pairing links and codes (`pairing.rs`, `Pairing*.kt`, `Pairing.swift`) are mirrored the same way. Change all three together, along with the known-byte and known-code tests that pin them to each other.
- **Trust is by pinned certificate, with no CA.** The host accepts any client certificate in the TLS handshake (`tls.rs`), then `server.rs` checks its fingerprint against the paired list before sending anything. The tablet pins the host's fingerprint. In pairing by code neither side knows the other's key yet, so the 6-digit code covers both fingerprints.
- **Latency decides the video design.** There are no B-frames and one reference frame, `h264.rs` rewrites the SPS so decoders hold nothing back, and the send queue is 3 frames. When it fills, `FrameGate` in `stream.rs` drops everything up to the next keyframe, because delta frames after a gap cannot be decoded. Tablets follow the same rule: skip to a keyframe after a loss, and drop sound rather than let it lag. `docs/video-pipeline.md` has the reasons and measurements.
- **The tablet chooses the stream size** and sends it in `Hello`; the host may only shrink it. Input positions are fractions of the stream, and `input.rs` clips them to the virtual monitor and releases everything held on disconnect.

## Rules

- Nothing is hardcoded to one machine: no fixed GPU, encoder, resolution or tablet model. Detect at runtime and let the user override.
- `docs/security.md` is binding. A change that weakens one of its requirements must say so in the pull request.
- Everything a peer sends is untrusted. Check sizes against the per-tag limit before allocating, and never panic or crash while parsing.
- GitHub Actions are pinned to commit SHAs. Rust dependencies must come from crates.io with a license that `deny.toml` allows.

## Outdated docs

`docs/development.md` predates the tablet apps, and `docs/PRD.md` still lists KDE and iPad as non-goals. Where they disagree with `docs/architecture.md` or the code, trust the latter.
