import SwiftUI
import ReadCore

enum ListAction: String, CaseIterable, Identifiable {
    case read, later, keep, share, copy
    var id: String { rawValue }

    var name: LocalizedStringKey {
        switch self {
        case .read: "Read / unread"
        case .later: "Later / return"
        case .keep: "Save to Memory"
        case .share: "Share"
        case .copy: "Copy"
        }
    }

    var symbol: String {
        switch self {
        case .read: "checkmark"
        case .later: "clock"
        case .keep: "bookmark"
        case .share: "square.and.arrow.up"
        case .copy: "doc.on.doc"
        }
    }

    var tint: Color {
        switch self {
        case .read: .blue
        case .later: .orange
        case .keep: .indigo
        case .share: .teal
        case .copy: .gray
        }
    }

    static func actions(_ value: String) -> [ListAction] {
        var seen = Set<ListAction>()
        return Array(value.split(separator: ",").compactMap { ListAction(rawValue: String($0)) }
            .filter { seen.insert($0).inserted }.prefix(3))
    }
}

struct SwipeSettings: View {
    @AppStorage("swipe.left") private var left = "read,keep"
    @AppStorage("swipe.right") private var right = "later,share"
    @AppStorage("swipe.full") private var fullSwipe = true

    var body: some View {
        Form {
            Section {
                Toggle("Full swipe", isOn: $fullSwipe)
            } footer: {
                Text("Choose up to three actions per side. A full swipe runs the first available action.")
            }
            SwipeSection(title: "Swipe left", value: $left)
            SwipeSection(title: "Swipe right", value: $right)
            Button("Restore defaults") {
                left = "read,keep"
                right = "later,share"
                fullSwipe = true
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Swipe actions")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SwipeSection: View {
    let title: LocalizedStringKey
    @Binding var value: String

    private var actions: [ListAction] { ListAction.actions(value) }

    var body: some View {
        Section {
            ForEach(actions) { action in
                HStack {
                    Label(action.name, systemImage: action.symbol)
                    Spacer()
                    Button("Remove", systemImage: "minus.circle") {
                        store(actions.filter { $0 != action })
                    }.labelStyle(.iconOnly).buttonStyle(.borderless).tint(.red)
                }
            }
            .onMove { from, to in
                var next = actions
                next.move(fromOffsets: from, toOffset: to)
                store(next)
            }
            if actions.count < 3 {
                Menu {
                    ForEach(ListAction.allCases.filter { !actions.contains($0) }) { action in
                        Button(action.name, systemImage: action.symbol) { store(actions + [action]) }
                    }
                } label: {
                    Label("Add action", systemImage: "plus")
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
            }
        } header: { Text(title) }
    }

    private func store(_ next: [ListAction]) {
        value = next.map(\.rawValue).joined(separator: ",")
    }
}

// These are bottom toolbar actions, not a tab selection. Observe the actual
// scroll view and keep controls reachable with VoiceOver or Reduce Motion.
struct ReadingBar: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var hidden = false

    private struct Position: Equatable {
        let step: Int
        let atEnd: Bool
    }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Position.self) { geometry in
                let offset = geometry.contentOffset.y + geometry.contentInsets.top
                let end = geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
                    - geometry.containerSize.height
                return Position(step: Int(max(0, offset) / 36), atEnd: offset > end - 140)
            } action: { old, new in
                if new.step <= 1 { set(false); return }
                // The bar changes the height of the scroll view. Near the end that moves the
                // content by itself, and the bounce looks like scrolling back. Reacting to
                // either would show and hide the bar in a loop.
                guard !old.atEnd, !new.atEnd, new.step != old.step else { return }
                set(new.step > old.step)
            }
            .toolbar(hidden && !voiceOver && !reduced ? .hidden : .visible, for: .bottomBar)
    }

    private func set(_ hide: Bool) {
        guard hide != hidden else { return }
        withAnimation(reduced ? nil : .smooth(duration: 0.24)) { hidden = hide }
    }
}
