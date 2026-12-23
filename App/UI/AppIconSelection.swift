import SwiftUI
import UIKit

private enum ReaderIcon: String, CaseIterable {
    case signal = "Signal"
    case folio = "Folio"
    case dawn = "Dawn"
    case orbit = "Orbit"

    var alternateName: String? { self == .signal ? nil : rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .signal: "Signal"
        case .folio: "Folio"
        case .dawn: "Dawn"
        case .orbit: "Orbit"
        }
    }
}

struct AppIconSelection: View {
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.scenePhase) private var phase
    @State private var active = UIApplication.shared.alternateIconName
    @State private var changing = false
    @State private var failed = false

    var body: some View {
        if UIApplication.shared.supportsAlternateIcons {
            Section("App icon") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8),
                                         count: type.isAccessibilitySize ? 2 : 4), spacing: 16) {
                    ForEach(ReaderIcon.allCases, id: \.self) { icon in
                        let selected = active == icon.alternateName
                        Button {
                            guard !selected, !changing else { return }
                            changing = true
                            Task {
                                defer { changing = false }
                                do {
                                    try await UIApplication.shared.setAlternateIconName(icon.alternateName)
                                    active = UIApplication.shared.alternateIconName
                                } catch { failed = true }
                            }
                        } label: {
                            VStack(spacing: 9) {
                                Image("Preview" + icon.rawValue)
                                    .resizable().scaledToFit().frame(maxWidth: 68)
                                    .accessibilityHidden(true)
                                    .overlay(alignment: .bottomTrailing) {
                                        if selected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 20, weight: .semibold))
                                                .symbolRenderingMode(.palette)
                                                .foregroundStyle(.white, Color.accentColor)
                                                .background(.white, in: Circle())
                                                .offset(x: 4, y: 4)
                                                .accessibilityHidden(true)
                                        }
                                    }
                                Text(icon.title).font(.caption.weight(selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? .primary : .secondary)
                                    .lineLimit(1).minimumScaleFactor(0.75)
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .disabled(changing)
                    }
                }
                .padding(.vertical, 6)
                .onChange(of: phase) { _, value in
                    if value == .active { active = UIApplication.shared.alternateIconName }
                }
                .alert("Couldn’t change the app icon", isPresented: $failed) {
                    Button("OK", role: .cancel) {}
                } message: { Text("Please try again in a moment.") }
            }
        }
    }
}
