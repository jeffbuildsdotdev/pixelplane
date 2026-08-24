import Foundation

public let logPath = NSHomeDirectory() + "/Library/Logs/pixelplane.log"
private let oldLogPath = NSHomeDirectory() + "/Library/Logs/pixelplane.log.old"
// Lazy: one hard size cap with a single roll (log -> log.old, overwriting any
// previous .old), not a numbered rotation scheme. Mirrors notchplay's Logging.swift.
private let maxLogSizeBytes: UInt64 = 5 * 1024 * 1024

public func log(_ msg: String) {
    rotateLogIfNeeded()
    let df = ISO8601DateFormatter()
    let line = "[\(df.string(from: Date()))] \(msg)\n"
    guard let data = line.data(using: .utf8) else { return }
    if FileManager.default.fileExists(atPath: logPath) {
        if let handle = FileHandle(forWritingAtPath: logPath) {
            handle.seekToEndOfFile()
            handle.write(data)
            handle.closeFile()
        }
    } else {
        FileManager.default.createFile(atPath: logPath, contents: data)
    }
}

private func rotateLogIfNeeded() {
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: logPath),
          let size = attributes[.size] as? UInt64,
          size > maxLogSizeBytes else { return }
    try? FileManager.default.removeItem(atPath: oldLogPath)
    try? FileManager.default.moveItem(atPath: logPath, toPath: oldLogPath)
}
