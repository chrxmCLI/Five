/// Runs only in WKContentWorld.defaultClient. Feed scripts stay disabled. No note,
/// account information, or executable text is passed into the article.
enum HighlightScript {
    static let source = #"""
    (() => {
        const article = document.querySelector("body > article")
        if (!article) return
        const send = payload => window.webkit.messageHandlers.readerSelection.postMessage(payload)
        const owned = new WeakMap()
        const blocks = new Set("P DIV LI UL OL H1 H2 H3 H4 H5 H6 BLOCKQUOTE PRE FIGURE FIGCAPTION TABLE TR TD TH BR HR SECTION ARTICLE DETAILS SUMMARY".split(" "))

        // Keep one entry per word fragment, not per character. The server counts
        // Unicode scalars, while DOM text offsets are UTF-16 code units.
        function indexText() {
            let text = "", gap = false
            const spans = []
            function visit(node) {
                if (node.nodeType === 3) {
                    const words = node.data.matchAll(/\S+/gu)
                    let end = 0
                    for (const word of words) {
                        if (text && (gap || word.index > end)) text += " "
                        const start = text.length
                        text += word[0]
                        spans.push({node, offset: word.index, start, end: text.length})
                        end = word.index + word[0].length
                        gap = false
                    }
                    if (end < node.length) gap = true
                } else if (node.nodeType === 1 && !node.matches("script,style,noscript,template")) {
                    const block = blocks.has(node.tagName)
                    if (block) gap = true
                    for (const child of node.childNodes) visit(child)
                    if (block) gap = true
                }
            }
            visit(article)
            return {text, spans}
        }

        function selection() {
            const sel = getSelection()
            if (!sel || sel.isCollapsed || !sel.rangeCount) return null
            const range = sel.getRangeAt(0)
            if (!article.contains(range.commonAncestorContainer)) return null
            const {text, spans} = indexText()
            let first, last
            for (const span of spans) {
                const end = span.offset + span.end - span.start
                if (range.comparePoint(span.node, end) === -1) continue
                if (range.comparePoint(span.node, span.offset) === 1) break
                const left = span.node === range.startContainer ? Math.max(span.offset, range.startOffset) : span.offset
                const right = span.node === range.endContainer ? Math.min(end, range.endOffset) : end
                if (left >= right) continue
                first ??= span.start + left - span.offset
                last = span.start + right - span.offset
            }
            if (first === undefined) return null
            return {quote: text.slice(first, last), at: Array.from(text.slice(0, first)).length}
        }

        function paint(marks) {
            for (const el of article.querySelectorAll("mark[data-reader-mark]")) {
                if (owned.has(el)) el.replaceWith(...el.childNodes)
            }
            article.normalize()
            if (!marks.length) return
            const {text, spans} = indexText()
            const runs = new Map()
            for (const mark of marks) {
                if (!mark.quote) continue
                let match = -1, distance = Infinity, scanned = 0, position = 0
                for (let i = text.indexOf(mark.quote); i >= 0; i = text.indexOf(mark.quote, i + 1)) {
                    position += Array.from(text.slice(scanned, i)).length
                    scanned = i
                    const d = Math.abs(position - mark.at)
                    if (d < distance) { match = i; distance = d }
                    if (d === 0 || distance < d) break
                }
                if (match < 0) continue
                const until = match + mark.quote.length
                for (const span of spans) {
                    if (span.end <= match) continue
                    if (span.start >= until) break
                    const start = span.offset + Math.max(0, match - span.start)
                    const end = span.offset + Math.min(span.end, until) - span.start
                    if (!runs.has(span.node)) runs.set(span.node, [])
                    const list = runs.get(span.node)
                    if (list.at(-1)?.mark === mark) list.at(-1).end = end
                    else list.push({start, end, mark})
                }
            }
            // Split each node once, so overlapping highlights cannot invalidate
            // each other's offsets. Preserve links and inline formatting.
            for (const [node, list] of runs) {
                const boundaries = [0, node.length, ...list.flatMap(r => [r.start, r.end])]
                const cuts = Array.from(new Set(boundaries)).sort((a,b) => a-b)
                const output = document.createDocumentFragment()
                for (let i = 1; i < cuts.length; ++i) {
                    const start = cuts[i-1], end = cuts[i]
                    const part = node.data.slice(start, end)
                    const marked = list.findLast(r => r.start <= start && r.end >= end)
                    if (!marked) { output.append(part); continue }
                    const el = document.createElement("mark")
                    el.setAttribute("data-reader-mark", "")
                    if (marked.mark.hasNote) el.setAttribute("data-reader-note", "")
                    el.textContent = part
                    owned.set(el, marked.mark.id)
                    output.append(el)
                }
                node.replaceWith(output)
            }
        }

        let pending
        document.addEventListener("selectionchange", () => {
            clearTimeout(pending)
            pending = setTimeout(() => send(selection() || {clear: true}), 80)
        })
        article.addEventListener("click", event => {
            const el = event.target.closest("mark[data-reader-mark]")
            if (!el || !owned.has(el) || !getSelection().isCollapsed) return
            event.preventDefault()
            send({id: owned.get(el)})
        }, true)
        window.readerHighlights = {paint, selection}
    })()
    """#
}
