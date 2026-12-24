import Foundation
import Network
import Security

/// Who to connect to, and how this device proves it may.
public enum Target: Equatable, Sendable {
    /// Paired before: both certificates are pinned.
    case paired(Computer)
    /// From a QR code or pairing link: certificate pinned, single-use token.
    case withToken(Computer, token: Data)
    /// Found by scanning: pair by comparing a code shown on both screens.
    case byCode(address: String, port: UInt16, name: String)

    public var address: String {
        switch self {
        case let .paired(computer), let .withToken(computer, _): computer.address
        case let .byCode(address, _, _): address
        }
    }

    var port: UInt16 {
        switch self {
        case let .paired(computer), let .withToken(computer, _): computer.port
        case let .byCode(_, port, _): port
        }
    }
}

public enum SessionEvent: Sendable {
    case status(String)
    /// The computer is not reachable (not running, or asleep); still retrying.
    case waiting
    case paired(Computer)
    case confirmCode(String, computer: String)
    case streaming(width: Int, height: Int)
    /// Retrying cannot help; the session has ended.
    case gaveUp(String)
}

/// Where the picture and the sound go. Called on the session's task.
public protocol MediaSink: AnyObject, Sendable {
    /// One Annex B access unit. False if it was lost, so a keyframe is needed.
    func video(_ data: Data, ptsUs: UInt64, keyframe: Bool) -> Bool
    func audio(_ pcm: Data)
}

extension RejectReason {
    var isWorthRetrying: Bool { self == .busy || self == .captureFailed }
}

struct Backoff {
    private var seconds = 0.5

    mutating func next() -> Double {
        defer { seconds = min(seconds * 2, 5) }
        return seconds
    }

    mutating func reset() { seconds = 0.5 }
}

/// One connection to the computer: connect, say hello, receive video until it
/// ends, then reconnect. Mirrors `StreamSession.kt`.
///
/// It gives up only when retrying cannot help: the computer does not know this
/// device, pairing was refused, or the versions differ. Pairing by code never
/// retries on its own, since each attempt puts a question on the computer's
/// screen.
public final class Session: @unchecked Sendable {
    private static let connectTimeout = 5.0
    /// The computer pings every second, so this much silence means it is gone.
    private static let silenceTimeout = 10.0
    private static let outboxCapacity = 1024

    private let identity: SecIdentity
    private let deviceName: String
    private let display: DisplayInfo
    private let events: @Sendable (SessionEvent) -> Void
    private let media: MediaSink

    private let lock = NSLock()
    private var target: Target
    private var task: Task<Void, Never>?
    private var link: Link?
    private var streaming = false
    private var stopped = false
    private var received = 0

    public init(
        target: Target, identity: SecIdentity, deviceName: String, display: DisplayInfo,
        events: @escaping @Sendable (SessionEvent) -> Void, media: MediaSink
    ) {
        self.target = target
        self.identity = identity
        self.deviceName = deviceName
        self.display = display
        self.events = events
        self.media = media
    }

    public func start() {
        lock.withLock {
            task = Task.detached(priority: .userInitiated) { [self] in await run() }
        }
    }

    public func stop() {
        lock.withLock {
            stopped = true
            task?.cancel()
            link?.close()
        }
    }

    /// Queue input for the computer; dropped when not streaming or if the
    /// connection is backed up.
    public func send(_ messages: [Message]) {
        let link: Link? = lock.withLock { streaming ? self.link : nil }
        for message in messages {
            link?.post(message, limit: Self.outboxCapacity)
        }
    }

    /// Video bytes received since the last call, for the stats overlay.
    public func takeReceivedBytes() -> Int {
        lock.withLock {
            defer { received = 0 }
            return received
        }
    }

    private var isStopped: Bool { lock.withLock { stopped } }

    private func emit(_ event: SessionEvent) {
        if !isStopped { events(event) }
    }

    private enum Outcome {
        case streamed, retry
        case giveUp(String)
    }

    private func run() async {
        var backoff = Backoff()
        while !isStopped {
            let current = lock.withLock { target }
            var outcome: Outcome
            var wasStreaming = false
            do {
                outcome = try await connectOnce(current, streamed: &wasStreaming)
            } catch {
                if isStopped { return }
                if case .byCode = current {
                    outcome = .giveUp("Pairing failed: \(error.localizedDescription)")
                } else {
                    report(error)
                    outcome = .retry
                }
            }
            lock.withLock {
                streaming = false
                link?.close()
                link = nil
            }
            if case let .giveUp(reason) = outcome {
                emit(.gaveUp(reason))
                return
            }
            if wasStreaming { backoff.reset() }
            try? await Task.sleep(for: .seconds(backoff.next()))
            if isStopped { return }
            emit(.status("Reconnecting to \(lock.withLock { target.address })…"))
        }
    }

    private func report(_ error: Error) {
        switch error {
        case LinkError.unreachable:
            emit(.waiting)
        case LinkError.tls:
            emit(.status(
                "Secure connection failed. If TabExtend was reinstalled on the computer, pair again from Settings."))
        default:
            emit(.status("Connection lost. Trying again…"))
        }
    }

    private func connectOnce(_ current: Target, streamed: inout Bool) async throws -> Outcome {
        emit(.status("Connecting to \(current.address)…"))
        let pin: Data? =
            switch current {
            case let .paired(computer), let .withToken(computer, _): computer.fingerprint
            case .byCode: nil
            }
        let link = Link(address: current.address, port: current.port, identity: identity, pin: pin)
        try lock.withLock {
            if stopped { throw CancellationError() }
            self.link = link
        }
        try await link.open(timeout: Self.connectTimeout)
        guard let hostFingerprint = link.hostFingerprint else { throw LinkError.tls }

        let nonce = PairingCode.newNonce()
        let request: PairingRequest =
            switch current {
            case .paired: .none
            case let .withToken(_, token): .token(token)
            case .byCode: .confirm(commitment: PairingCode.commitment(nonce))
            }
        try await link.write(
            .hello(version: Wire.version, pairing: request, deviceName: deviceName, display: display))

        var first = try await link.read(timeout: Self.silenceTimeout)
        if case let .byCode(_, _, name) = current, case let .pairChallenge(hostNonce) = first {
            try await link.write(.pairReveal(nonce: nonce))
            var certificate: SecCertificate?
            SecIdentityCopyCertificate(identity, &certificate)
            guard let certificate else { throw LinkError.tls }
            let code = PairingCode.code(
                host: hostFingerprint, client: sha256(SecCertificateCopyData(certificate) as Data),
                hostNonce: hostNonce, clientNonce: nonce)
            emit(.confirmCode(PairingCode.format(code), computer: name))
            first = try await link.read(timeout: 120)  // the user has 90 s to answer
        }
        let width: UInt32
        let height: UInt32
        switch first {
        case let .welcome(_, w, h):
            (width, height) = (w, h)
        case let .reject(reason, detail):
            if !reason.isWorthRetrying { return .giveUp(detail) }
            emit(.status(detail))
            return .retry
        default:
            throw ProtocolError.unknownValue("first message", 0)
        }

        if case .paired = current {
        } else {
            // Paired now; reconnects go by certificate.
            let computer = Computer(address: current.address, port: current.port, fingerprint: hostFingerprint)
            lock.withLock { target = .paired(computer) }
            emit(.paired(computer))
        }
        lock.withLock { streaming = true }
        streamed = true
        emit(.streaming(width: Int(width), height: Int(height)))
        try await receive(link)
        return .streamed
    }

    private func receive(_ link: Link) async throws {
        var waitingForKeyframe = true
        while !isStopped {
            switch try await link.read(timeout: Self.silenceTimeout) {
            case let .video(ptsUs, keyframe, data):
                lock.withLock { received += data.count }
                if waitingForKeyframe && !keyframe { continue }
                if media.video(data, ptsUs: ptsUs, keyframe: keyframe) {
                    waitingForKeyframe = false
                } else {
                    // Later frames build on the lost one.
                    waitingForKeyframe = true
                    link.post(.requestKeyframe, limit: .max)
                }
            case let .audio(_, pcm):
                media.audio(pcm)
            case let .ping(id, sentUs):
                link.post(.pong(id: id, sentUs: sentUs), limit: .max)
            case .reject:
                throw LinkError.closed
            default:
                break
            }
        }
    }
}
