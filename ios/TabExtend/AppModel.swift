import SwiftUI
import TabExtendKit
import UIKit

enum Screen { case pairing, home, settings, streaming }

/// "iPhone" or "iPad", for what the app says about itself.
@MainActor let deviceKind = UIDevice.current.model
@MainActor let isPhone = UIDevice.current.userInterfaceIdiom == .phone

/// The app's state and what the screens can do. Mirrors `MainActivity.kt`.
@MainActor
@Observable
final class AppModel {
    var screen = Screen.pairing
    /// Name of the paired computer, nil before pairing.
    var computerName: String?
    var status = ""
    /// Something is happening: connecting or pairing.
    var busy = false
    /// The computer is off or not running TabExtend; we are quietly retrying.
    var waiting = false
    var error: String?
    /// The pairing code to compare with the computer, while pairing by code.
    var code: String?
    var codeComputer = ""
    var computers: [FoundComputer] = []
    var searching = false
    var scanning = false
    /// A pairing link from outside the app, waiting for the user's yes.
    var linkToConfirm: PairingLink?
    var stats = ""
    var playSound = UserDefaults.standard.object(forKey: "playSound") as? Bool ?? true {
        didSet { UserDefaults.standard.set(playSound, forKey: "playSound") }
    }
    var showStats = UserDefaults.standard.bool(forKey: "showStats") {
        didSet { UserDefaults.standard.set(showStats, forKey: "showStats") }
    }

    @ObservationIgnored let streamView = StreamUIView()
    @ObservationIgnored private let store = ComputerStore()
    @ObservationIgnored private lazy var discovery = Discovery(
        onChange: { [weak self] found in
            guard let self else { return }
            if !found.isEmpty && error == LinkError.localNetworkDenied.errorDescription { error = nil }
            computers = found
            followMovedComputer(found)
        },
        onDenied: { [weak self] in self?.error = LinkError.localNetworkDenied.errorDescription })
    @ObservationIgnored private var session: Session?
    @ObservationIgnored private var media: Media?
    /// Tells a live session's events from a stopped one's.
    @ObservationIgnored private var generation = 0
    /// A pairing in progress: from a QR code or link, or a computer picked
    /// from the list.
    @ObservationIgnored private var pendingTarget: Target?
    @ObservationIgnored private var pendingName: String?
    @ObservationIgnored private var streamedSize = CGSize.zero
    @ObservationIgnored private var statsTimer: Task<Void, Never>?
    @ObservationIgnored private var resize: Task<Void, Never>?
    @ObservationIgnored private var inBackground = false

    init() {
        computerName = store.load()?.name
        streamView.sizeChanged = { [weak self] in self?.sizeChanged() }
        show(computerName != nil ? .home : .pairing)
    }

    private var idleScreen: Screen { computerName != nil ? .home : .pairing }

    private func show(_ next: Screen) {
        screen = next
        let streaming = next == .streaming
        UIApplication.shared.isIdleTimerDisabled = streaming
        if streaming {
            streamView.send = { [weak self] in self?.session?.send($0) }
            streamView.becomeFirstResponder()
        } else {
            streamView.releaseInput()
            streamView.send = nil
        }
        if next == .pairing && code == nil && pendingTarget == nil {
            findComputers()
        } else if next != .pairing {
            stopSearching()
        }
    }

    // MARK: Lifecycle

    /// The first layout, and later changes of window size or rotation: ask
    /// the computer for a monitor of the new shape.
    private func sizeChanged() {
        resize?.cancel()
        resize = Task {
            try? await Task.sleep(for: .milliseconds(session == nil ? 0 : 500))
            let pairing = isPairing && session != nil
            guard !Task.isCancelled, needsNewStream(size: pixelSize, streamed: streamedSize, pairing: pairing) else {
                return
            }
            restartSession()
        }
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .background:
            // The system suspends the app: disconnect cleanly. The computer
            // keeps the monitor for ten seconds.
            inBackground = true
            stopSession()
            stopSearching()
        case .inactive:
            streamView.releaseInput()
        case .active:
            guard inBackground else { return }
            inBackground = false
            if screen == .streaming { show(idleScreen) }
            restartSession()
            if screen == .pairing && code == nil && pendingTarget == nil { findComputers() }
        @unknown default:
            break
        }
    }

    // MARK: Pairing

    /// A pairing link. One from outside the app (a web page, a message,
    /// another app) is shown for confirmation first: otherwise any link could
    /// pair this device with a stranger's computer, which would then receive
    /// everything typed and tapped here. Scanning or pasting in the app is
    /// already the user's own choice.
    func open(link text: String, fromOutside: Bool) {
        guard let link = PairingLink(text) else {
            error = "That is not a TabExtend pairing link."
            show(.pairing)
            return
        }
        if fromOutside {
            // Only ask. Whatever is on screen, a picture included, stays.
            streamView.releaseInput()
            linkToConfirm = link
        } else {
            startPairing(.withToken(link.host, token: link.token), name: nil)
        }
    }

    func confirmLink() {
        guard let link = linkToConfirm else { return }
        linkToConfirm = nil
        startPairing(.withToken(link.host, token: link.token), name: nil)
    }

    func cancelLink() { linkToConfirm = nil }

    private func startPairing(_ target: Target, name: String?) {
        stopSearching()
        error = nil
        code = nil
        pendingTarget = target
        pendingName = name
        status = "Connecting to \(name ?? target.address)…"
        show(idleScreen)
        restartSession()
    }

    func pick(_ computer: FoundComputer) {
        startPairing(.byCode(address: computer.address, port: computer.port, name: computer.name), name: computer.name)
    }

    func scanned(_ link: String) {
        scanning = false
        open(link: link, fromOutside: false)
    }

    func paste(_ strings: [String]) {
        open(link: strings.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", fromOutside: false)
    }

    func findComputers() {
        error = nil
        searching = true
        discovery.start()
    }

    private func stopSearching() {
        searching = false
        discovery.stop()
    }

    // MARK: Actions

    func retry() {
        error = nil
        restartSession()
    }

    func openSettings() { show(.settings) }

    func back() {
        code = nil
        show(idleScreen)
    }

    func cancelPairing() {
        stopSession()
        pendingTarget = nil
        pendingName = nil
        code = nil
        show(idleScreen)
        restartSession()
    }

    var isPairing: Bool { pendingTarget != nil }

    func pairAnother() {
        error = nil
        show(.pairing)
    }

    func forget() {
        stopSession()
        store.clear()
        computerName = nil
        error = nil
        show(.pairing)
    }

    // MARK: The session

    private var pixelSize: CGSize {
        let scale = streamView.traitCollection.displayScale
        return CGSize(width: streamView.bounds.width * scale, height: streamView.bounds.height * scale)
    }

    /// What to ask the computer for: the window's shape at its full size.
    private func displayInfo() -> DisplayInfo {
        let size = pixelSize
        let fps = min(Double(streamView.window?.screen.maximumFramesPerSecond ?? 60), 60)
        let (width, height) = StreamSize.forDisplay(width: Int(size.width), height: Int(size.height), fps: fps)
        let density = densityDpi(
            phone: isPhone, scale: streamView.traitCollection.displayScale, streamWidth: width, viewPixels: size.width)
        return DisplayInfo(
            width: UInt32(width), height: UInt32(height), densityDpi: UInt32(density), refreshMillihz: UInt32(fps * 1000))
    }

    private func restartSession() {
        stopSession()
        let size = pixelSize
        guard !inBackground, size.width >= 1, size.height >= 1,
            let target = pendingTarget ?? store.load().map({ Target.paired($0.computer) })
        else { return }
        let identity: SecIdentity
        do {
            identity = try Identity.loadOrCreate()
        } catch {
            self.error = "Could not create this \(deviceKind)'s key: \(error.localizedDescription)"
            return
        }
        busy = true
        streamedSize = size
        generation += 1
        let current = generation
        let media = Media(decoder: VideoDecoder(renderer: streamView.renderer), audio: playSound ? AudioPlayer() : nil)
        let session = Session(
            target: target, identity: identity, deviceName: UIDevice.current.name, display: displayInfo(),
            events: { [weak self] event in
                // The main queue keeps the events in order.
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.generation == current else { return }
                        self.handle(event)
                    }
                }
            }, media: media)
        self.media = media
        self.session = session
        session.start()
    }

    private func stopSession() {
        generation += 1
        statsTimer?.cancel()
        waiting = false
        busy = false
        streamView.releaseInput()
        session?.stop()
        session = nil
        media?.stop()
        media = nil
    }

    private func handle(_ event: SessionEvent) {
        switch event {
        case let .status(text):
            // Quiet retries while waiting for the computer: keep the calm state.
            if waiting { return }
            status = text
            busy = true
            statsTimer?.cancel()
            if screen == .streaming { show(idleScreen) }
        case .waiting:
            waiting = true
            busy = false
            error = nil
            status = "Open TabExtend on the computer. This \(deviceKind) connects by itself once it is running on the same network."
            statsTimer?.cancel()
            if screen == .streaming { show(idleScreen) }
            // The computer may have a new address: look for it by its id.
            if pendingTarget == nil { discovery.start() }
        case let .paired(computer):
            store.save(computer, name: pendingName ?? computer.address)
            computerName = store.load()?.name
            pendingTarget = nil
            pendingName = nil
        case let .confirmCode(value, computer):
            code = value
            codeComputer = computer
            show(.pairing)
        case let .streaming(width, height):
            waiting = false
            code = nil
            error = nil
            streamView.videoSize = CGSize(width: width, height: height)
            stats = "\(width)×\(height)"
            show(.streaming)
            watchStats()
            sizeChanged()  // the device may have been turned while pairing
        case let .gaveUp(reason):
            pendingTarget = nil
            pendingName = nil
            code = nil
            busy = false
            error = reason
            stopSession()
            show(idleScreen)
        }
    }

    private func watchStats() {
        statsTimer?.cancel()
        _ = session?.takeReceivedBytes()
        _ = media?.decoder.takeStats()
        statsTimer = Task {
            var last = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let session, let media else { return }
                let now = ContinuousClock.now
                let seconds = (now - last) / .seconds(1)
                last = now
                let (frames, decodeMs) = media.decoder.takeStats()
                stats = String(
                    format: "%.0f fps · %.1f Mbit/s · decode %.0f ms", Double(frames) / seconds,
                    Double(session.takeReceivedBytes()) * 8 / seconds / 1e6, decodeMs)
            }
        }
    }

    /// The paired computer shows up at a new address: save it and go there.
    private func followMovedComputer(_ found: [FoundComputer]) {
        guard waiting, pendingTarget == nil, let saved = store.load(),
            let moved = saved.computer.relocated(in: found)
        else { return }
        store.save(moved, name: saved.name != saved.computer.address ? saved.name : moved.address)
        computerName = store.load()?.name
        restartSession()
    }
}

/// The one computer this device is paired with.
struct ComputerStore {
    struct Saved: Codable {
        var computer: Computer
        var name: String
    }

    var defaults = UserDefaults.standard

    func load() -> Saved? {
        defaults.data(forKey: "computer").flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
    }

    func save(_ computer: Computer, name: String) {
        defaults.set(try? JSONEncoder().encode(Saved(computer: computer, name: name)), forKey: "computer")
    }

    func clear() { defaults.removeObject(forKey: "computer") }
}
