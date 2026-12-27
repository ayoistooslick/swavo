import Foundation

/// Length-prefixed frames over a TLS connection: [u32 length][u8 type][payload].
/// Same format as Frames.kt / Frames.cs.
public final class FrameStream {
    public let conn: TlsConnection
    private let writeLock = NSLock()
    private var _closed = false
    private let closedLock = NSLock()

    public init(_ conn: TlsConnection) {
        self.conn = conn
    }

    public var closed: Bool {
        closedLock.lock()
        defer { closedLock.unlock() }
        return _closed
    }

    private func readFully(_ n: Int) -> Data? {
        var out = Data(capacity: n)
        while out.count < n {
            let want = n - out.count
            guard let chunk = conn.read(want), !chunk.isEmpty else { return nil }
            out.append(chunk)
            if closed { return nil }
        }
        return out
    }

    public func read() -> Frame? {
        guard let header = readFully(5) else { return nil }
        let h = [UInt8](header)
        let len = (Int(h[0]) << 24) | (Int(h[1]) << 16) | (Int(h[2]) << 8) | Int(h[3])
        if len < 0 || len > MAX_FRAME { return nil }
        let payload: Data
        if len > 0 {
            guard let p = readFully(len) else { return nil }
            payload = p
        } else {
            payload = Data()
        }
        return Frame(type: Int(h[4]), payload: payload)
    }

    public func write(_ type: Int, _ payload: Data) throws {
        if payload.count > MAX_FRAME { throw SwError.message("payload too large") }
        if closed { throw SwError.message("stream closed") }
        var frame = Data(capacity: payload.count + 5)
        let len = UInt32(payload.count)
        frame.append(UInt8((len >> 24) & 0xff))
        frame.append(UInt8((len >> 16) & 0xff))
        frame.append(UInt8((len >> 8) & 0xff))
        frame.append(UInt8(len & 0xff))
        frame.append(UInt8(type & 0xff))
        frame.append(payload)
        writeLock.lock()
        defer { writeLock.unlock() }
        if closed { throw SwError.message("stream closed") }
        try conn.writeAll(frame)
    }

    public func writeJson(_ type: Int, _ obj: JObj) throws {
        try write(type, encodeJson(obj))
    }

    public func json(_ frame: Frame) -> JObj {
        return decodeJson(frame.payload) ?? [:]
    }

    public func close() {
        closedLock.lock()
        _closed = true
        closedLock.unlock()
        conn.close()
    }
}

public struct Frame {
    public let type: Int
    public let payload: Data

    public init(type: Int, payload: Data) {
        self.type = type
        self.payload = payload
    }
}
