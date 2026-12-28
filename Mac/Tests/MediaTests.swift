// Build alongside Source/Capture.swift. Uses synthetic frames and samples only.
// Optional arguments: raw .h264 destination and packet fixture destination.
import AVFoundation
import Foundation

@main
struct MediaTests {
    static func main() throws {
        let planar = try testAudio(false)
        let interleaved = try testAudio(true)
        let frames = try testVideo()
        if CommandLine.arguments.count > 2 {
            var packets = Data()
            func append(_ type: UInt8, _ payload: Data) {
                packets.append(type)
                var length = UInt32(payload.count).bigEndian
                withUnsafeBytes(of: &length) { packets.append(contentsOf: $0) }
                packets.append(payload)
            }
            for frame in frames {
                append(frame.type, frame.data)
                append(3, planar)
                append(3, interleaved)
                append(3, planar)
            }
            try packets.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        }
    }

    static func testAudio(_ interleaved: Bool) throws -> Data {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2,
                                   interleaved: interleaved)!
        let audio = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480)!
        audio.frameLength = 480
        let channels = audio.floatChannelData!
        for i in 0..<480 {
            let level = Float(sin(Double(i) * .pi / 60)) / 16
            channels[0][i * audio.stride] = level
            channels[1][i * audio.stride] = level / 2
        }
        let timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000),
                                        presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        let sample = try CMSampleBuffer(dataBuffer: nil, formatDescription: format.formatDescription,
                                        numSamples: 480, sampleTimings: [timing], sampleSizes: [])
        try sample.setDataBuffer(fromAudioBufferList: audio.audioBufferList)
        let bytes = try RelayPCM().convert(sample)
        precondition(bytes.count == 480 * 4)
        bytes.withUnsafeBytes { bytes in
            let values = bytes.bindMemory(to: Int16.self)
            for i in 0..<480 {
                let expected = sin(Double(i) * .pi / 60)
                precondition(abs(Int(values[i * 2]) - Int(expected * 2048)) <= 2)
                precondition(abs(Int(values[i * 2 + 1]) - Int(expected * 1024)) <= 2)
            }
        }
        print("OK: 480 stereo frames (interleaved \(interleaved))")
        return bytes
    }

    static func testVideo() throws -> [RelayVideoEncoder.Packet] {
        let signal = DispatchSemaphore(value: 0)
        var frames: [RelayVideoEncoder.Packet] = []
        let encoder = try RelayVideoEncoder(width: 1280, height: 720, fps: 30) { result in
            frames.append(try! result.get())
            signal.signal()
        }
        var pixelBuffer: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:] as NSDictionary] as CFDictionary
        let status = CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                         attrs, &pixelBuffer)
        precondition(status == kCVReturnSuccess)
        let image = pixelBuffer!
        CVPixelBufferLockBaseAddress(image, [])
        for plane in 0...1 {
            let base = CVPixelBufferGetBaseAddressOfPlane(image, plane)!
            let length = CVPixelBufferGetBytesPerRowOfPlane(image, plane) * CVPixelBufferGetHeightOfPlane(image, plane)
            memset(base, plane == 0 ? 80 : 128, length)
        }
        CVPixelBufferUnlockBaseAddress(image, [])
        for i in 0..<35 {
            try encoder.encode(image, pts: 100_000 + UInt64(i) * 1_000_000 / 30)
            precondition(signal.wait(timeout: .now() + 2) == .success)
        }
        Thread.sleep(forTimeInterval: 1.1)
        try encoder.refreshIfIdle()
        precondition(signal.wait(timeout: .now() + 2) == .success)
        precondition(frames.count == 36)
        precondition(frames[0].type == 1 && frames[1].type == 2 && frames[30].type == 1 && frames[35].type == 1)
        let first = Data([0, 0, 0, 1])
        for frame in frames {
            precondition(frame.data.starts(with: first))
            if frame.type == 1 {
                precondition(frame.data[4] & 31 == 7)
                var types = [UInt8]()
                var offset = 0
                while let mark = frame.data.range(of: first, in: offset..<frame.data.count) {
                    offset = mark.upperBound
                    types.append(frame.data[offset] & 31)
                }
                precondition(types.contains(8) && types.contains(5), "Expected PPS and IDR, saw \(types)")
            }
        }
        if CommandLine.arguments.count > 1 {
            let stream = frames.reduce(into: Data()) { $0.append($1.data) }
            try stream.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
        }
        print("OK: 36 Annex B frames, periodic and idle IDR with SPS/PPS")
        return frames
    }
}
