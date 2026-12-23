import SwiftUI
import ReadCore

/// Menu entries shared by lists and the reader. A swipe stays the quick way to "someday".
struct LaterOptions: View {
    let isLater: Bool
    let pick: (String?) -> Void
    let choose: () -> Void

    var body: some View {
        if isLater {
            Button("Zurück in den Feed", systemImage: "arrow.uturn.backward") { pick(nil) }
        }
        ForEach(LaterChoice.choices()) { choice in
            Button { pick(choice.value) } label: {
                Text(Self.title(choice.kind))
                if let date = choice.date { Text(Self.hint(choice.kind, date)) }
                Image(systemName: Self.symbol(choice.kind))
            }
        }
        Button("Choose a time…", systemImage: "calendar", action: choose)
    }

    private static func hint(_ kind: LaterChoice.Kind, _ date: Date) -> String {
        kind == .weekend ? date.formatted(.dateTime.weekday(.abbreviated).hour().minute()) : date.formatted(date: .omitted, time: .shortened)
    }

    private static func title(_ kind: LaterChoice.Kind) -> LocalizedStringKey {
        switch kind {
        case .tonight: "Tonight"
        case .tomorrow: "Tomorrow"
        case .weekend: "Weekend"
        case .someday: "Someday"
        }
    }

    private static func symbol(_ kind: LaterChoice.Kind) -> String {
        switch kind {
        case .tonight: "moon"
        case .tomorrow: "sunrise"
        case .weekend: "sofa"
        case .someday: "clock"
        }
    }
}

struct LaterPicker: View {
    let article: Article
    let pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    private let range: ClosedRange<Date>

    init(article: Article, pick: @escaping (String) -> Void) {
        self.article = article
        self.pick = pick
        let now = Date.now
        range = now.addingTimeInterval(300)...now.addingTimeInterval(364 * 86_400)
        _date = State(initialValue: article.returns ?? now.addingTimeInterval(86_400))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { Text(article.title).font(.headline).lineLimit(3) }
                DatePicker("Return to the feed", selection: $date, in: range).datePickerStyle(.graphical)
            }
            .navigationTitle("Später lesen").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { pick(LaterChoice.value(date)); dismiss() }
                }
            }
        }
    }
}
