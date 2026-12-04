import AppKit
import SwiftUI

/// Capture is requested once when a format is selected, never during view rendering.
/// onResult receives (message, isError); Cancel emits no result and writes nothing.
@MainActor
struct DiagnosticsExportButton: View {
    let makeSnapshot: () -> DiagnosticSnapshot
    let onResult: (String, Bool) -> Void

    private var session: SavePanelSession { SavePanelSession.diagnostics }

    var body: some View {
        Menu {
            Button("Export JSON…") { export(.json) }
            Button("Export CSV…") { export(.csv) }
        } label: {
            Label("Export diagnostics", systemImage: "square.and.arrow.up")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .controlSize(.small)
        .fixedSize()
        .disabled(session.isPresenting || session.isWriting)
        .accessibilityLabel("Export diagnostics")
        .help(
            "Save latest-known readings and five minutes of CPU, memory, network and power history as JSON or CSV. No private identifiers are included."
        )
    }

    private func export(_ format: DiagnosticsFormat) {
        guard !session.isPresenting, !session.isWriting else { return }
        let snapshot = makeSnapshot()
        let request = SavePanelSession.Request(
            title: "Export diagnostics",
            message:
                "Save latest-known readings and five minutes of CPU, memory, aggregate network and power history. No device identity, processes, addresses or paths. Unavailable readings are omitted in JSON and blank in CSV.",
            prompt: "Export",
            contentType: format.contentType,
            defaultFilename: format.defaultFilename,
            successMessage: "Diagnostics exported as \(format.rawValue.uppercased()).",
            failurePrefix: "Diagnostics were not saved"
        )
        session.present(
            request: request,
            write: { destination in
                _ = try DiagnosticsExport.save(snapshot: snapshot, format: format, destination: destination)
            },
            onResult: onResult)
    }
}
