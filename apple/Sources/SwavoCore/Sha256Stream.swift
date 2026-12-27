import Foundation

/// Streaming SHA-256 (FIPS 180-4). swift-crypto only offers one-shot hashing, and SWAVO
/// hashes files larger than memory in 128 KB chunks on the other two platforms too.
public struct Sha256Stream {
    private var h: [UInt32] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ]
    private var buffer = [UInt8](repeating: 0, count: 64)
    private var bufferLen = 0
    private var totalLen: UInt64 = 0

    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    public init() {}

    private static func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 {
        return (x >> n) | (x << (32 - n))
    }

    private mutating func compress(_ block: [UInt8], _ offset: Int) {
        var w = [UInt32](repeating: 0, count: 64)
        for i in 0..<16 {
            let j = offset + i * 4
            w[i] = (UInt32(block[j]) << 24) | (UInt32(block[j + 1]) << 16) | (UInt32(block[j + 2]) << 8) | UInt32(block[j + 3])
        }
        for i in 16..<64 {
            let s0 = Sha256Stream.rotr(w[i - 15], 7) ^ Sha256Stream.rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
            let s1 = Sha256Stream.rotr(w[i - 2], 17) ^ Sha256Stream.rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
            w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
        }
        var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7]
        for i in 0..<64 {
            let s1 = Sha256Stream.rotr(e, 6) ^ Sha256Stream.rotr(e, 11) ^ Sha256Stream.rotr(e, 25)
            let ch = (e & f) ^ (~e & g)
            let temp1 = hh &+ s1 &+ ch &+ Sha256Stream.k[i] &+ w[i]
            let s0 = Sha256Stream.rotr(a, 2) ^ Sha256Stream.rotr(a, 13) ^ Sha256Stream.rotr(a, 22)
            let maj = (a & b) ^ (a & c) ^ (b & c)
            let temp2 = s0 &+ maj
            hh = g
            g = f
            f = e
            e = d &+ temp1
            d = c
            c = b
            b = a
            a = temp1 &+ temp2
        }
        h[0] = h[0] &+ a
        h[1] = h[1] &+ b
        h[2] = h[2] &+ c
        h[3] = h[3] &+ d
        h[4] = h[4] &+ e
        h[5] = h[5] &+ f
        h[6] = h[6] &+ g
        h[7] = h[7] &+ hh
    }

    public mutating func update(_ data: Data) {
        totalLen &+= UInt64(data.count)
        var idx = data.startIndex
        let end = data.endIndex
        if bufferLen > 0 {
            while bufferLen < 64 && idx < end {
                buffer[bufferLen] = data[idx]
                bufferLen += 1
                idx += 1
            }
            if bufferLen == 64 {
                compress(buffer, 0)
                bufferLen = 0
            }
        }
        while end - idx >= 64 {
            let block = Array(data[idx..<(idx + 64)])
            compress(block, 0)
            idx += 64
        }
        while idx < end {
            buffer[bufferLen] = data[idx]
            bufferLen += 1
            idx += 1
        }
    }

    public mutating func finalize() -> Data {
        let bitLen = totalLen &* 8
        buffer[bufferLen] = 0x80
        bufferLen += 1
        if bufferLen > 56 {
            while bufferLen < 64 { buffer[bufferLen] = 0; bufferLen += 1 }
            compress(buffer, 0)
            bufferLen = 0
        }
        while bufferLen < 56 { buffer[bufferLen] = 0; bufferLen += 1 }
        for i in 0..<8 {
            buffer[56 + i] = UInt8((bitLen >> (56 - 8 * UInt64(i))) & 0xff)
        }
        compress(buffer, 0)
        var out = Data(capacity: 32)
        for v in h {
            out.append(UInt8((v >> 24) & 0xff))
            out.append(UInt8((v >> 16) & 0xff))
            out.append(UInt8((v >> 8) & 0xff))
            out.append(UInt8(v & 0xff))
        }
        return out
    }

    public static func hex(_ data: Data) -> String {
        var s = Sha256Stream()
        s.update(data)
        return SwCrypto.hex(s.finalize())
    }

    public static func hexFile(_ url: URL) -> String {
        var s = Sha256Stream()
        guard let h = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? h.close() }
        while true {
            let d = (try? h.read(upToCount: CHUNK_SIZE)) ?? Data()
            if d.isEmpty { break }
            s.update(d)
        }
        return SwCrypto.hex(s.finalize())
    }
}
