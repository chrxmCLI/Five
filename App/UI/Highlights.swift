import ReadCore
import SwiftUI

struct HighlightDraft: Identifiable {
    let id = UUID()
    let quote: String
    let at: Int
    let mark: Annotation?

    init(selection: SelectedQuote) {
        quote = selection.quote
        at = selection.at
        mark = nil
    }

    init(mark: Annotation) {
        quote = mark.quote
        at = mark.at ?? 0
        self.mark = mark
    }
}

struct SelectionBar: View {
    let selection: SelectedQuote
    let article: Article
    let busy: Bool
    let highlight: () -> Void
    let note: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    @State private var copied = false

    var body: some View {
        HStack(spacing: 0) {
            if busy {
                ProgressView().frame(maxWidth: .infinity, minHeight: 44)
            } else {
                Button(action: highlight) {
                    Label("Highlight", systemImage: "highlighter").frame(maxWidth: .infinity, minHeight: 44)
                }
                Button(action: note) {
                    Label("Note", systemImage: "square.and.pencil").frame(maxWidth: .infinity, minHeight: 44)
                }
                Button {
                    let citation = [article.title, article.source, article.url].filter { !$0.isEmpty }.joined(separator: " · ")
                    UIPasteboard.general.string = "“\(selection.quote)”\n— \(citation)"
                    copied = true
                } label: {
                    Label("Copy quote", systemImage: copied ? "checkmark" : "text.quote")
                        .labelStyle(.iconOnly).frame(width: 44, height: 44)
                }
                .sensoryFeedback(.success, trigger: copied) { _, value in value }
                .onChange(of: selection.quote) { _, _ in copied = false }
                Button { selection.clear() } label: {
                    Label("Dismiss selection", systemImage: "xmark")
                        .labelStyle(.iconOnly).frame(width: 44, height: 44)
                }
            }
        }
        .labelStyle(SelectionActionStyle(iconOnly: type.isAccessibilitySize))
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.13), radius: 8, y: 3)
        .padding(.horizontal, 12).padding(.bottom, 8)
    }
}

private struct SelectionActionStyle: LabelStyle {
    let iconOnly: Bool
    func makeBody(configuration: Configuration) -> some View {
        ViewThatFits(in: .horizontal) {
            if !iconOnly {
                HStack(spacing: 5) { configuration.icon; configuration.title }.fixedSize()
            }
            Label(configuration).labelStyle(.iconOnly)
        }
    }
}

struct HighlightEditor: View {
    let article: Article
    let draft: HighlightDraft
    @Binding var highlights: [Annotation]
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var note: String
    @State private var busy = false
    @State private var deleting = false
    @State private var problem: String?
    @FocusState private var writing: Bool

    init(article: Article, draft: HighlightDraft, highlights: Binding<[Annotation]>) {
        self.article = article
        self.draft = draft
        _highlights = highlights
        _note = State(initialValue: draft.mark?.note ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(draft.quote)
                        .font(.system(.body, design: .serif)).lineSpacing(3)
                        .textSelection(.enabled).padding(.leading, 14)
                        .overlay(alignment: .leading) { Capsule().fill(.yellow).frame(width: 4) }
                    TextField("Add a note…", text: $note, axis: .vertical)
                        .lineLimit(3...8).focused($writing)
                        .padding(14).background(.quaternary, in: .rect(cornerRadius: 16))
                    if draft.mark == nil && article.kept == nil {
                        Label("This also saves the article to Memory.", systemImage: "bookmark")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if note.utf8.count > 4000 {
                        Text("Shorten the note to 4,000 bytes.").foregroundStyle(.red)
                    }
                    if let problem { Text(problem).foregroundStyle(.red) }
                    if draft.mark != nil {
                        Button("Remove highlight", systemImage: "highlighter", role: .destructive) {
                            deleting = true
                        }
                        .confirmationDialog("Remove this highlight and its note?", isPresented: $deleting, titleVisibility: .visible) {
                            Button("Remove highlight", role: .destructive) { save(removing: true) }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(draft.mark == nil ? Text("Add note") : Text("Edit highlight"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() }
                    else { Button("Save") { save() }.disabled(note.utf8.count > 4000) }
                }
            }
            .disabled(busy)
            .interactiveDismissDisabled(busy || note != (draft.mark?.note ?? ""))
            .onAppear { writing = draft.mark == nil || draft.mark?.note?.isEmpty != false }
        }
        .presentationDetents([.medium, .large])
    }

    private func save(removing: Bool = false) {
        guard !busy else { return }
        busy = true
        problem = nil
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            defer { busy = false }
            do {
                if let mark = draft.mark {
                    if removing {
                        try await model.removeHighlight(mark, on: article)
                        highlights.removeAll { $0.id == mark.id }
                    } else {
                        let updated = try await model.updateHighlight(mark, on: article, note: text)
                        if let index = highlights.firstIndex(where: { $0.id == mark.id }) { highlights[index] = updated }
                    }
                } else {
                    let mark = try await model.annotate(article, quote: draft.quote, at: draft.at, note: text)
                    if !highlights.contains(where: { $0.id == mark.id }) { highlights.append(mark) }
                }
                dismiss()
            } catch ReadError.http(400) {
                problem = String(localized: "Read could not find this passage in the saved article.")
            } catch { problem = error.localizedDescription }
        }
    }
}

struct HighlightsList: View {
    let article: Article
    @Binding var highlights: [Annotation]
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var editing: HighlightDraft?
    let loadError: String?

    private var results: [Annotation] {
        highlights.filter { query.isEmpty || ($0.quote + " " + ($0.note ?? "")).localizedStandardContains(query) }
    }

    var body: some View {
        NavigationStack {
            List(results) { mark in
                Button {
                    editing = HighlightDraft(mark: mark)
                } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(mark.quote).font(.system(.body, design: .serif)).lineSpacing(3)
                        if let note = mark.note, !note.isEmpty {
                            Label(note, systemImage: "note.text").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            .overlay {
                if highlights.isEmpty {
                    if let loadError { ContentUnavailableView(loadError, systemImage: "wifi.slash") }
                    else {
                        ContentUnavailableView("No highlights yet", systemImage: "highlighter",
                            description: Text("Select text in the article, then tap Highlight or Note."))
                    }
                } else if results.isEmpty { ContentUnavailableView.search(text: query) }
            }
            .navigationTitle("Highlights and notes").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query)
            .toolbar { Button("Done") { dismiss() } }
            .sheet(item: $editing) { draft in
                HighlightEditor(article: article, draft: draft, highlights: $highlights)
            }
        }
    }
}
