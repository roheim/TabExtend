import SwiftUI
import TabExtendKit

/// The picture underneath, and the screens on top while not streaming.
struct RootView: View {
    @Bindable var model: AppModel

    private var streaming: Bool { model.screen == .streaming }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Black shows around the picture where a phone keeps it clear of
            // the Dynamic Island.
            Color.black.ignoresSafeArea()
            GeometryReader { space in
                let safe = space.safeAreaInsets
                let keep = pictureInsets(phone: isPhone, top: safe.top, left: safe.leading, right: safe.trailing)
                StreamView(view: model.streamView)
                    .padding(EdgeInsets(top: keep.top, leading: keep.left, bottom: 0, trailing: keep.right))
                    .ignoresSafeArea()
            }
            if streaming {
                if model.showStats {
                    Text(model.stats)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(6)
                        .background(.black.opacity(0.5))
                        .allowsHitTesting(false)
                }
            } else {
                Group {
                    switch model.screen {
                    case .pairing: PairingScreen(model: model)
                    case .home: HomeScreen(model: model)
                    case .settings: SettingsScreen(model: model)
                    case .streaming: EmptyView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemGroupedBackground).ignoresSafeArea())
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.screen)
        .statusBarHidden(streaming)
        .persistentSystemOverlays(streaming ? .hidden : .automatic)
        .defersSystemGestures(on: streaming ? .all : [])
        .fullScreenCover(isPresented: $model.scanning) {
            ZStack(alignment: .topLeading) {
                ScannerView { model.scanned($0) }.ignoresSafeArea()
                Button("Cancel") { model.scanning = false }
                    .buttonStyle(.glass)
                    .padding()
            }
        }
        .alert("Pair with this computer?", isPresented: linkPresented, presenting: model.linkToConfirm) { _ in
            Button("Pair") { model.confirmLink() }
            Button("Cancel", role: .cancel) { model.cancelLink() }
        } message: { link in
            Text(linkWarning(link))
        }
    }

    private var linkPresented: Binding<Bool> {
        Binding(get: { model.linkToConfirm != nil }, set: { if !$0 { model.linkToConfirm = nil } })
    }

    private func linkWarning(_ link: PairingLink) -> String {
        var text = """
            A link asks this \(deviceKind) to pair with a computer. Only continue if you just opened the pairing window \
            in TabExtend on your own computer: a paired computer receives everything you type and tap here.

            \(link.host.address):\(link.host.port)
            Key \(link.host.fingerprint.prefix(8).colonHex)…
            """
        if let current = model.computerName { text += "\n\nThis replaces \(current)." }
        return text
    }
}

/// On a wide screen the illustration and title sit on the left and the rest on
/// the right; otherwise everything is one column.
private struct Page<Hero: View, Content: View>: View {
    @ViewBuilder var hero: Hero
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { space in
            if space.size.width >= 840 && space.size.width > space.size.height {
                HStack(spacing: 64) {
                    VStack(alignment: .leading, spacing: 20) { hero }
                        .frame(maxWidth: 520)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) { content }.padding(.vertical, 24)
                    }
                    .defaultScrollAnchor(.center, for: .alignment)
                    .frame(maxWidth: 520)
                }
                .padding(.horizontal, 48)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        hero
                        Spacer().frame(height: 8)
                        content
                    }
                    .frame(maxWidth: 560)
                    .padding(24)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

/// A computer and a tablet or phone. While connecting, a window travels from one to the
/// other; after a failure the device turns red.
private struct Illustration: View {
    var active = false
    var failed = false
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        // A phone on its side has no room for it beside the text that matters.
        if height != .compact { drawing }
    }

    private var drawing: some View {
        TimelineView(.animation(paused: !active)) { timeline in
            let travel = active ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6 : 1
            Canvas { context, size in
                let w = size.width
                let h = size.height
                let tablet = failed ? Color.red : Color.accentColor
                func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat = 0.03) -> Path {
                    Path(roundedRect: CGRect(x: x * w, y: y * h, width: width * w, height: height * h), cornerRadius: radius * w)
                }
                context.fill(box(0.04, 0.1, 0.56, 0.66), with: .color(.accentColor.opacity(0.18)))
                context.stroke(box(0.04, 0.1, 0.56, 0.66), with: .color(.accentColor), lineWidth: w * 0.012)
                context.fill(box(0.09, 0.2, 0.22, 0.24, 0.012), with: .color(.accentColor.opacity(0.22)))
                context.fill(box(0.09, 0.5, 0.3, 0.16, 0.012), with: .color(.accentColor.opacity(0.15)))
                context.fill(box(0, 0.8, 0.64, 0.07, 0.02), with: .color(.accentColor))
                context.fill(box(0.7, 0.06, 0.27, 0.86), with: .color(tablet.opacity(0.22)))
                context.stroke(box(0.7, 0.06, 0.27, 0.86), with: .color(tablet), lineWidth: w * 0.012)
                if !failed {
                    let eased = travel < 0.5 ? 2 * travel * travel : 1 - pow(-2 * travel + 2, 2) / 2
                    let fade = active ? 1 - max(0, travel - 0.85) / 0.15 : 1
                    context.fill(
                        box(0.36 + (0.735 - 0.36) * eased, 0.3, 0.2, 0.3, 0.015),
                        with: .color(.accentColor.opacity(0.85 * fade)))
                }
            }
        }
        .aspectRatio(1.9, contentMode: .fit)
        .frame(maxWidth: 440)
        .accessibilityHidden(true)
    }
}

private struct Headline: View {
    var title: String
    var text: String

    var body: some View {
        Text(title).font(.largeTitle.weight(.semibold))
        Text(text).font(.body).foregroundStyle(.secondary)
    }
}

private struct OptionLabel: View {
    var icon: String
    var title: String
    var detail: String
    var prominent = false

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .font(.title2)
                .frame(width: 48, height: 48)
                .background(prominent ? Color.accentColor : Color(.secondarySystemFill), in: Circle())
                .foregroundStyle(prominent ? Color.white : Color.primary)
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .background(
            prominent ? Color.accentColor.opacity(0.15) : Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 20))
        .contentShape(RoundedRectangle(cornerRadius: 20))
        .multilineTextAlignment(.leading)
    }
}

private struct Card<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.accentColor)
            content
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
    }
}

private struct TopBar<Trailing: View>: View {
    var title: String
    var back: (() -> Void)?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            if let back {
                Button("Back", systemImage: "chevron.left", action: back)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
            }
            Text(title).font(.title2.weight(.semibold))
            Spacer()
            trailing
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }
}

private struct ErrorBanner: View {
    var text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.red.opacity(0.15), in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct PairingScreen: View {
    var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "TabExtend", back: model.computerName != nil ? { model.back() } : nil) {}
            if let code = model.code {
                Page {
                    Illustration(active: true)
                } content: {
                    CodeCard(code: code, computer: model.codeComputer)
                    Button("Cancel") { model.cancelPairing() }.buttonStyle(.glass)
                }
            } else {
                Page {
                    Illustration(active: model.isPairing && model.busy)
                    Headline(
                        title: "Use this \(deviceKind) as a second screen",
                        text: "On your computer, open TabExtend and choose Pair a Tablet. Then scan its QR code, or find the computer on your network.")
                } content: {
                    if let error = model.error { ErrorBanner(text: error) }
                    if model.isPairing {
                        Card(title: "Pairing") {
                            Text(model.status)
                            Button("Cancel") { model.cancelPairing() }.buttonStyle(.glass)
                        }
                    }
                    // Searching starts by itself, so the computer usually appears here first.
                    if model.searching { ComputerList(model: model) }
                    Button { model.scanning = true } label: {
                        OptionLabel(
                            icon: "qrcode.viewfinder", title: "Scan QR code",
                            detail: "Point the camera at the code in TabExtend on your computer", prominent: true)
                    }
                    if !model.searching {
                        Button { model.findComputers() } label: {
                            OptionLabel(
                                icon: "magnifyingglass", title: "Find computers",
                                detail: "Pick your computer on this network, then compare a code")
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        OptionLabel(
                            icon: "doc.on.clipboard", title: "Paste pairing link",
                            detail: "Use a pairing link copied from your computer")
                        // The system's button reads the clipboard without asking.
                        PasteButton(payloadType: String.self) { strings in
                            Task { @MainActor in model.paste(strings) }
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct ComputerList: View {
    var model: AppModel

    var body: some View {
        Card(title: "On this network") {
            let pairable = model.computers.filter(\.pairing)
            if pairable.isEmpty {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Looking for computers with the TabExtend pairing window open…").font(.subheadline)
                }
            }
            ForEach(pairable) { computer in
                Button { model.pick(computer) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "desktopcomputer").font(.title2)
                        VStack(alignment: .leading) {
                            Text(computer.name)
                            Text(computer.address).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct CodeCard: View {
    var code: String
    var computer: String

    var body: some View {
        Text("Pairing with \(computer)").font(.title.weight(.semibold))
        Text("Check that \(computer) shows the same code, then choose Allow there.").foregroundStyle(.secondary)
        ViewThatFits(in: .horizontal) {
            digits(size: 40, padding: 12)
            digits(size: 32, padding: 8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pairing code \(code)")
        HStack(spacing: 12) {
            ProgressView()
            Text("Waiting for you to allow it on the computer…").font(.subheadline)
        }
    }

    private func digits(size: CGFloat, padding: CGFloat) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(code.enumerated()), id: \.offset) { _, character in
                if character == " " {
                    Spacer().frame(width: 8)
                } else {
                    Text(String(character))
                        .font(.system(size: size, weight: .medium, design: .monospaced))
                        .padding(.horizontal, padding)
                        .padding(.vertical, 8)
                        .background(Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }
}

private struct HomeScreen: View {
    var model: AppModel

    var body: some View {
        let failed = model.error != nil && !model.busy
        VStack(spacing: 0) {
            TopBar(title: "TabExtend") {
                Button("Settings", systemImage: "gearshape") { model.openSettings() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
            }
            Page {
                Illustration(active: model.busy, failed: failed)
                StatusChip(
                    text: model.busy ? "Connecting" : failed ? "Not connected" : "Waiting for computer",
                    color: model.busy ? .blue : failed ? .red : .orange)
                Headline(title: model.computerName ?? "", text: model.error ?? model.status)
                if !model.busy && !model.waiting {
                    Button("Try again", systemImage: "arrow.clockwise") { model.retry() }
                        .buttonStyle(.glassProminent)
                }
            } content: {
                Card(title: "Tips") {
                    Label("The \(deviceKind) is the screen to the right: drag windows past the right edge", systemImage: "desktopcomputer")
                    Label("To hear the computer here, choose TabExtend as its sound output", systemImage: "speaker.wave.2")
                    // A phone with a Home button has no home indicator to swipe.
                    let homeButton = isPhone && model.streamView.window?.safeAreaInsets.bottom == 0
                    Label(
                        homeButton
                            ? "While streaming, press the Home button to leave"
                            : "While streaming, swipe up from the bottom edge twice to leave",
                        systemImage: "hand.point.up.left")
                }
                .font(.subheadline)
            }
        }
    }
}

private struct StatusChip: View {
    var text: String
    var color: Color

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.subheadline.weight(.medium))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(color.opacity(0.15), in: Capsule())
    }
}

private struct SettingsScreen: View {
    @Bindable var model: AppModel
    @State private var confirmForget = false

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Settings", back: { model.back() }) {}
            Form {
                Section("Streaming") {
                    Toggle(isOn: $model.playSound) {
                        Label {
                            Text("Play computer sound")
                            Text("Choose TabExtend as the sound output on the computer")
                        } icon: {
                            Image(systemName: "speaker.wave.2")
                        }
                    }
                    Toggle(isOn: $model.showStats) {
                        Label {
                            Text("Show connection stats")
                            Text("Frame rate, bitrate and decode time in a corner of the screen")
                        } icon: {
                            Image(systemName: "chart.bar")
                        }
                    }
                }
                Section("Computer") {
                    Label {
                        Text(model.computerName ?? "")
                        Text("Paired computer")
                    } icon: {
                        Image(systemName: "desktopcomputer")
                    }
                    Button("Pair another computer", systemImage: "plus") { model.pairAnother() }
                    Button("Forget \(model.computerName ?? "")", systemImage: "trash", role: .destructive) {
                        confirmForget = true
                    }
                }
                Section("About") {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                    Link(destination: URL(string: "https://github.com/St3inberg/TabExtend")!) {
                        Label("Source code", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    Link(destination: URL(string: "https://buymeacoffee.com/st3nberg")!) {
                        Label("Buy me a coffee", systemImage: "cup.and.saucer")
                    }
                }
            }
            .frame(maxWidth: 640)
        }
        .alert("Forget \(model.computerName ?? "")?", isPresented: $confirmForget) {
            Button("Forget", role: .destructive) { model.forget() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You will need to pair again to use it.")
        }
    }
}
