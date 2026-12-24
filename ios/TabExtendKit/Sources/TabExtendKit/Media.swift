import Foundation

public enum H264 {
    public struct AccessUnit {
        public var sps: Data?
        public var pps: Data?
        /// The picture's NAL units, each with a 4-byte length, as VideoToolbox takes them.
        public var avcc: Data
    }

    /// The NAL units of an Annex B stream, without their start codes.
    public static func nalUnits(_ data: Data) -> [Data] {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var units: [Data] = []
            var start: Int?
            var i = 0
            func close(at end: Int) {
                guard let from = start else { return }
                var to = end
                // A 4-byte start code leaves its first zero on the unit before.
                while to > from, bytes[to - 1] == 0 { to -= 1 }
                if to > from { units.append(Data(bytes[from..<to])) }
            }
            while i + 2 < bytes.count {
                if bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 1 {
                    close(at: i)
                    i += 3
                    start = i
                } else {
                    i += 1
                }
            }
            close(at: bytes.count)
            return units
        }
    }

    public static func accessUnit(_ data: Data) -> AccessUnit {
        var unit = AccessUnit(sps: nil, pps: nil, avcc: Data(capacity: data.count))
        for nal in nalUnits(data) {
            switch nal[nal.startIndex] & 0x1f {
            case 7: unit.sps = nal
            case 8: unit.pps = nal
            case 9: break  // access unit delimiter
            default:
                withUnsafeBytes(of: UInt32(nal.count).bigEndian) { unit.avcc.append(contentsOf: $0) }
                unit.avcc.append(nal)
            }
        }
        return unit
    }
}

public enum PCM {
    /// Interleaved signed 16-bit little-endian stereo to one array per side.
    public static func deinterleave(_ data: Data) -> (left: [Float], right: [Float]) {
        let frames = data.count / 4
        var left = [Float](repeating: 0, count: frames)
        var right = left
        data.withUnsafeBytes { bytes in
            for i in 0..<frames {
                left[i] = Float(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: i * 4, as: Int16.self))) / 32768
                right[i] = Float(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: i * 4 + 2, as: Int16.self))) / 32768
            }
        }
        return (left, right)
    }
}

/// How much sound may wait to be played. Over the limit it is dropped, so
/// delay cannot build up behind the picture.
public struct AudioBudget: Sendable {
    private let limit: Int
    private var queued = 0

    public init(limit: Int) { self.limit = limit }

    public mutating func accept(_ frames: Int) -> Bool {
        guard queued + frames <= limit else { return false }
        queued += frames
        return true
    }

    public mutating func reset() { queued = 0 }

    public mutating func played(_ frames: Int) { queued = max(0, queued - frames) }
}
