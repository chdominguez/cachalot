import Foundation
import Testing
@testable import CachalotCore

struct WAVTests {
    static func wav16(rate: UInt32, samples: [Int16], extraChunk: Bool = false) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(0); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        if extraChunk { d.append(contentsOf: Array("LIST".utf8)); u32(3); d.append(contentsOf: [1, 2, 3, 0]) }
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(samples.count * 2))
        for s in samples { withUnsafeBytes(of: s.littleEndian) { d.append(contentsOf: $0) } }
        return d
    }

    @Test func decodes16BitMono24k() throws {
        let w = try WAV(data: Self.wav16(rate: 24000, samples: [0, 16384, -32768]))
        #expect(w.sampleRate == 24000)
        #expect(w.channels.count == 1)
        #expect(w.channels[0] == [0, 0.5, -1])
    }

    @Test func skipsUnknownOddSizedChunks() throws {
        let w = try WAV(data: Self.wav16(rate: 24000, samples: [8192], extraChunk: true))
        #expect(w.channels[0] == [0.25])
    }

    @Test func rejectsNonWAV() {
        #expect(throws: WAV.DecodeError.notWAV) { try WAV(data: Data("<html>404</html>".utf8)) }
    }
}
