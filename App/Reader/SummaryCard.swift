import Foundation

/// Render inside the article scroll view, outside the selectable article text.
/// Only this app-owned control can ask the native reader to summarize or copy.
enum SummaryCard: Equatable {
    case idle, loading, ready(String), failed(String)

    var payload: [String: String] {
        switch self {
        case .idle: ["state": "idle", "title": String(localized: "Zusammenfassen")]
        case .loading: ["state": "loading", "title": String(localized: "Summarizing…")]
        case .ready(let text): ["state": "ready", "title": String(localized: "Summary"), "text": text]
        case .failed(let reason): ["state": "error", "title": String(localized: "Try again"), "text": reason]
        }
    }

    static let style = #"""
    body > #brief {
      --glow: #905425;
      --wash: #f7eee2;
      --wash-end: #f9f6f1;
      --border: #98591e30;
      margin: 0 0 1.15rem; overflow:hidden; border-radius: 18px;
      color:var(--ink); font: .86rem/1.48 -apple-system, system-ui, sans-serif;
      background:linear-gradient(112deg,var(--wash),var(--wash-end)); border:1px solid var(--border);
    }
    @media (prefers-color-scheme: dark) {
      body > #brief { --glow: #ffca94; --wash: #2b231f; --wash-end: #1c1b1c; --border: #fcc79833; }
      body > #brief.oled { --wash: #191919; --wash-end: #0e0e0e; }
    }
    body > #brief button {
      appearance:none; border:none; background:none; padding:0; color:inherit;
      min-height:46px; font:inherit; font-weight:600; cursor:pointer; display:flex;
      align-items:center; gap:9px; text-align:start; -webkit-tap-highlight-color:transparent;
    }
    body > #brief button:active { opacity:.62; }
    #brief .toggle { padding:9px 16px; width:100%; font-size:.8rem; }
    #brief .star { flex:none; width:21px; height:21px; color:var(--glow); }
    #brief .arrow { flex:none; margin:0 3px 4px auto; width:9px; height:9px;
      border-right:2px solid var(--subtle); border-bottom:2px solid var(--subtle); transform:rotate(45deg); }
    #brief [aria-expanded=true] .arrow { transform:rotate(225deg); margin-bottom:-3px; }
    #brief .details { padding:0 16px; }
    #brief .copy { border-top:1px solid var(--border); width:100%; color:var(--glow); font-size:.74rem; }
    #brief .details p { margin:0 0 .76em; }
    #brief .details .lead { font-size:1.04em; font-weight:500; line-height:1.42; }
    #brief .point { position:relative; padding-left:1em; }
    #brief .point::before { content:""; position:absolute; left:0; top:.56em; width:.34em; height:.34em;
      border-radius:50%; background:var(--glow); }
    #brief[data-state=error] .details { color:var(--subtle); }
    body > #brief[data-state=error] .copy, #brief[data-state=loading] .arrow { display:none; }
    #brief .toggle:disabled { opacity:1; }
    @media (prefers-reduced-motion:no-preference) {
      #brief .arrow { transition:transform .24s; }
      #brief .details { animation:appear .24s ease-out; }
      #brief[data-state=loading] .star { animation:pulse .8s alternate infinite; }
      @keyframes appear { from { opacity:0; transform:translateY(-5px); } }
      @keyframes pulse { from { opacity:.4; } to { opacity:1; } }
    }
    """#

    static let script = #"""
    (() => {
        const card = document.querySelector("body > header + aside#brief")
        if (!card) return
        const toggle = card.querySelector(".toggle")
        const details = card.querySelector(".details")
        const content = card.querySelector(".content")
        const copy = card.querySelector(".copy")
        const send = action => window.webkit.messageHandlers.readerSummary.postMessage(action)
        function expand(open) {
            toggle.setAttribute("aria-expanded", String(open))
            details.hidden = !open
        }
        toggle.addEventListener("click", e => {
            if (!e.isTrusted) return
            if (card.dataset.state === "ready") expand(details.hidden)
            else if (!toggle.disabled) send("request")
        })
        const copyTitle = copy.textContent
        copy.addEventListener("click", e => {
            if (!e.isTrusted || card.dataset.state !== "ready") return
            send("copy")
            copy.textContent = copy.dataset.done
            setTimeout(() => { copy.textContent = copyTitle }, 1600)
        })
        window.readerSummary = (payload, reveal) => {
            const {state, title, text} = payload
            toggle.querySelector(".title").textContent = title
            toggle.disabled = state === "loading"
            card.dataset.state = state
            content.replaceChildren()
            if (text) {
                for (const raw of text.split(/\r?\n/)) {
                    const line = raw.trim()
                    if (!line) continue
                    const row = document.createElement("p")
                    if (/^[-*•]\s/.test(line)) row.className = "point"
                    else if (!content.firstChild) row.className = "lead"
                    // Only bullet points and emphasis. Never interpret model output as HTML.
                    for (const part of line.replace(/^[-*•]\s+/, "").split(/(\*\*[^*]+\*\*)/)) {
                        if (part.startsWith("**") && part.endsWith("**") && part.length > 4) {
                            const emphasis = document.createElement("strong")
                            emphasis.textContent = part.slice(2,-2)
                            row.append(emphasis)
                        } else row.append(part)
                    }
                    content.append(row)
                }
            }
            expand(Boolean(text))
            if (reveal && card.getBoundingClientRect().top < 0) {
                card.scrollIntoView({block:"start",behavior:matchMedia("(prefers-reduced-motion: reduce)").matches ? "instant" : "smooth"})
            }
        }
    })()
    """#
}
