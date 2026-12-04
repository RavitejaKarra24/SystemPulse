import AppKit
import Darwin

/// Success means a request was accepted, never that the process has exited.
enum ProcessActionError: Error, Equatable {
    case protectedProcess
    case applicationRefused
    case staleTarget
    case signalFailed(Int32)

    var message: String {
        switch self {
        case .protectedProcess: return "System and SystemPulse processes are protected"
        case .applicationRefused: return "Application refused the quit request"
        case .staleTarget: return "Process exited or changed since confirmation"
        case .signalFailed(let code):
            if code == ESRCH { return "Process is no longer running" }
            if code == EPERM { return "Permission denied" }
            return "Signal failed: \(String(cString: strerror(code)))"
        }
    }
}

/// Injectable OS boundary: tests never send real termination signals.
@MainActor
struct ProcessActions {
    var applicationRequest: (pid_t, Bool) -> Bool?
    /// Returns zero on success, otherwise the captured errno (not kill's -1).
    var signalRequest: (pid_t, Int32) -> Int32
    var ownPID: pid_t
    /// Verifies that the live process incarnation matches the reviewed identity before signaling.
    var verifyIdentity: (ProcessIdentity) -> Bool

    init(
        applicationRequest: @escaping (pid_t, Bool) -> Bool?,
        signalRequest: @escaping (pid_t, Int32) -> Int32,
        ownPID: pid_t,
        verifyIdentity: @escaping (ProcessIdentity) -> Bool = { _ in true }
    ) {
        self.applicationRequest = applicationRequest
        self.signalRequest = signalRequest
        self.ownPID = ownPID
        self.verifyIdentity = verifyIdentity
    }

    static var live: ProcessActions {
        ProcessActions(
            applicationRequest: { pid, force in
                guard let app = NSRunningApplication(processIdentifier: pid) else { return nil }
                return force ? app.forceTerminate() : app.terminate()
            },
            signalRequest: { pid, signal in
                kill(pid, signal) == 0 ? 0 : errno
            },
            ownPID: getpid(),
            verifyIdentity: { identity in
                guard let expectedStart = identity.startTime else { return true }
                guard let liveStart = ProcessMetadataProvider.startTimestamp(for: identity.pid) else { return false }
                return abs(liveStart - expectedStart) < 0.001
            })
    }

    func isProtected(_ pid: pid_t) -> Bool {
        // kill(0) and kill(negative) target process groups, not individual pids.
        pid <= 1 || pid == ownPID
    }

    func request(pid: pid_t, force: Bool) -> Result<Void, ProcessActionError> {
        request(identity: ProcessIdentity(pid: pid, startTime: nil), force: force)
    }

    func request(identity: ProcessIdentity, force: Bool) -> Result<Void, ProcessActionError> {
        guard !isProtected(identity.pid) else { return .failure(.protectedProcess) }
        guard verifyIdentity(identity) else { return .failure(.staleTarget) }
        if let accepted = applicationRequest(identity.pid, force) {
            return accepted ? .success(()) : .failure(.applicationRefused)
        }
        let code = signalRequest(identity.pid, force ? SIGKILL : SIGTERM)
        return code == 0 ? .success(()) : .failure(.signalFailed(code))
    }
}
