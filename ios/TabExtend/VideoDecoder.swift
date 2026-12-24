import AVFoundation
import TabExtendKit
import VideoToolbox

/// Hardware H.264 decoding, each frame shown the moment it is decoded.
///
/// `decode` is called on the session's task; the counters are read elsewhere.
final class VideoDecoder: @unchecked Sendable {
    private let renderer: AVSampleBufferVideoRenderer
    private let lock = NSLock()
    private var session: VTDecompressionSession?
    private var format: CMVideoFormatDescription?
    private var parameterSets: (sps: Data, pps: Data)?
    private var frames = 0
    private var decodeTime = 0.0

    init(renderer: AVSampleBufferVideoRenderer) {
        self.renderer = renderer
    }

    deinit { invalidate() }

    /// Frames shown and their average decode time since the last call.
    func takeStats() -> (frames: Int, decodeMs: Double) {
        lock.withLock {
            defer {
                frames = 0
                decodeTime = 0
            }
            return (frames, frames == 0 ? 0 : decodeTime / Double(frames) * 1000)
        }
    }

    /// Decode and show one access unit. False if it could not be, so the
    /// computer should send a keyframe: later frames depend on this one.
    func decode(_ data: Data) -> Bool {
        let unit = H264.accessUnit(data)
        if let sps = unit.sps, let pps = unit.pps, parameterSets?.sps != sps || parameterSets?.pps != pps {
            invalidate()
            parameterSets = (sps, pps)
        }
        if session == nil { makeSession() }
        guard let session, let format, !unit.avcc.isEmpty, let sample = sampleBuffer(unit.avcc, format) else {
            return false
        }
        let started = CACurrentMediaTime()
        var shown = false
        // Without the asynchronous flag the handler runs before this returns.
        let status = VTDecompressionSessionDecodeFrame(
            session, sampleBuffer: sample, flags: [], infoFlagsOut: nil
        ) { [renderer] status, _, image, _, _ in
            guard status == noErr, let image else { return }
            shown = Self.show(image, on: renderer)
        }
        if status != noErr {
            // E.g. the session is lost after the app was in the background.
            invalidate()
            return false
        }
        if shown {
            lock.withLock {
                frames += 1
                decodeTime += CACurrentMediaTime() - started
            }
        }
        return shown
    }

    private func invalidate() {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
        format = nil
    }

    private func makeSession() {
        guard let parameterSets else { return }
        var description: CMVideoFormatDescription?
        parameterSets.sps.withUnsafeBytes { sps in
            parameterSets.pps.withUnsafeBytes { pps in
                let pointers = [
                    sps.bindMemory(to: UInt8.self).baseAddress!, pps.bindMemory(to: UInt8.self).baseAddress!,
                ]
                let sizes = [sps.count, pps.count]
                CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: nil, parameterSetCount: 2, parameterSetPointers: pointers, parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4, formatDescriptionOut: &description)
            }
        }
        guard let description else { return }
        let buffers: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]]
        var created: VTDecompressionSession?
        VTDecompressionSessionCreate(
            allocator: nil, formatDescription: description, decoderSpecification: nil,
            imageBufferAttributes: buffers as CFDictionary, outputCallback: nil,
            decompressionSessionOut: &created)
        guard let created else { return }
        VTSessionSetProperty(created, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        session = created
        format = description
    }

    private func sampleBuffer(_ avcc: Data, _ format: CMVideoFormatDescription) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        guard
            CMBlockBufferCreateWithMemoryBlock(
                allocator: nil, memoryBlock: nil, blockLength: avcc.count, blockAllocator: nil,
                customBlockSource: nil, offsetToData: 0, dataLength: avcc.count, flags: 0, blockBufferOut: &block)
                == noErr, let block
        else { return nil }
        let copied = avcc.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: avcc.count)
        }
        guard copied == noErr else { return nil }
        var sample: CMSampleBuffer?
        var size = avcc.count
        CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 0,
            sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
        return sample
    }

    private static func show(_ image: CVImageBuffer, on renderer: AVSampleBufferVideoRenderer) -> Bool {
        var description: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &description)
        guard let description else { return false }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: image, formatDescription: description, sampleTiming: &timing,
            sampleBufferOut: &sample)
        guard let sample,
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
            CFArrayGetCount(attachments) > 0
        else { return false }
        let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
        CFDictionarySetValue(
            first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
            Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding { renderer.flush() }
        renderer.enqueue(sample)
        return true
    }
}
