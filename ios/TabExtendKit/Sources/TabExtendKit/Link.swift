import Foundation
import Network
import Security

public enum LinkError: LocalizedError, Equatable {
    case unreachable, tls, closed, localNetworkDenied

    public var errorDescription: String? {
        switch self {
        case .unreachable:
            "Could not reach the computer. Check that TabExtend is running there and that both are on the same network."
        case .tls:
            "Secure connection failed. If TabExtend was reinstalled on the computer, pair again from Settings."
        case .closed: "The connection to the computer was lost."
        case .localNetworkDenied:
            "TabExtend is not allowed to use the local network. Allow it in Settings > Privacy & Security > Local Network."
        }
    }

    /// Why a connection is still waiting.
    static func waiting(_ reason: NWPath.UnsatisfiedReason?) -> LinkError {
        reason == .localNetworkDenied ? .localNetworkDenied : .unreachable
    }
}

/// TLS to the computer: TLS 1.3 only, the host pinned by certificate
/// fingerprint, this device identified by its own certificate.
final class Link: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "tabextend.link", qos: .userInteractive)
    private let lock = NSLock()
    private var fingerprint: Data?
    private var pending = 0
    private var rejected = false

    /// SHA-256 of the certificate the computer presented.
    var hostFingerprint: Data? { lock.withLock { fingerprint } }

    /// With no `pin` (pairing by code) the certificate is recorded, not
    /// trusted: its fingerprint goes into the code both screens show, so a
    /// swapped certificate shows up as codes that do not match.
    init(address: String, port: UInt16, identity: SecIdentity, pin: Data?) {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv13)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv13)
        sec_protocol_options_add_tls_application_protocol(options, "tabextend/1")
        // Every connection is a full handshake with a certificate check.
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        if let identity = sec_identity_create(identity) {
            sec_protocol_options_set_local_identity(options, identity)
        }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let record = Box<Data>()
        sec_protocol_options_set_verify_block(
            options,
            { _, trust, complete in
                let chain = SecTrustCopyCertificateChain(sec_trust_copy_ref(trust).takeRetainedValue())
                guard let leaf = (chain as? [SecCertificate])?.first else { return complete(false) }
                let actual = sha256(SecCertificateCopyData(leaf) as Data)
                record.value = actual
                complete(pin == nil || pin == actual)
            }, queue)
        connection = NWConnection(
            host: NWEndpoint.Host(address.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))),
            port: NWEndpoint.Port(rawValue: port) ?? .any,
            using: NWParameters(tls: tls, tcp: tcp))
        self.record = record
    }

    private let record: Box<Data>

    func open(timeout: Double) async throws {
        try await withTimeout(timeout, LinkError.unreachable) { (finish: Once<Void>) in
            self.connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(.success(()))
                // .waiting: nothing answered; we retry on our own schedule.
                case let .waiting(error), let .failed(error):
                    // The computer can also turn us down after we are
                    // connected; reads and writes then report why.
                    if case .tls = error {
                        self.lock.withLock { self.rejected = true }
                        finish(.failure(LinkError.tls))
                    } else {
                        finish(.failure(LinkError.waiting(self.connection.currentPath?.unsatisfiedReason)))
                    }
                    self.connection.cancel()
                case .cancelled: finish(.failure(LinkError.closed))
                default: break
                }
            }
            self.connection.start(queue: self.queue)
        }
        lock.withLock { fingerprint = record.value }
    }

    func close() { connection.cancel() }

    func write(_ message: Message) async throws {
        try await withTimeout(10, .closed) { (finish: Once<Void>) in
            self.connection.send(
                content: message.encoded(),
                completion: .contentProcessed { error in
                    finish(error == nil ? .success(()) : .failure(self.closedError))
                })
        }
    }

    private var closedError: LinkError { lock.withLock { rejected ? .tls : .closed } }

    /// Send without waiting. Dropped if `limit` messages are already queued.
    func post(_ message: Message, limit: Int) {
        let room = lock.withLock {
            guard pending < limit else { return false }
            pending += 1
            return true
        }
        guard room else { return }
        connection.send(
            content: message.encoded(),
            completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                self.lock.withLock { self.pending -= 1 }
                if error != nil { self.close() }  // the reader notices and reconnects
            })
    }

    /// Read one message, enforcing the per-tag size limit before receiving it.
    func read(timeout: Double) async throws -> Message {
        try await withTimeout(timeout, LinkError.closed) { (finish: Once<Message>) in
            self.receive(Wire.headerLength + 1) { head in
                do {
                    let head = try head.get()
                    let length = head.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
                    let tag = head[head.startIndex + 4]
                    let count = try Message.checkLength(length, tag: tag) - 1
                    let decode = { (rest: Data) in
                        var body = Data([tag])
                        body.append(rest)
                        finish(Result { try Message.decode(body) })
                    }
                    if count == 0 { return decode(Data()) }
                    self.receive(count) { rest in
                        switch rest {
                        case let .success(data): decode(data)
                        case let .failure(error): finish(.failure(error))
                        }
                    }
                } catch {
                    finish(.failure(error))
                }
            }
        }
    }

    private func receive(_ count: Int, then: @escaping @Sendable (Result<Data, Error>) -> Void) {
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
            if let data, data.count == count {
                then(.success(data))
            } else {
                if case .tls = error { self.lock.withLock { self.rejected = true } }
                then(.failure(self.closedError))
            }
        }
    }

    /// Run a callback-based operation, cancelling the connection if it takes
    /// too long or the task is cancelled.
    private func withTimeout<T: Sendable>(
        _ seconds: Double, _ timeoutError: LinkError, _ operation: @escaping (Once<T>) -> Void
    ) async throws -> T {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let once = Once(continuation)
                let timer = DispatchWorkItem { [connection] in
                    once(.failure(timeoutError))
                    connection.cancel()
                }
                once.timer = timer
                queue.asyncAfter(deadline: .now() + seconds, execute: timer)
                operation(once)
            }
        } onCancel: {
            connection.cancel()
        }
    }
}

/// Resumes a continuation the first time only.
private final class Once<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    var timer: DispatchWorkItem?

    init(_ continuation: CheckedContinuation<T, Error>) { self.continuation = continuation }

    func callAsFunction(_ result: Result<T, Error>) {
        let waiting = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        guard let waiting else { return }
        timer?.cancel()
        waiting.resume(with: result)
    }
}

private final class Box<T>: @unchecked Sendable {
    var value: T?
}
