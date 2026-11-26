import Foundation

/// Minimal RIFF/WAVE decoder for 16-bit integer or 32-bit float PCM.
/// Returns de-interleaved Float32 samples so they can go straight into an AVAudioPCMBuffer.
public struct WAV: Equatable, Sendable {
    public var sampleRate: Double
    public var channels: [[Float]]

    public var frameCount: Int { channels.first?.count ?? 0 }

    public enum DecodeError: Error, Equatable {
        case notWAV
        case unsupportedFormat(formatTag: UInt16, bitsPerSample: UInt16)
        case missingChunk(String)
    }

    public init(sampleRate: Double, channels: [[Float]]) {
        self.sampleRate = sampleRate
        self.channels = channels
    }

    public init(data: Data) throws {
        let bytes = [UInt8](data)
        guard bytes.count >= 12,
              bytes[0..<4] == [0x52, 0x49, 0x46, 0x46], // RIFF
              bytes[8..<12] == [0x57, 0x41, 0x56, 0x45]  // WAVE
        else { throw DecodeError.notWAV }

        var offset = 12
        var format: (tag: UInt16, channels: Int, rate: UInt32, bits: UInt16)?
        var pcm: ArraySlice<UInt8>?

        while offset + 8 <= bytes.count {
            let id = String(decoding: bytes[offset..<offset + 4], as: UTF8.self)
            let size = Int(bytes.le32(at: offset + 4))
            let body = offset + 8
            // Streaming writers sometimes put 0 or 0xFFFFFFFF as the data size.
            let end = (size == 0 || body + size > bytes.count) ? bytes.count : body + size
            switch id {
            case "fmt ":
                guard end - body >= 16 else { throw DecodeError.missingChunk("fmt ") }
                var tag = bytes.le16(at: body)
                let bits = bytes.le16(at: body + 14)
                if tag == 0xFFFE, end - body >= 26 { tag = bytes.le16(at: body + 24) } // WAVE_FORMAT_EXTENSIBLE
                format = (tag, Int(bytes.le16(at: body + 2)), bytes.le32(at: body + 4), bits)
            case "data":
                pcm = bytes[body..<end]
            default:
                break
            }
            offset = end + (size & 1) // chunks are word aligned
            if id == "data" { break }
        }

        guard let format else { throw DecodeError.missingChunk("fmt ") }
        guard let pcm else { throw DecodeError.missingChunk("data") }
        let channelCount = max(1, format.channels)
        sampleRate = Double(format.rate)

        switch (format.tag, format.bits) {
        case (1, 16):
            let frames = pcm.count / (2 * channelCount)
            var out = Array(repeating: [Float](repeating: 0, count: frames), count: channelCount)
            var i = pcm.startIndex
            for f in 0..<frames {
                for c in 0..<channelCount {
                    let v = Int16(bitPattern: UInt16(pcm[i]) | UInt16(pcm[i + 1]) << 8)
                    out[c][f] = Float(v) / 32768
                    i += 2
                }
            }
            channels = out
        case (3, 32):
            let frames = pcm.count / (4 * channelCount)
            var out = Array(repeating: [Float](repeating: 0, count: frames), count: channelCount)
            var i = pcm.startIndex
            for f in 0..<frames {
                for c in 0..<channelCount {
                    let bits = UInt32(pcm[i]) | UInt32(pcm[i + 1]) << 8 | UInt32(pcm[i + 2]) << 16 | UInt32(pcm[i + 3]) << 24
                    out[c][f] = Float(bitPattern: bits)
                    i += 4
                }
            }
            channels = out
        default:
            throw DecodeError.unsupportedFormat(formatTag: format.tag, bitsPerSample: format.bits)
        }
    }
}

private extension Array where Element == UInt8 {
    func le16(at i: Int) -> UInt16 { UInt16(self[i]) | UInt16(self[i + 1]) << 8 }
    func le32(at i: Int) -> UInt32 {
        UInt32(self[i]) | UInt32(self[i + 1]) << 8 | UInt32(self[i + 2]) << 16 | UInt32(self[i + 3]) << 24
    }
}
