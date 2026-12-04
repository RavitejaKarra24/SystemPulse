import AppKit
import Observation
import UniformTypeIdentifiers

/// Shared app-lifetime owner for NSSavePanel exports (Diagnostics and CPU history).
/// Closing the transient popover must not drop the panel or its write task;
/// app termination cancels any open panel and can await an accepted write.
@Observable
@MainActor
final class SavePanelSession {
    static let diagnostics = SavePanelSession()
    static let cpuHistory = SavePanelSession()

    struct Request: Sendable {
        let title: String
        let message: String
        let prompt: String
        let contentType: UTType
        let defaultFilename: String
        let successMessage: String
        let failurePrefix: String
    }

    private(set) var isPresenting = false
    private(set) var isWriting = false
    @ObservationIgnored private var panel: NSSavePanel?
    @ObservationIgnored private var writeTask: Task<Void, Never>?
    @ObservationIgnored private var revision: UInt64 = 0

    func present(
        request: Request,
        write: @escaping @Sendable (URL) throws -> Void,
        onResult: @escaping @MainActor (String, Bool) -> Void
    ) {
        guard !isPresenting, !isWriting else { return }
        revision &+= 1
        let token = revision
        isPresenting = true

        let panel = NSSavePanel()
        self.panel = panel
        panel.title = request.title
        panel.message = request.message
        panel.prompt = request.prompt
        panel.allowedContentTypes = [request.contentType]
        panel.allowsOtherFileTypes = false
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = request.defaultFilename
        panel.isExtensionHidden = false

        // Let Menu's tracking loop finish before opening an independent app-modal
        // panel. Activation is needed for a menu-bar utility with no normal window.
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self, let panel, self.revision == token, self.panel === panel else { return }
            NSApp.activate()
            panel.begin { [weak self] response in
                guard let self, self.revision == token, self.panel === panel else { return }
                self.panel = nil
                guard response == .OK else {
                    self.isPresenting = false
                    return
                }
                guard let destination = panel.url else {
                    self.isPresenting = false
                    onResult("\(request.failurePrefix): no destination was selected.", true)
                    _ = NSApp.presentError(DiagnosticExportError.invalidDestination)
                    return
                }
                self.isWriting = true
                self.writeTask = Task { @MainActor [self] in
                    do {
                        try await Task.detached(priority: .userInitiated) {
                            let scoped = destination.startAccessingSecurityScopedResource()
                            defer { if scoped { destination.stopAccessingSecurityScopedResource() } }
                            try write(destination)
                        }.value
                        self.finishWriting()
                        onResult(request.successMessage, false)
                    } catch {
                        self.finishWriting()
                        onResult("\(request.failurePrefix): \(error.localizedDescription)", true)
                        NSApp.activate()
                        _ = NSApp.presentError(error)
                    }
                }
            }
        }
    }

    /// Cancels an open save dialog (e.g. during app termination). An accepted file
    /// write already underway finishes cleanly via `waitForPendingWrite()`.
    func cancel() {
        revision &+= 1
        let activePanel = panel
        panel = nil
        if !isWriting {
            isPresenting = false
        }
        activePanel?.cancel(nil)
    }

    func waitForPendingWrite() async {
        await writeTask?.value
    }

    private func finishWriting() {
        writeTask = nil
        isWriting = false
        isPresenting = false
    }
}
