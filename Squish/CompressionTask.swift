import Combine
import Foundation

final class CompressionTask: ObservableObject, Identifiable {
    let id = UUID()
    let archiveName: String
    @Published var progress: Double = 0
    @Published var statusText = "Preparing…"
    @Published var isCompleted = false
    @Published var isFinished = false
    @Published var isCancelled = false
    // A lock protects cancellation against the final atomic publication.
    private let lock = NSLock()
    private var cancelled = false
    private var published = false
    init(archiveName: String) { self.archiveName = archiveName }
    func cancel() {
        lock.lock()
        if published || cancelled { lock.unlock(); return }
        cancelled = true
        lock.unlock()
        DispatchQueue.main.async { self.isCancelled = true }
    }
    var shouldContinue: Bool {
        lock.lock(); defer { lock.unlock() }; return !cancelled
    }
    func publish(_ body: () throws -> Void) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !cancelled else { return false }
        try body(); published = true
        return true
    }
}

/// One resident observer for the whole queue, including pressure that
/// arrived while no archive was running. The C scheduler reads this snapshot.
final class ArchivePressure {
    static let shared = ArchivePressure()
    private let lock = NSLock()
    private var current: Int32 = 0
    private let source: DispatchSourceMemoryPressure
    private init() {
        let q = DispatchQueue(label: "com.squish.memory-pressure", qos: .utility)
        source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: q)
        source.setEventHandler { [weak self] in
            guard let self = self else { return }
            let flags = self.source.data
            self.lock.lock()
            self.current = flags.contains(.critical) ? 2 : (flags.contains(.warning) ? 1 : 0)
            self.lock.unlock()
        }
        source.resume()
    }
    var level: Int32 { lock.lock(); defer { lock.unlock() }; return current }
}

final class EngineObserver {
    let task: CompressionTask
    private var lastUpdate = Date.distantPast
    init(_ task: CompressionTask) { self.task = task }
    func update(_ processed: UInt64, _ total: UInt64) -> Int32 {
        guard task.shouldContinue else { return 0 }
        let now = Date()
        if now.timeIntervalSince(lastUpdate) >= 0.075 {
            lastUpdate = now
            let value = total == 0 ? 0 : min(0.99, Double(processed) / Double(total))
            DispatchQueue.main.async {
                guard !self.task.isFinished && !self.task.isCancelled else { return }
                self.task.progress = value
                self.task.statusText = total == 0 ? "Preparing…" : "Compressing…"
            }
        }
        return 1
    }
}
