import Foundation

/// Bounds AppDelegate's authorization-refresh waiters, not the service's shared OS query.
@MainActor
final class NotificationAuthorizationRefresh {
    static let interval: TimeInterval = 60

    /// Sendable cancellation box so `deinit` can cancel cleanly under Swift 6 strict concurrency.
    private final class TaskHandle: @unchecked Sendable {
        private let lock = NSLock()
        private var task: Task<Void, Never>?

        func set(_ task: Task<Void, Never>?) {
            lock.withLock { self.task = task }
        }

        func cancel() {
            lock.withLock { task }?.cancel()
        }

        func current() -> Task<Void, Never>? {
            lock.withLock { task }
        }
    }

    private let now: @MainActor () -> Date
    private let refresh: @MainActor () async -> Void
    private let onComplete: @MainActor () -> Void
    private var lastRequestedAt: Date?
    private let inFlight = TaskHandle()
    private var isStopped = false

    init(
        now: @escaping @MainActor () -> Date = { .now },
        refresh: @escaping @MainActor () async -> Void,
        onComplete: @escaping @MainActor () -> Void
    ) {
        self.now = now
        self.refresh = refresh
        self.onComplete = onComplete
    }

    /// True only when a new waiter was scheduled. Wake requests bypass cadence,
    /// but never queue a backlog behind a refresh already in flight.
    @discardableResult
    func request(force: Bool = false) -> Bool {
        guard !isStopped, inFlight.current() == nil else { return false }
        let date = now()
        guard date.timeIntervalSinceReferenceDate.isFinite else { return false }
        if !force, let lastRequestedAt {
            let elapsed = date.timeIntervalSince(lastRequestedAt)
            guard elapsed.isFinite, elapsed >= 0 else {
                // Rebase a future baseline after a clock rollback without querying.
                // Repeated malformed/retrograde readings must not cause query spam.
                self.lastRequestedAt = date
                return false
            }
            guard elapsed >= Self.interval else { return false }
        }
        lastRequestedAt = date
        // Copy the operation, never promote weak self across its suspension.
        // Cancelling this waiter does not cancel the service's underlying shared query.
        let task = Task { [weak self, refresh] in
            if Task.isCancelled {
                self?.completeRefresh(cancelled: true)
                return
            }
            await refresh()
            self?.completeRefresh(cancelled: Task.isCancelled)
        }
        inFlight.set(task)
        return true
    }

    private func completeRefresh(cancelled: Bool) {
        inFlight.set(nil)
        guard !isStopped, !cancelled else { return }
        onComplete()
    }

    /// Terminal: cancellation may not interrupt an OS callback, so completion is guarded too.
    func stop() {
        isStopped = true
        inFlight.cancel()
    }

    /// Waits for the currently scheduled waiter only; does not schedule or retry work.
    func waitForCurrentRefresh() async {
        await inFlight.current()?.value
    }

    deinit {
        inFlight.cancel()
    }
}
