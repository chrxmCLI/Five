import SwiftUI

/// The same words on the home screen and above lists. Nothing while everything is fine.
struct SyncStatus: View {
    let offline: Bool
    let issue: String?
    let pending: Int
    @State private var explaining = false

    var body: some View {
        if offline {
            Label("Offline · \(pending) ausstehend", systemImage: "wifi.slash")
        } else if let issue {
            Button { explaining = true } label: {
                Label("Not synced · \(pending) pending", systemImage: "exclamationmark.triangle")
            }
            .buttonStyle(.plain)
            .alert("Not synced", isPresented: $explaining) { Button("OK") {} } message: { Text(issue) }
        }
    }
}
