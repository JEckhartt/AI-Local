import SwiftUI

/// Lightweight markdown: inline styles via AttributedString, fenced code blocks as monospaced boxes.
struct MarkdownText: View {
    let text: String
    var showCursor: Bool = false

    private struct Segment: Identifiable {
        let id: Int
        let isCode: Bool
        let content: String
    }

    private var segments: [Segment] {
        let parts = text.components(separatedBy: "```")
        return parts.enumerated().compactMap { i, part in
            if i % 2 == 1 {
                // Drop the language hint on the first line.
                var lines = part.components(separatedBy: "\n")
                if let first = lines.first, !first.contains(" "), lines.count > 1 { lines.removeFirst() }
                let code = lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
                return Segment(id: i, isCode: true, content: code)
            }
            let t = part.trimmingCharacters(in: .newlines)
            return t.isEmpty ? nil : Segment(id: i, isCode: false, content: t)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let segs = segments
            ForEach(segs) { seg in
                let last = seg.id == segs.last?.id
                if seg.isCode {
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(seg.content)
                            .font(.system(size: 13.5, design: .monospaced))
                            .padding(12)
                            .textSelection(.enabled)
                    }
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.secondarySystemBackground)))
                } else {
                    (Text(Self.attributed(seg.content)) + (showCursor && last ? Text(" ▍").foregroundColor(.primary) : Text("")))
                        .font(.system(size: 16))
                        .lineSpacing(4)
                        .textSelection(.enabled)
                }
            }
            if showCursor && (segs.last?.isCode ?? true) {
                Text("▍").font(.system(size: 16))
            }
        }
    }

    static func attributed(_ s: String) -> AttributedString {
        let rendered = s
            .components(separatedBy: "\n")
            .map { line -> String in
                // Headings and bullets: keep them readable without block layout.
                var l = line
                if let r = l.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                    l = "**" + String(l[r.upperBound...]) + "**"
                } else if let r = l.range(of: #"^\s*[-*]\s+"#, options: .regularExpression) {
                    l = "•  " + String(l[r.upperBound...])
                }
                return l
            }
            .joined(separator: "\n")
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        return (try? AttributedString(markdown: rendered, options: options)) ?? AttributedString(s)
    }
}
