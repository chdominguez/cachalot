import Foundation

/// The NaCl primitives Orca's encrypted runtime protocol uses, in plain Swift:
/// XSalsa20-Poly1305 `secretbox` and the HSalsa20 step of `box.before`.
/// Verified against libsodium in the unit tests. (X25519 comes from CryptoKit.)
public enum NaCl {
    public static let keyLength = 32
    public static let nonceLength = 24
    public static let macLength = 16

    public enum Failure: Error { case badLength, forged }

    /// `crypto_secretbox_easy`: returns MAC (16 bytes) followed by the ciphertext.
    public static func secretbox(_ message: [UInt8], nonce: [UInt8], key: [UInt8]) throws -> [UInt8] {
        guard nonce.count == nonceLength, key.count == keyLength else { throw Failure.badLength }
        var stream = [UInt8](repeating: 0, count: 32) + message
        xsalsa20XOR(&stream, nonce: nonce, key: key)
        let polyKey = Array(stream[0..<32])
        let cipher = Array(stream[32...])
        return poly1305(cipher, key: polyKey) + cipher
    }

    /// `crypto_secretbox_open_easy`.
    public static func secretboxOpen(_ box: [UInt8], nonce: [UInt8], key: [UInt8]) throws -> [UInt8] {
        guard nonce.count == nonceLength, key.count == keyLength, box.count >= macLength else { throw Failure.badLength }
        let mac = Array(box[0..<macLength])
        let cipher = Array(box[macLength...])
        var polyKey = [UInt8](repeating: 0, count: 32)
        xsalsa20XOR(&polyKey, nonce: nonce, key: key)
        guard constantTimeEqual(poly1305(cipher, key: polyKey), mac) else { throw Failure.forged }
        var stream = [UInt8](repeating: 0, count: 32) + cipher
        xsalsa20XOR(&stream, nonce: nonce, key: key)
        return Array(stream[32...])
    }

    /// `crypto_box_beforenm` given the raw X25519 shared point: HSalsa20(shared, zero nonce).
    public static func boxBeforeNM(x25519Shared: [UInt8]) -> [UInt8] {
        hsalsa20(key: x25519Shared, nonce16: [UInt8](repeating: 0, count: 16))
    }

    // MARK: Salsa20

    private static let sigma: [UInt32] = [0x6170_7865, 0x3320_646E, 0x7962_2D32, 0x6B20_6574]

    @inline(__always) private static func rotl(_ v: UInt32, _ n: UInt32) -> UInt32 { (v << n) | (v >> (32 - n)) }

    private static func doubleRounds(_ x: inout [UInt32]) {
        for _ in 0..<10 {
            // Columns
            x[4] ^= rotl(x[0] &+ x[12], 7); x[8] ^= rotl(x[4] &+ x[0], 9)
            x[12] ^= rotl(x[8] &+ x[4], 13); x[0] ^= rotl(x[12] &+ x[8], 18)
            x[9] ^= rotl(x[5] &+ x[1], 7); x[13] ^= rotl(x[9] &+ x[5], 9)
            x[1] ^= rotl(x[13] &+ x[9], 13); x[5] ^= rotl(x[1] &+ x[13], 18)
            x[14] ^= rotl(x[10] &+ x[6], 7); x[2] ^= rotl(x[14] &+ x[10], 9)
            x[6] ^= rotl(x[2] &+ x[14], 13); x[10] ^= rotl(x[6] &+ x[2], 18)
            x[3] ^= rotl(x[15] &+ x[11], 7); x[7] ^= rotl(x[3] &+ x[15], 9)
            x[11] ^= rotl(x[7] &+ x[3], 13); x[15] ^= rotl(x[11] &+ x[7], 18)
            // Rows
            x[1] ^= rotl(x[0] &+ x[3], 7); x[2] ^= rotl(x[1] &+ x[0], 9)
            x[3] ^= rotl(x[2] &+ x[1], 13); x[0] ^= rotl(x[3] &+ x[2], 18)
            x[6] ^= rotl(x[5] &+ x[4], 7); x[7] ^= rotl(x[6] &+ x[5], 9)
            x[4] ^= rotl(x[7] &+ x[6], 13); x[5] ^= rotl(x[4] &+ x[7], 18)
            x[11] ^= rotl(x[10] &+ x[9], 7); x[8] ^= rotl(x[11] &+ x[10], 9)
            x[9] ^= rotl(x[8] &+ x[11], 13); x[10] ^= rotl(x[9] &+ x[8], 18)
            x[12] ^= rotl(x[15] &+ x[14], 7); x[13] ^= rotl(x[12] &+ x[15], 9)
            x[14] ^= rotl(x[13] &+ x[12], 13); x[15] ^= rotl(x[14] &+ x[13], 18)
        }
    }

    private static func words(_ b: ArraySlice<UInt8>) -> [UInt32] {
        stride(from: b.startIndex, to: b.endIndex, by: 4).map {
            UInt32(b[$0]) | UInt32(b[$0 + 1]) << 8 | UInt32(b[$0 + 2]) << 16 | UInt32(b[$0 + 3]) << 24
        }
    }

    private static func state(key: [UInt8], nonce16: [UInt8]) -> [UInt32] {
        let k = words(key[0..<32]), n = words(nonce16[0..<16])
        return [sigma[0], k[0], k[1], k[2], k[3], sigma[1], n[0], n[1], n[2], n[3], sigma[2], k[4], k[5], k[6], k[7], sigma[3]]
    }

    static func hsalsa20(key: [UInt8], nonce16: [UInt8]) -> [UInt8] {
        var x = state(key: key, nonce16: nonce16)
        doubleRounds(&x)
        var out: [UInt8] = []
        out.reserveCapacity(32)
        for i in [0, 5, 10, 15, 6, 7, 8, 9] { out += withUnsafeBytes(of: x[i].littleEndian, Array.init) }
        return out
    }

    /// XORs `data` in place with the XSalsa20 keystream (block counter from 0).
    static func xsalsa20XOR(_ data: inout [UInt8], nonce: [UInt8], key: [UInt8]) {
        let subkey = hsalsa20(key: key, nonce16: Array(nonce[0..<16]))
        var counter: UInt64 = 0
        var offset = 0
        while offset < data.count {
            var block16 = Array(nonce[16..<24])
            block16 += withUnsafeBytes(of: counter.littleEndian, Array.init)
            let input = state(key: subkey, nonce16: block16)
            var x = input
            doubleRounds(&x)
            for i in 0..<16 {
                let w = (x[i] &+ input[i]).littleEndian
                for j in 0..<4 {
                    let idx = offset + i * 4 + j
                    if idx < data.count { data[idx] ^= UInt8(truncatingIfNeeded: w >> (8 * UInt32(j))) }
                }
            }
            offset += 64
            counter += 1
        }
    }

    // MARK: Poly1305 (26-bit limbs, after poly1305-donna)

    static func poly1305(_ m: [UInt8], key: [UInt8]) -> [UInt8] {
        func le32(_ a: [UInt8], _ i: Int) -> UInt32 {
            UInt32(a[i]) | UInt32(a[i + 1]) << 8 | UInt32(a[i + 2]) << 16 | UInt32(a[i + 3]) << 24
        }
        let mask: UInt32 = 0x3FF_FFFF
        let r0 = le32(key, 0) & 0x3FF_FFFF
        let r1 = (le32(key, 3) >> 2) & 0x3FF_FF03
        let r2 = (le32(key, 6) >> 4) & 0x3FF_C0FF
        let r3 = (le32(key, 9) >> 6) & 0x3F0_3FFF
        let r4 = (le32(key, 12) >> 8) & 0x00F_FFFF
        let s1 = r1 &* 5, s2 = r2 &* 5, s3 = r3 &* 5, s4 = r4 &* 5
        var h0: UInt32 = 0, h1: UInt32 = 0, h2: UInt32 = 0, h3: UInt32 = 0, h4: UInt32 = 0

        var i = 0
        while i < m.count {
            var block = [UInt8](repeating: 0, count: 17)
            let n = min(16, m.count - i)
            for j in 0..<n { block[j] = m[i + j] }
            let hibit: UInt32
            if n == 16 { hibit = 1 << 24 } else { block[n] = 1; hibit = 0 }
            h0 = h0 &+ (le32(block, 0) & mask)
            h1 = h1 &+ ((le32(block, 3) >> 2) & mask)
            h2 = h2 &+ ((le32(block, 6) >> 4) & mask)
            h3 = h3 &+ ((le32(block, 9) >> 6) & mask)
            h4 = h4 &+ ((le32(block, 12) >> 8) | hibit)

            func mul(_ a: UInt32, _ b: UInt32) -> UInt64 { UInt64(a) * UInt64(b) }
            let d0 = mul(h0, r0) + mul(h1, s4) + mul(h2, s3) + mul(h3, s2) + mul(h4, s1)
            var d1 = mul(h0, r1) + mul(h1, r0) + mul(h2, s4) + mul(h3, s3) + mul(h4, s2)
            var d2 = mul(h0, r2) + mul(h1, r1) + mul(h2, r0) + mul(h3, s4) + mul(h4, s3)
            var d3 = mul(h0, r3) + mul(h1, r2) + mul(h2, r1) + mul(h3, r0) + mul(h4, s4)
            var d4 = mul(h0, r4) + mul(h1, r3) + mul(h2, r2) + mul(h3, r1) + mul(h4, r0)
            var c = UInt32(d0 >> 26); h0 = UInt32(truncatingIfNeeded: d0) & mask
            d1 += UInt64(c); c = UInt32(d1 >> 26); h1 = UInt32(truncatingIfNeeded: d1) & mask
            d2 += UInt64(c); c = UInt32(d2 >> 26); h2 = UInt32(truncatingIfNeeded: d2) & mask
            d3 += UInt64(c); c = UInt32(d3 >> 26); h3 = UInt32(truncatingIfNeeded: d3) & mask
            d4 += UInt64(c); c = UInt32(d4 >> 26); h4 = UInt32(truncatingIfNeeded: d4) & mask
            h0 = h0 &+ c &* 5; c = h0 >> 26; h0 &= mask
            h1 = h1 &+ c
            i += 16
        }

        var c = h1 >> 26; h1 &= mask
        h2 = h2 &+ c; c = h2 >> 26; h2 &= mask
        h3 = h3 &+ c; c = h3 >> 26; h3 &= mask
        h4 = h4 &+ c; c = h4 >> 26; h4 &= mask
        h0 = h0 &+ c &* 5; c = h0 >> 26; h0 &= mask
        h1 = h1 &+ c

        var g0 = h0 &+ 5; c = g0 >> 26; g0 &= mask
        var g1 = h1 &+ c; c = g1 >> 26; g1 &= mask
        var g2 = h2 &+ c; c = g2 >> 26; g2 &= mask
        var g3 = h3 &+ c; c = g3 >> 26; g3 &= mask
        var g4 = h4 &+ c &- (1 << 26)

        var sel = (g4 >> 31) &- 1 // all ones if h >= p (use g)
        g0 &= sel; g1 &= sel; g2 &= sel; g3 &= sel; g4 &= sel
        sel = ~sel
        h0 = (h0 & sel) | g0; h1 = (h1 & sel) | g1; h2 = (h2 & sel) | g2; h3 = (h3 & sel) | g3; h4 = (h4 & sel) | g4

        h0 = h0 | (h1 << 26)
        h1 = (h1 >> 6) | (h2 << 20)
        h2 = (h2 >> 12) | (h3 << 14)
        h3 = (h3 >> 18) | (h4 << 8)

        var f = UInt64(h0) + UInt64(le32(key, 16)); h0 = UInt32(truncatingIfNeeded: f)
        f = UInt64(h1) + UInt64(le32(key, 20)) + (f >> 32); h1 = UInt32(truncatingIfNeeded: f)
        f = UInt64(h2) + UInt64(le32(key, 24)) + (f >> 32); h2 = UInt32(truncatingIfNeeded: f)
        f = UInt64(h3) + UInt64(le32(key, 28)) + (f >> 32); h3 = UInt32(truncatingIfNeeded: f)

        var out: [UInt8] = []
        for w in [h0, h1, h2, h3] { out += withUnsafeBytes(of: w.littleEndian, Array.init) }
        return out
    }

    static func constantTimeEqual(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in a.indices { diff |= a[i] ^ b[i] }
        return diff == 0
    }
}

extension Array where Element == UInt8 {
    public init?(hex: String) {
        var out: [UInt8] = []
        var it = hex.makeIterator()
        while let a = it.next() {
            guard let b = it.next(), let v = UInt8(String([a, b]), radix: 16) else { return nil }
            out.append(v)
        }
        self = out
    }

    public var hex: String { map { String(format: "%02x", $0) }.joined() }
}
