import Foundation
import CSMC

/// Thin Swift wrapper around the shared CSMC C library (read access).
final class SMCClient {
    private var handle: OpaquePointer?

    init?() {
        guard let h = smc_open() else {
            return nil
        }
        handle = h
    }

    deinit {
        if let h = handle {
            smc_close(h)
        }
    }

    struct RawValue {
        let type: String
        let bytes: [UInt8]
    }

    func read(_ key: String) -> RawValue? {
        guard let h = handle, key.utf8.count == 4 else {
            return nil
        }
        var typeBuf = [CChar](repeating: 0, count: 5)
        var buf = [UInt8](repeating: 0, count: 32)
        var size: UInt32 = 0
        let rc: Int32 = key.withCString { kptr in
            typeBuf.withUnsafeMutableBufferPointer { tbuf in
                buf.withUnsafeMutableBufferPointer { bbuf in
                    smc_read_key(h, kptr, tbuf.baseAddress, bbuf.baseAddress, &size)
                }
            }
        }
        guard rc == 0, size > 0, size <= 32 else {
            return nil
        }
        let type = String(cString: typeBuf).trimmingCharacters(in: .whitespaces)
        return RawValue(type: type, bytes: Array(buf.prefix(Int(size))))
    }

    func keyCount() -> Int {
        guard let h = handle else { return 0 }
        var buf = [UInt8](repeating: 0, count: 32)
        var size: UInt32 = 0
        let rc: Int32 = "#KEY".withCString { kptr in
            buf.withUnsafeMutableBufferPointer { bbuf in
                smc_read_key(h, kptr, nil, bbuf.baseAddress, &size)
            }
        }
        guard rc == 0, size == 4 else { return 0 }
        return (Int(buf[0]) << 24) | (Int(buf[1]) << 16) | (Int(buf[2]) << 8) | Int(buf[3])
    }

    func listKeys(limit: Int = 4096) -> [String] {
        guard let h = handle else { return [] }
        let cap = max(1, min(keyCount(), limit))
        var raw = [CChar](repeating: 0, count: cap * 5)
        let n: Int32 = raw.withUnsafeMutableBufferPointer { ptr in
            smc_list_keys(h, ptr.baseAddress, Int32(cap))
        }
        var keys: [String] = []
        keys.reserveCapacity(Int(n))
        for i in 0..<Int(n) {
            guard let base = raw.withUnsafeBufferPointer({ $0.baseAddress }) else { break }
            keys.append(String(cString: base.advanced(by: i * 5)))
        }
        return keys
    }

    func readDouble(_ key: String) -> Double? {
        guard let raw = read(key) else { return nil }
        return Self.decode(raw)
    }

    /// ui8 / ui16 / ui32 are big-endian on the SMC; flt is a native float.
    static func decode(_ raw: RawValue) -> Double? {
        switch raw.type {
        case "flt":
            guard raw.bytes.count >= 4 else { return nil }
            var f: Float = 0
            raw.bytes.withUnsafeBytes { src in
                if let base = src.baseAddress {
                    memcpy(&f, base, 4)
                }
            }
            return Double(f)
        case "ui8":
            guard let b = raw.bytes.first else { return nil }
            return Double(b)
        case "ui16":
            guard raw.bytes.count >= 2 else { return nil }
            return Double(UInt16(raw.bytes[0]) << 8 | UInt16(raw.bytes[1]))
        case "ui32":
            guard raw.bytes.count >= 4 else { return nil }
            let v = (UInt32(raw.bytes[0]) << 24) | (UInt32(raw.bytes[1]) << 16) |
                    (UInt32(raw.bytes[2]) << 8) | UInt32(raw.bytes[3])
            return Double(v)
        case "sp78":
            guard raw.bytes.count >= 2 else { return nil }
            let rawInt = Int16(bitPattern: UInt16(raw.bytes[0]) << 8 | UInt16(raw.bytes[1]))
            return Double(rawInt) / 256.0
        default:
            return nil
        }
    }
}
