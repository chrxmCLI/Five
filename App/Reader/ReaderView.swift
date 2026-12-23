import SwiftUI
import ReadCore

struct ReaderView: View {
    let articleID: Int
    let position: Int
    let count: Int
    let minutes: Int?
    let title: String
    let source: String
    let date: Date
    let html: String
    let url: URL?
    let isKept: Bool
    let isRead: Bool
    let isLater: Bool
    let onKeep: () -> Void
    let onLater: (String?) -> Void
    let onChooseTime: () -> Void
    let onToggleRead: () -> Void
    let onPrevious: (() -> Void)?
    let onNext: (() -> Void)?
    var loadImage: ReaderImageLoader? = nil
    var summary: SummaryCard = .idle
    var onSummarize: (() -> Void)? = nil
    var onSimilar: (() -> Void)? = nil
    var onSendToOpenTodo: (() -> Void)? = nil
    var onHighlight: ((HighlightEvent) -> Void)? = nil
    var highlights: [ReadCore.Annotation] = []
    var onShowNotes: (() -> Void)? = nil
    var archivedOnly = false

    @AppStorage("reader.oled") private var oled = false
    @AppStorage("reader.serif") private var serif = true
    @AppStorage("reader.fontStep") private var fontStep = 0
    @ScaledMetric(relativeTo: .body) private var baseline = 19.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var reading = false
    private var focused: Bool { reading && !reduceMotion && !voiceOver }
    @State private var direction: CGFloat = 1
    @State private var removalCandidate: Identity?
    @State private var highlightRequest = 0
    @State private var revealSummary = 0

    private struct Identity: Hashable {
        let id: Int
    }

    private var identity: Identity { Identity(id: articleID) }

    private var readerColor: Color {
        if oled { return .black }
        return colorScheme == .dark
            ? Color(red: 0.094, green: 0.094, blue: 0.106)
            : Color(red: 0.992, green: 0.988, blue: 0.976)
    }

    private var document: ReaderDocument {
        ReaderDocument(
            title: title, source: source, date: date, minutes: minutes, html: html,
            bodyPoints: Double(baseline) * (1.0 + 0.1 * Double(fontStep)),
            serif: serif, isDark: oled || colorScheme == .dark, oled: oled, canSummarize: onSummarize != nil
        )
    }

    var body: some View {
        ZStack {
            ArticleWebView(
                document: document, loadImage: loadImage,
                summary: summary, onSummary: onSummarize, revealSummary: revealSummary,
                onHighlight: onHighlight, highlights: highlights, highlightRequest: highlightRequest,
                onFocusChange: { hide in
                    guard reading != hide, !reduceMotion, !voiceOver else { return }
                    withAnimation(.smooth(duration: 0.26)) { reading = hide }
                },
                onNext: {
                    direction = 1
                    onNext?()
                }
            )
                .id(identity)
                // Text runs to the edge of the screen. The document leaves room for the bar at its end.
                .ignoresSafeArea(.container, edges: .bottom)
                .transition(reduceMotion ? .identity : .asymmetric(
                    insertion: .offset(y: direction * 26).combined(with: .opacity),
                    removal: .opacity
                ))
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: identity)
        .background(readerColor.ignoresSafeArea())
        .transformEnvironment(\.colorScheme) { scheme in
            if oled { scheme = .dark }
        }
        .toolbarColorScheme(oled ? .dark : nil, for: .navigationBar, .bottomBar)
        .toolbarBackground(readerColor, for: .navigationBar, .bottomBar)
        .toolbarBackground(oled ? .visible : .automatic, for: .navigationBar, .bottomBar)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("\(position) von \(count)").font(.subheadline).monospacedDigit()
                    .foregroundStyle(.secondary).contentTransition(.numericText())
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Voriger Artikel", systemImage: "chevron.up") {
                    direction = -1
                    onPrevious?()
                }
                .disabled(onPrevious == nil)
                Button("Nächster Artikel", systemImage: "chevron.down") {
                    direction = 1
                    onNext?()
                }
                .disabled(onNext == nil)
            }
            ToolbarItemGroup(placement: .bottomBar) {
                Button(action: onToggleRead) {
                    Label(isRead ? String(localized: "Als ungelesen markieren") : String(localized: "Als gelesen markieren"),
                          systemImage: isRead ? "checkmark.circle" : "circle")
                }.disabled(archivedOnly)
                Spacer()
                Button {
                    if isKept {
                        removalCandidate = identity
                    } else {
                        onKeep()
                    }
                } label: {
                    Label(isKept ? String(localized: "Aus Memory entfernen") : String(localized: "Merken"), systemImage: isKept ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(isKept ? Color.orange : Color.primary)
                        .symbolEffect(.bounce, options: .nonRepeating, value: isKept && !reduceMotion)
                }
                .confirmationDialog(
                    "Aus Memory entfernen?",
                    isPresented: Binding(
                        get: { removalCandidate == identity && isKept },
                        set: { if !$0 { removalCandidate = nil } }
                    ),
                    titleVisibility: .visible
                ) {
                    Button("Aus Memory entfernen", role: .destructive) {
                        if isKept { onKeep() }
                    }
                    Button("Abbrechen", role: .cancel) {}
                } message: {
                    Text("Die gespeicherte Kopie und alle zugehörigen Notizen und Markierungen werden gelöscht.")
                }
                .sensoryFeedback(.selection, trigger: isKept) { oldValue, newValue in
                    !oldValue && newValue
                }
                Spacer()
                Menu {
                    LaterOptions(isLater: isLater, pick: onLater, choose: onChooseTime)
                } label: {
                    Label("Später lesen", systemImage: isLater ? "clock.fill" : "clock")
                }.disabled(archivedOnly)
                Spacer()
                Menu {
                    if onHighlight != nil {
                        Button("Markierung hinzufügen", systemImage: "highlighter") {
                            highlightRequest += 1
                        }
                    }
                    if let onShowNotes {
                        Button("Markierungen und Notizen", systemImage: "note.text", action: onShowNotes)
                    }
                    if let onSimilar {
                        Button("Ähnliche Beiträge", systemImage: "doc.on.doc", action: onSimilar)
                    }
                    if let onSummarize {
                        Button("Zusammenfassen", systemImage: "sparkles") {
                            revealSummary += 1
                            onSummarize()
                        }
                    }
                    if let onSendToOpenTodo {
                        Button("An OpenTodo senden", systemImage: "checklist", action: onSendToOpenTodo)
                    }
                    if let original = ReaderDocument.externalURL(url) {
                        Link(destination: original) {
                            Label("Original öffnen", systemImage: "safari")
                        }
                        ShareLink(item: original) {
                            Label("Teilen", systemImage: "square.and.arrow.up")
                        }
                    }
                    Section("Schrift") {
                        Toggle("OLED black", systemImage: "moon.fill", isOn: $oled)
                        Picker("Schriftart", selection: $serif) {
                            Text("Serifen").tag(true)
                            Text("Systemschrift").tag(false)
                        }
                        .pickerStyle(.inline)
                        ControlGroup {
                            Button("Kleiner", systemImage: "textformat.size.smaller") { fontStep -= 1 }
                                .disabled(fontStep <= -2)
                            Button("Standardgröße", systemImage: "arrow.counterclockwise") { fontStep = 0 }
                            Button("Größer", systemImage: "textformat.size.larger") { fontStep += 1 }
                                .disabled(fontStep >= 6)
                        }
                        .menuActionDismissBehavior(.disabled)
                    }
                } label: {
                    Label("Mehr", systemImage: "ellipsis.circle")
                }
            }
        }
        .toolbar(focused ? .hidden : .visible, for: .navigationBar, .bottomBar)
        .onChange(of: articleID) { reading = false }
        .onChange(of: summary) { if summary == .loading { reading = false } }
        .sensoryFeedback(.selection, trigger: articleID)
        .accessibilityAction(named: "Nächster Artikel") { onNext?() }
        .accessibilityAction(named: "Voriger Artikel") { onPrevious?() }
    }
}
