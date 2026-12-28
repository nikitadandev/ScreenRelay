import AVFoundation
import ScreenCaptureKit
import VideoToolbox

enum Sizing: String {
    case fit, stretch, crop

    func configure(_ config: SCStreamConfiguration, source: CGSize) {
        let w = CGFloat(config.width), h = CGFloat(config.height)
        let full = CGRect(x: 0, y: 0, width: w, height: h)
        config.scalesToFit = true
        config.preservesAspectRatio = self == .fit
        config.destinationRect = full
        guard source.width > 0, source.height > 0 else { return }
        switch self {
        case .stretch: break
        case .crop:
            // ScreenCaptureKit takes the source rectangle in display points.
            let scale = min(source.width / w, source.height / h)
            config.sourceRect = CGRect(x: (source.width - w * scale) / 2,
                                       y: (source.height - h * scale) / 2,
                                       width: w * scale, height: h * scale)
        case .fit:
            // Even output coordinates for 4:2:0.
            let scale = min(w / source.width, h / source.height)
            let width = Int((source.width * scale / 2).rounded()) * 2
            let height = Int((source.height * scale / 2).rounded()) * 2
            config.destinationRect = CGRect(x: (config.width - width) / 4 * 2,
                                            y: (config.height - height) / 4 * 2,
                                            width: width, height: height)
        }
    }
}

private struct CaptureFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// All capture state and outgoing packets are serialized on queue. A new generation
// invalidates callbacks from the previous stream, including pending encoder output.
final class ScreenCapture: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private static let black = CGColor(gray: 0, alpha: 1)
    private let queue = DispatchQueue(label: "local.screenrelay.capture", qos: .userInitiated)
    private let onPacket: (UInt8, UInt64, Data) -> Void
    private let onError: (String) -> Void
    private var generation: UUID?
    private var stream: SCStream?
    private var video: RelayVideoEncoder?
    private var sound: RelayPCM?
    private var refresh: DispatchSourceTimer?

    init(onPacket: @escaping (UInt8, UInt64, Data) -> Void, onError: @escaping (String) -> Void) {
        self.onPacket = onPacket
        self.onError = onError
        super.init()
    }

    func start(displayID: CGDirectDisplayID, maxWidth: Int, fps: Int, audio: Bool, sizing: Sizing = .stretch, virtual: Bool = false) async throws {
        let id = UUID()
        try queue.sync {
            guard generation == nil else { throw CaptureFailure("Трансляция уже запущена.") }
            generation = id
        }
        do {
            var match: SCDisplay?
            for attempt in 0..<(virtual ? 10 : 1) {
                try Task.checkCancellation()
                if attempt > 0 { try await Task.sleep(nanoseconds: 150_000_000) }
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                match = content.displays.first { $0.displayID == displayID }
                if let match, !virtual || (match.width == 1920 && match.height == 1080) { break }
                match = nil
            }
            guard let display = match else {
                throw CaptureFailure(virtual ? "macOS не предоставила доступ ко второму монитору. Подключите ТВ заново." :
                                        "Выбранный экран отключён. Выберите другой экран.")
            }
            if virtual && (CGDisplayIsMain(displayID) != 0 || CGDisplayIsInMirrorSet(displayID) != 0) {
                throw CaptureFailure("Отключите видеоповтор в настройках дисплеев macOS.")
            }
            try Task.checkCancellation()
            let source = SCContentFilter(display: display, excludingWindows: [])
            let config = SCStreamConfiguration()
            config.width = maxWidth
            config.height = maxWidth * 9 / 16
            config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            config.colorMatrix = kCVImageBufferYCbCrMatrix_ITU_R_709_2
            config.colorSpaceName = CGColorSpace.itur_709
            config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
            config.queueDepth = 5
            config.backgroundColor = Self.black
            sizing.configure(config, source: source.contentRect.size)
            config.showsCursor = true
            config.capturesAudio = audio
            config.sampleRate = 48_000
            config.channelCount = 2
            config.excludesCurrentProcessAudio = true
            config.streamName = "ScreenRelay"

            let input = SCStream(filter: source, configuration: config, delegate: self)
            try input.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            if audio { try input.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
            try queue.sync {
                guard generation == id else { throw CancellationError() }
                let encoder = try RelayVideoEncoder(width: config.width, height: config.height, fps: fps) {
                    [weak self] result in
                    self?.queue.async { [weak self] in
                        guard let self, self.generation == id else { return }
                        switch result {
                        case let .success(packet):
                            self.onPacket(packet.type, packet.pts, packet.data)
                        case let .failure(error):
                            self.fail(error.localizedDescription)
                        }
                    }
                }
                video = encoder
                sound = audio ? RelayPCM() : nil
                stream = input
            }
            try await input.startCapture()
            guard queue.sync(execute: { generation == id }) else {
                try? await input.stopCapture()
                throw CancellationError()
            }
            try Task.checkCancellation()
            queue.sync {
                guard generation == id else { return }
                let timer = DispatchSource.makeTimerSource(queue: queue)
                timer.schedule(deadline: .now() + .milliseconds(500), repeating: .milliseconds(250))
                timer.setEventHandler { [weak self] in
                    guard let self, self.generation == id else { return }
                    do { try self.video?.refreshIfIdle() }
                    catch { self.fail(error.localizedDescription) }
                }
                refresh = timer
                timer.resume()
            }
        } catch {
            let obsolete = queue.sync { generation == id ? detach() : nil }
            try? await obsolete?.stopCapture()
            throw error
        }
    }

    func stop() async {
        let old = queue.sync { detach() }
        try? await old?.stopCapture()
    }

    private func detach() -> SCStream? {
        generation = nil
        refresh?.cancel()
        refresh = nil
        video = nil
        sound = nil
        defer { stream = nil }
        return stream
    }

    private func fail(_ message: String) {
        guard let old = detach() else { return }
        Task { try? await old.stopCapture() }
        onError(message)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { [weak self] in
            guard let self, self.stream === stream else { return }
            self.fail("Захват остановлен. \(error.localizedDescription)")
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard self.stream === stream, sample.isValid else { return }
        do {
            switch type {
            case .screen:
                let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                    as? [[SCStreamFrameInfo: Any]]
                if let raw = attachments?.first?[.status] as? Int,
                   let state = SCFrameStatus(rawValue: raw) {
                    switch state {
                    case .complete, .started: break
                    case .idle: return
                    case .blank, .suspended, .stopped:
                        fail("Захват экрана приостановлен. Запустите трансляцию заново.")
                        return
                    @unknown default: return
                    }
                }
                guard sample.dataReadiness == .ready, let image = sample.imageBuffer,
                      let pts = Self.timestamp(sample) else { return }
                try video?.encode(image, pts: pts)
            case .audio:
                guard sample.dataReadiness == .ready, sample.numSamples > 0,
                      let pts = Self.timestamp(sample), let sound else { return }
                let bytes = try sound.convert(sample)
                if !bytes.isEmpty { onPacket(3, pts, bytes) }
            default: break
            }
        } catch {
            fail(error.localizedDescription)
        }
    }

    // Audio and video from one SCStream share a presentation clock.
    private static func timestamp(_ buffer: CMSampleBuffer) -> UInt64? {
        let time = buffer.presentationTimeStamp.convertScale(1_000_000, method: .default)
        return time.isNumeric && time.value >= 0 ? UInt64(time.value) : nil
    }
}

// ScreenCaptureKit normally delivers two planar Float32 channels. Let Core Audio
// handle interleaving, clipping and conversion to signed 16-bit native (LE) samples.
final class RelayPCM {
    private let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000,
                                      channels: 2, interleaved: true)!
    private var converter: AVAudioConverter?

    func convert(_ sample: CMSampleBuffer) throws -> Data {
        guard let format = sample.formatDescription else { throw CaptureFailure("Нет формата аудио.") }
        let source = AVAudioFormat(cmAudioFormatDescription: format)
        guard source.sampleRate == target.sampleRate, source.channelCount == 2 else {
            throw CaptureFailure("Не удалось получить стереозвук 48 кГц.")
        }
        if converter?.inputFormat != source {
            converter = AVAudioConverter(from: source, to: target)
        }
        let count = AVAudioFrameCount(sample.numSamples)
        guard let converter,
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: count),
              let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: count) else {
            throw CaptureFailure("Не удалось подготовить аудиобуфер.")
        }
        input.frameLength = count
        try sample.copyPCMData(fromRange: 0..<sample.numSamples, into: input.mutableAudioBufferList)
        try converter.convert(to: output, from: input)
        let buffer = output.audioBufferList.pointee.mBuffers
        guard let bytes = buffer.mData else { throw CaptureFailure("Нет данных аудио.") }
        return Data(bytes: bytes, count: Int(buffer.mDataByteSize))
    }
}

final class RelayVideoEncoder {
    struct Packet {
        let type: UInt8
        let pts: UInt64
        let data: Data
    }

    private let session: VTCompressionSession
    private let output: (Result<Packet, Error>) -> Void
    private var latest: CVPixelBuffer?
    private var latestWallTime: UInt64 = 0
    private var latestPTS: UInt64 = 0
    private var keyPTS: UInt64?

    init(width: Int, height: Int, fps: Int, output: @escaping (Result<Packet, Error>) -> Void) throws {
        self.output = output
        var encoder: VTCompressionSession?
        let lowLatency = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true] as CFDictionary
        // Older Macs can still use the standard real-time encoder.
        var rc: OSStatus = 0
        for spec in [lowLatency, nil] {
            rc = VTCompressionSessionCreate(
                allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_H264,
                encoderSpecification: spec, imageBufferAttributes: nil, compressedDataAllocator: nil,
                outputCallback: nil, refcon: nil, compressionSessionOut: &encoder)
            if rc == noErr, encoder != nil { break }
        }
        guard rc == noErr, let encoder else {
            throw CaptureFailure("Не удалось запустить кодировщик H.264 (\(rc)).")
        }
        session = encoder
        let bitrate = max(1_500_000, width * height * (fps > 30 ? 6 : 4))
        let required: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_ExpectedFrameRate: fps,
            kVTCompressionPropertyKey_AverageBitRate: bitrate,
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_High_AutoLevel
        ]
        for (key, value) in required {
            let status = VTSessionSetProperty(encoder, key: key, value: value as CFTypeRef)
            guard status == noErr else {
                throw CaptureFailure("Параметр H.264 \(key) недоступен (\(status)).")
            }
        }
        VTSessionSetProperty(encoder, key: kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality,
                             value: kCFBooleanTrue)
        VTSessionSetProperty(encoder, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: fps as CFNumber)
        let status = VTCompressionSessionPrepareToEncodeFrames(encoder)
        guard status == noErr else { throw CaptureFailure("Не удалось подготовить H.264 (\(status)).") }
    }

    deinit { VTCompressionSessionInvalidate(session) }

    // On static screens ScreenCaptureKit can stop emitting images indefinitely.
    // Keep a single IOSurface and periodically send a fresh random access point.
    func refreshIfIdle() throws {
        guard let latest else { return }
        let delta = (DispatchTime.now().uptimeNanoseconds - latestWallTime) / 1_000
        guard delta >= 1_000_000 else { return }
        try encode(latest, pts: latestPTS + delta)
    }

    func encode(_ image: CVPixelBuffer, pts: UInt64) throws {
        let timestamp = max(pts, latestPTS + 1)
        latest = image
        latestWallTime = DispatchTime.now().uptimeNanoseconds
        latestPTS = timestamp
        let force = keyPTS.map { timestamp - $0 >= 1_000_000 } ?? true
        if force { keyPTS = timestamp }
        let options = force ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        let time = CMTime(value: Int64(timestamp), timescale: 1_000_000)
        let rc = VTCompressionSessionEncodeFrame(session, imageBuffer: image, presentationTimeStamp: time,
                                                  duration: .invalid, frameProperties: options,
                                                  infoFlagsOut: nil) { [output] status, flags, sample in
            if flags.contains(.frameDropped) { return }
            guard status == noErr, let sample else {
                output(.failure(CaptureFailure("Ошибка кодирования H.264 (\(status)).")))
                return
            }
            output(Result { try Self.annexB(sample, timestamp: timestamp) })
        }
        guard rc == noErr else { throw CaptureFailure("Ошибка отправки кадра H.264 (\(rc)).") }
    }

    private static func annexB(_ sample: CMSampleBuffer, timestamp: UInt64) throws -> Packet {
        let malformed = CaptureFailure("Некорректный кадр H.264.")
        guard let block = sample.dataBuffer, let format = sample.formatDescription,
              let length = format.nalUnitHeaderLength, (1...4).contains(length) else { throw malformed }
        let key = sample.sampleAttachments.first?[.notSync] as? Bool != true
        let start: [UInt8] = [0, 0, 0, 1]
        var payload = Data(capacity: block.dataLength + 128)
        if key {
            guard format.parameterSets.count >= 2 else { throw malformed }
            for parameter in format.parameterSets {
                payload.append(contentsOf: start)
                payload.append(parameter)
            }
        }
        try block.withContiguousStorage { bytes in
            var i = 0
            while i < bytes.count {
                guard i + length <= bytes.count else { throw malformed }
                var size = 0
                for _ in 0..<length {
                    size = size << 8 | Int(bytes[i])
                    i += 1
                }
                guard size > 0, size <= bytes.count - i else { throw malformed }
                payload.append(contentsOf: start)
                payload.append(contentsOf: bytes[i..<(i + size)])
                i += size
            }
        }
        return Packet(type: key ? 1 : 2, pts: timestamp, data: payload)
    }
}
