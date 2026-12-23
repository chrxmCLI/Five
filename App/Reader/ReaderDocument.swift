import Foundation

/// A document for the content already cleaned by OpenTodo Read. Keep WebKit
/// completely separate from both the app's credentials and the publisher.
struct ReaderDocument: Equatable {
    let title: String
    let source: String
    let date: Date
    let minutes: Int?
    let html: String
    let bodyPoints: Double
    let serif: Bool
    let isDark: Bool
    var oled = false
    var canSummarize = false

    static let assetScheme = "reader-asset"

    static func externalURL(_ url: URL?) -> URL? {
        guard let url, let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        return url
    }

    /// The client joins this *relative* path with its own configured server.
    /// No remote host or redirect supplied by an article can receive the token.
    static func imagePath(_ url: URL) -> String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == assetScheme, parts.host == "proxy",
              parts.port == nil, parts.user == nil, parts.password == nil, parts.fragment == nil,
              parts.percentEncodedPath == "/api/v1/image",
              let query = parts.percentEncodedQuery, let fields = parts.queryItems,
              fields.count == 2, Set(fields.map(\.name)) == ["u", "s"],
              fields.allSatisfy({ !($0.value ?? "").isEmpty })
        else { return nil }
        return "/api/v1/image?" + query
    }

    // Only raster formats. Never hand a proxied HTML or SVG document to WebKit.
    static func rasterMIME(_ data: Data) -> String? {
        let header = Array(data.prefix(12))
        if header.starts(with: [0xff, 0xd8, 0xff]) { return "image/jpeg" }
        if header.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) { return "image/png" }
        if header.starts(with: "GIF87a".utf8) || header.starts(with: "GIF89a".utf8) { return "image/gif" }
        if header.starts(with: "RIFF".utf8), header.dropFirst(8).starts(with: "WEBP".utf8) { return "image/webp" }
        if header.dropFirst(4).starts(with: "ftypavif".utf8) { return "image/avif" }
        return nil
    }

    func makeHTML() -> String {
        let nonce = UUID().uuidString
        var dateText = Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.day().month(.abbreviated).year().hour().minute())
        if let minutes, minutes > 0 { dateText += " · " + String(localized: "\(minutes) Min.") }
        let face = serif ? "Georgia, ui-serif, serif" : "-apple-system, system-ui, sans-serif"
        let content = html.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = String(localized: "Kein Artikeltext verfügbar. Öffne den Originalbeitrag über das Menü.")
        let language = Self.escape(Bundle.main.preferredLocalizations.first ?? "")
        let article = content.isEmpty
            ? "<p class=\"empty\">\(Self.escape(fallback))</p>"
            : content
                .replacingOccurrences(of: "src=\"/api/v1/image?", with: "src=\"\(Self.assetScheme)://proxy/api/v1/image?")
                .replacingOccurrences(of: "src='/api/v1/image?", with: "src='\(Self.assetScheme)://proxy/api/v1/image?")
        let card = canSummarize ? """
        <aside id="brief" class="\(oled ? "oled" : "")" data-state="idle">
          <button type="button" class="toggle" aria-expanded="false" aria-controls="brief-details">
            <svg class="star" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">
              <path d="M10 3 Q11 12 20 13 Q11 14 10 23 Q9 14 0 13 Q9 12 10 3 M19 0 Q19.5 4.5 24 5 Q19.5 5.5 19 10 Q18.5 5.5 14 5 Q18.5 4.5 19 0"/>
            </svg>
            <span class="title" aria-live="polite">\(Self.escape(String(localized: "Zusammenfassen")))</span>
            <span class="arrow" aria-hidden="true"></span>
          </button>
          <div class="details" id="brief-details" hidden>
            <div class="content" lang="" aria-live="polite"></div>
            <button type="button" class="copy" data-done="\(Self.escape(String(localized: "Copied")))">\(Self.escape(String(localized: "Copy summary")))</button>
          </div>
        </aside>
        """ : ""
        return """
        <!doctype html>
        <html lang="\(language)">
        <head>
        <meta charset="UTF-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="referrer" content="no-referrer">
        <meta http-equiv="x-dns-prefetch-control" content="off">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'none'; style-src 'nonce-\(nonce)'; img-src \(Self.assetScheme):; base-uri 'none'; form-action 'none'; object-src 'none'; frame-src 'none'">
        <style nonce="\(nonce)">
        :root {
          --accent: \(isDark ? "#ffc088" : "#96541f");
          --ink: \(oled ? "#eeeeef" : isDark ? "#e9e5e0" : "#262421");
          --subtle: \(isDark ? "#acaaad" : "#69666c");
          --line: \(isDark ? "#ffffff22" : "#00000020");
          --link: \(isDark ? "#91c0ff" : "#195aab");
          --gutter: clamp(18px, 5.7vw, 36px);
          -webkit-text-size-adjust: 100%;
          font-size: \(bodyPoints)px;
          color-scheme: \(isDark ? "dark" : "light");
        }
        * { box-sizing: border-box; }
        mark[data-reader-mark] { background: rgba(255,195,40,.36); border-radius: 3px; color: inherit; }
        mark[data-reader-note] { border-bottom: 2px solid var(--accent); }
        body {
          color:var(--ink); margin:0 auto; max-width:42rem; padding:16px var(--gutter) 132px;
          overflow-wrap:anywhere; font-family:\(face); line-height:1.55;
        }
        .byline {
          display:flex; flex-wrap:wrap; align-items:baseline; justify-content:space-between; gap:4px 12px;
          font: 500 .72rem/1.35 -apple-system, system-ui, sans-serif; color:var(--subtle);
        }
        .byline b { color:var(--accent); }
        h1,h2,h3,h4 { line-height:1.17; text-wrap:balance; margin:1.35em 0 .45em; }
        header h1 { font-size:1.72rem; line-height:1.09; letter-spacing:-.035em; margin:.36em 0 .64em; }
        article h1,article h2 { font-size:1.28rem; }
        p { margin:0 0 1em; }
        article > img:first-child {
          display:block; width:calc(100% + 2 * var(--gutter)); max-width:none; margin:0 calc(-1 * var(--gutter)) 1em;
          aspect-ratio: 1.68; object-fit:cover; border-radius:0;
        }
        article > p:first-child:not(.empty)::first-letter, article > img:first-child + p::first-letter {
          float:left; font-size:2.7em; line-height:1; padding-right:.12em; color:var(--accent);
        }
        article img { display:block; max-width:100%; height:auto; border-radius:8px; margin:.85em auto; }
        figure { margin:1.2em 0; }
        figure > img:only-of-type { margin-bottom:.45em; }
        figcaption, .empty { color:var(--subtle); font: .82rem/1.5 -apple-system, sans-serif; }
        a { color:var(--link); text-underline-offset:.18em; }
        blockquote { margin:1em 0; padding-left:1em; border-left:3px solid var(--accent); }
        pre, code { font: .85em/1.45 ui-monospace, monospace; }
        pre, table { display:block; max-width:100%; overflow-x:auto; }
        hr { border:0; border-top:1px solid var(--line); margin:1.6em 0; }
        ul,ol { padding-left:1.35em; }
        iframe, video, audio, object, embed, form, input, article button { display:none !important; }
        \(SummaryCard.style)
        </style>
        </head>
        <body>
        <header><div class="byline"><b>\(Self.escape(source))</b><time>\(Self.escape(dateText))</time></div>
        <h1>\(Self.escape(title))</h1></header>
        \(card)
        <article>\(article)</article>
        </body></html>
        """
    }

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
