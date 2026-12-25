import Foundation

/// The TabExtend wire protocol, spoken inside TLS.
///
/// Mirrors `crates/core/src/protocol.rs`; keep the two in step. Every message
/// is `[length: u32 BE][tag: u8][payload]`, `length` counting tag and payload.
/// The host is untrusted too: lengths are checked against per-tag limits
/// before anything is allocated, and decoding never crashes.
public enum Wire {
    public static let version: UInt16 = 1
    public static let maxVideoFrame = 16 * 1024 * 1024
    public static let maxAudioChunk = 64 * 1024
    public static let maxControlMessage = 4096
    /// Audio is raw PCM: 48 kHz, stereo, signed 16-bit little-endian, interleaved.
    public static let audioRate = 48_000
    public static let maxName = 64
    public static let tokenLength = 16
    public static let nonceLength = 32
    public static let headerLength = 4
}

public struct DisplayInfo: Equatable, Sendable {
    public var width: UInt32
    public var height: UInt32
    public var densityDpi: UInt32
    public var refreshMillihz: UInt32

    public init(width: UInt32, height: UInt32, densityDpi: UInt32, refreshMillihz: UInt32) {
        self.width = width
        self.height = height
        self.densityDpi = densityDpi
        self.refreshMillihz = refreshMillihz
    }
}

/// How this device asks to be trusted, if it is not paired yet.
public enum PairingRequest: Equatable, Sendable {
    case none
    /// The single-use token from the host's QR code.
    case token(Data)
    /// Pairing by code: a commitment to the secret nonce. See `PairingCode`.
    case confirm(commitment: Data)
}

public enum TouchPhase: UInt8, Sendable { case down = 0, move, up, cancel }

public enum MouseButton: UInt8, Sendable, CaseIterable { case left = 1, middle, right, back, forward }

public enum RejectReason: UInt8, Sendable {
    case unsupportedVersion = 1, notPaired, badPairingToken, busy, captureFailed, pairingDenied
}

public enum Message: Equatable, Sendable {
    case hello(version: UInt16, pairing: PairingRequest, deviceName: String, display: DisplayInfo)
    case welcome(version: UInt16, width: UInt32, height: UInt32)
    case reject(reason: RejectReason, detail: String)
    case video(ptsUs: UInt64, keyframe: Bool, data: Data)
    case ping(id: UInt32, sentUs: UInt64)
    case pong(id: UInt32, sentUs: UInt64)
    case requestKeyframe
    /// Host → device during code pairing: the host's random nonce.
    case pairChallenge(nonce: Data)
    /// Device → host after the challenge: the nonce it committed to.
    case pairReveal(nonce: Data)
    /// Positions are fractions of the stream, 0.0–1.0.
    case touch(slot: UInt8, phase: TouchPhase, x: Float, y: Float)
    case pointerMove(x: Float, y: Float)
    case button(MouseButton, pressed: Bool)
    /// Wheel steps; positive is down and right.
    case scroll(horizontal: Int16, vertical: Int16)
    /// A Linux evdev key code.
    case key(code: UInt16, pressed: Bool)
    /// A chunk of the computer's sound.
    case audio(ptsUs: UInt64, pcm: Data)
}

public enum ProtocolError: LocalizedError, Equatable {
    case badLength(tag: UInt8, length: UInt32)
    case unknownTag(UInt8)
    case truncated
    case trailingBytes
    case badString
    case unknownValue(String, UInt8)

    public var errorDescription: String? {
        "The computer sent something this app does not understand. Update TabExtend on both."
    }
}

private enum Tag: UInt8 {
    case hello = 1, welcome, reject, video, ping, pong, requestKeyframe, pairChallenge, pairReveal
    case touch, pointerMove, button, scroll, key, audio

    var maxLength: Int {
        switch self {
        case .video: 1 + Wire.maxVideoFrame + 9
        case .audio: 1 + 8 + Wire.maxAudioChunk
        default: Wire.maxControlMessage
        }
    }
}

extension Message {
    /// Validate a length prefix against the tag that follows it, so an
    /// oversized message is refused before anything is allocated for it.
    @discardableResult
    public static func checkLength(_ length: UInt32, tag: UInt8) throws -> Int {
        guard let known = Tag(rawValue: tag) else { throw ProtocolError.unknownTag(tag) }
        guard length > 0, Int(length) <= known.maxLength else {
            throw ProtocolError.badLength(tag: tag, length: length)
        }
        return Int(length)
    }

    /// The message with its length prefix, ready to write.
    public func encoded() -> Data {
        var w = Writer()
        switch self {
        case let .hello(version, pairing, deviceName, display):
            w.u8(Tag.hello.rawValue)
            w.u16(version)
            switch pairing {
            case .none: w.u8(0)
            case let .token(token):
                w.u8(1)
                w.bytes(token)
            case let .confirm(commitment):
                w.u8(2)
                w.bytes(commitment)
            }
            w.string(deviceName, max: Wire.maxName)
            w.u32(display.width)
            w.u32(display.height)
            w.u32(display.densityDpi)
            w.u32(display.refreshMillihz)
        case let .welcome(version, width, height):
            w.u8(Tag.welcome.rawValue)
            w.u16(version)
            w.u8(1)  // H.264
            w.u32(width)
            w.u32(height)
        case let .reject(reason, detail):
            w.u8(Tag.reject.rawValue)
            w.u8(reason.rawValue)
            w.string(detail, max: Wire.maxControlMessage - 4)
        case let .video(ptsUs, keyframe, data):
            w.u8(Tag.video.rawValue)
            w.u64(ptsUs)
            w.flag(keyframe)
            w.bytes(data)
        case let .ping(id, sentUs):
            w.u8(Tag.ping.rawValue)
            w.u32(id)
            w.u64(sentUs)
        case let .pong(id, sentUs):
            w.u8(Tag.pong.rawValue)
            w.u32(id)
            w.u64(sentUs)
        case .requestKeyframe:
            w.u8(Tag.requestKeyframe.rawValue)
        case let .pairChallenge(nonce):
            w.u8(Tag.pairChallenge.rawValue)
            w.bytes(nonce)
        case let .pairReveal(nonce):
            w.u8(Tag.pairReveal.rawValue)
            w.bytes(nonce)
        case let .touch(slot, phase, x, y):
            w.u8(Tag.touch.rawValue)
            w.u8(slot)
            w.u8(phase.rawValue)
            w.f32(x)
            w.f32(y)
        case let .pointerMove(x, y):
            w.u8(Tag.pointerMove.rawValue)
            w.f32(x)
            w.f32(y)
        case let .button(button, pressed):
            w.u8(Tag.button.rawValue)
            w.u8(button.rawValue)
            w.flag(pressed)
        case let .scroll(horizontal, vertical):
            w.u8(Tag.scroll.rawValue)
            w.u16(UInt16(bitPattern: horizontal))
            w.u16(UInt16(bitPattern: vertical))
        case let .key(code, pressed):
            w.u8(Tag.key.rawValue)
            w.u16(code)
            w.flag(pressed)
        case let .audio(ptsUs, pcm):
            w.u8(Tag.audio.rawValue)
            w.u64(ptsUs)
            w.bytes(pcm)
        }
        var out = Writer()
        out.u32(UInt32(w.data.count))
        out.bytes(w.data)
        return out.data
    }

    /// Decode one message body: the bytes after the length prefix, tag first.
    public static func decode(_ body: Data) throws -> Message {
        var r = Reader(data: body)
        let raw = try r.u8()
        try checkLength(UInt32(clamping: body.count), tag: raw)
        guard let tag = Tag(rawValue: raw) else { throw ProtocolError.unknownTag(raw) }
        let message: Message
        switch tag {
        case .hello:
            let version = try r.u16()
            let pairing: PairingRequest
            switch try r.u8() {
            case 0: pairing = .none
            case 1: pairing = .token(try r.bytes(Wire.tokenLength))
            case 2: pairing = .confirm(commitment: try r.bytes(Wire.nonceLength))
            case let other: throw ProtocolError.unknownValue("pairing mode", other)
            }
            message = .hello(
                version: version, pairing: pairing, deviceName: try r.string(max: Wire.maxName),
                display: DisplayInfo(
                    width: try r.u32(), height: try r.u32(), densityDpi: try r.u32(), refreshMillihz: try r.u32()))
        case .welcome:
            let version = try r.u16()
            let codec = try r.u8()
            guard codec == 1 else { throw ProtocolError.unknownValue("codec", codec) }
            message = .welcome(version: version, width: try r.u32(), height: try r.u32())
        case .reject:
            let code = try r.u8()
            guard let reason = RejectReason(rawValue: code) else {
                throw ProtocolError.unknownValue("reject reason", code)
            }
            message = .reject(reason: reason, detail: try r.string(max: Wire.maxControlMessage))
        case .video:
            message = .video(ptsUs: try r.u64(), keyframe: try r.flag(), data: r.rest())
        case .ping:
            message = .ping(id: try r.u32(), sentUs: try r.u64())
        case .pong:
            message = .pong(id: try r.u32(), sentUs: try r.u64())
        case .requestKeyframe:
            message = .requestKeyframe
        case .pairChallenge:
            message = .pairChallenge(nonce: try r.bytes(Wire.nonceLength))
        case .pairReveal:
            message = .pairReveal(nonce: try r.bytes(Wire.nonceLength))
        case .touch:
            let slot = try r.u8()
            let code = try r.u8()
            guard let phase = TouchPhase(rawValue: code) else {
                throw ProtocolError.unknownValue("touch phase", code)
            }
            message = .touch(slot: slot, phase: phase, x: try r.f32(), y: try r.f32())
        case .pointerMove:
            message = .pointerMove(x: try r.f32(), y: try r.f32())
        case .button:
            let code = try r.u8()
            guard let button = MouseButton(rawValue: code) else {
                throw ProtocolError.unknownValue("mouse button", code)
            }
            message = .button(button, pressed: try r.flag())
        case .scroll:
            message = .scroll(
                horizontal: Int16(bitPattern: try r.u16()), vertical: Int16(bitPattern: try r.u16()))
        case .key:
            message = .key(code: try r.u16(), pressed: try r.flag())
        case .audio:
            message = .audio(ptsUs: try r.u64(), pcm: r.rest())
        }
        guard r.remaining == 0 else { throw ProtocolError.trailingBytes }
        return message
    }
}

private struct Writer {
    var data = Data()

    mutating func u8(_ v: UInt8) { data.append(v) }
    mutating func flag(_ v: Bool) { u8(v ? 1 : 0) }
    mutating func u16(_ v: UInt16) { integer(v) }
    mutating func u32(_ v: UInt32) { integer(v) }
    mutating func u64(_ v: UInt64) { integer(v) }
    mutating func f32(_ v: Float) { u32(v.bitPattern) }
    mutating func bytes(_ v: Data) { data.append(v) }

    private mutating func integer<T: FixedWidthInteger>(_ v: T) {
        withUnsafeBytes(of: v.bigEndian) { data.append(contentsOf: $0) }
    }

    /// Cut at a character boundary to `max` bytes, the peer's limit.
    mutating func string(_ s: String, max: Int) {
        var cut = ""
        var used = 0
        for scalar in s.unicodeScalars {
            let size = String(scalar).utf8.count
            guard used + size <= max else { break }
            used += size
            cut.unicodeScalars.append(scalar)
        }
        u16(UInt16(used))
        data.append(contentsOf: cut.utf8)
    }
}

private struct Reader {
    let data: Data
    private var position: Data.Index

    init(data: Data) {
        self.data = data
        position = data.startIndex
    }

    var remaining: Int { data.endIndex - position }

    mutating func bytes(_ count: Int) throws -> Data {
        guard remaining >= count else { throw ProtocolError.truncated }
        defer { position += count }
        return data.subdata(in: position..<position + count)
    }

    mutating func rest() -> Data {
        defer { position = data.endIndex }
        return data.subdata(in: position..<data.endIndex)
    }

    mutating func u8() throws -> UInt8 {
        guard remaining >= 1 else { throw ProtocolError.truncated }
        defer { position += 1 }
        return data[position]
    }

    mutating func flag() throws -> Bool {
        switch try u8() {
        case 0: false
        case 1: true
        case let other: throw ProtocolError.unknownValue("flag", other)
        }
    }

    private mutating func integer<T: FixedWidthInteger>(_: T.Type) throws -> T {
        var value: T = 0
        for _ in 0..<MemoryLayout<T>.size { value = value << 8 | T(try u8()) }
        return value
    }

    mutating func u16() throws -> UInt16 { try integer(UInt16.self) }
    mutating func u32() throws -> UInt32 { try integer(UInt32.self) }
    mutating func u64() throws -> UInt64 { try integer(UInt64.self) }
    mutating func f32() throws -> Float { Float(bitPattern: try u32()) }

    mutating func string(max: Int) throws -> String {
        let length = Int(try u16())
        guard length <= max, let text = String(validating: try bytes(length), as: UTF8.self) else {
            throw ProtocolError.badString
        }
        return text
    }
}
