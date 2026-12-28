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
