import Foundation

/// Lightweight timing trace enabled only when ORBITCLEAN_TRACE=1 (used for performance profiling).
enum CoreTrace {
    static func log(_ msg: String) {
        guard ProcessInfo.processInfo.environment["ORBITCLEAN_TRACE"] == "1" else { return }
        let line = "\(Date().timeIntervalSince1970): [core] \(msg)\n"
        if let h = FileHandle(forWritingAtPath: "/tmp/orbit_trace.log") {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); h.closeFile()
        } else {
            try? line.write(toFile: "/tmp/orbit_trace.log", atomically: true, encoding: .utf8)
        }
    }
}
