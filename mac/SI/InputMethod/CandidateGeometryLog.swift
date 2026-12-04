// TEMP-GEOMETRY-LOG
#if DEBUG
import Darwin
import Foundation

final class CandidateGeometryLog: Sendable {
    static let preferenceKey = "debug.candidateGeometryLogging"
    static let maximumBytes = 2_000_000
    static let shared = CandidateGeometryLog(
        fileURL: FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Logs/SI/CandidateGeometry.log", directoryHint: .notDirectory),
        isEnabled: { UserDefaults(suiteName: "com.caterm.si")?.bool(forKey: preferenceKey) == true }
    )

    enum Phase: String, Sendable {
        case beforeMarked = "before-marked"
        case afterMarked = "after-marked"
        case deferred
    }

    struct Experiment: Sendable {
        let id = UUID()
        let controllerID: UUID
        let clientID: UUID
        let revision: UInt64
        let startedAt = ProcessInfo.processInfo.systemUptime

        func timing(phase: Phase, applied: Bool, sampledAt: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Timing {
            Timing(experiment: self, phase: phase, applied: applied,
                   elapsedMilliseconds: (sampledAt - startedAt) * 1_000)
        }
    }

    struct Timing: Sendable {
        let experiment: Experiment
        let phase: Phase
        let applied: Bool
        let elapsedMilliseconds: Double

        var description: String {
            "experiment=\(experiment.id) controller=\(experiment.controllerID) client=\(experiment.clientID)"
                + " revision=\(experiment.revision) phase=\(phase.rawValue)"
                + " elapsedMs=\(String(format: "%.3f", elapsedMilliseconds)) applied=\(applied)"
        }
    }

    struct Snapshot {
        let time: Date
        let uptime: TimeInterval
        let rect: CGRect
        let markedRange: NSRange
        let selectedRange: NSRange
    }

    /// Revalidate after every host call: IMK can service a nested focus or key event.
    /// Disabled diagnostics must not add any client calls.
    static func sample(isEnabled: Bool, isCurrent: () -> Bool, rectangle: () -> CGRect,
                       markedRange: () -> NSRange, selectedRange: () -> NSRange) -> Snapshot? {
        guard isEnabled, isCurrent() else { return nil }
        let time = Date()
        let uptime = ProcessInfo.processInfo.systemUptime
        let rect = rectangle()
        guard isCurrent() else { return nil }
        let marked = markedRange()
        guard isCurrent() else { return nil }
        let selected = selectedRange()
        guard isCurrent() else { return nil }
        return Snapshot(time: time, uptime: uptime, rect: rect, markedRange: marked, selectedRange: selected)
    }

    struct Record: Sendable {
        let time: Date
        let bundleID: String
        let markedRange: NSRange
        let selectedRange: NSRange
        let samples: [(index: Int, rect: CGRect)]
        let selectedIndex: Int?
        let screen: CandidatePlacement.Screen?
        let windowFrame: CGRect?
        var timing: Timing? = nil

        var line: String {
            let timestamp = time.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
            let probes = samples.map { "\($0.index): \(Self.describe($0.rect))" }.joined(separator: ", ")
            let display = screen.map {
                "frame=\(Self.describe($0.frame)) visible=\(Self.describe($0.visibleFrame))"
            } ?? "none"
            var fields = [timestamp, bundleID, NSStringFromRange(markedRange), NSStringFromRange(selectedRange),
                          probes, selectedIndex.map { String($0) } ?? "none", display, Self.describe(windowFrame)]
            if let timing { fields.append(timing.description) }
            return fields.joined(separator: " | ") + "\n"
        }

        private static func describe(_ rect: CGRect?) -> String {
            guard let rect else { return "none" }
            return "(\(rect.origin.x), \(rect.origin.y), \(rect.size.width), \(rect.size.height))"
        }
    }

    private let fileURL: URL
    private let queue: DispatchQueue
    private let isEnabled: @Sendable () -> Bool

    init(fileURL: URL, queue: DispatchQueue = DispatchQueue(label: "com.caterm.si.candidate-geometry", qos: .utility),
         isEnabled: @escaping @Sendable () -> Bool) {
        self.fileURL = fileURL
        self.queue = queue
        self.isEnabled = isEnabled
    }

    func append(_ record: Record) {
        queue.async {
            // The preference may have changed since the positioning pass enqueued this record.
            guard self.isEnabled() else { return }
            try? self.write(Data(record.line.utf8))
        }
    }

    private func write(_ data: Data) throws {
        guard data.count <= Self.maximumBytes else { return }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let descriptor = open(fileURL.path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { return }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        if try file.seekToEnd() > UInt64(Self.maximumBytes - data.count) {
            // Keep the same file for tail -f when starting a new log.
            try file.truncate(atOffset: 0)
        }
        try file.write(contentsOf: data)
    }
}
#endif
