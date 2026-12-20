import SwiftUI

/// In-app legal documents. The full text of the privacy policy and
/// the terms of use ships inside the app bundle (copies of the
/// published documents), so both screens work offline with no
/// hosting dependency and no network fetch — App Review and users
/// without a connection see exactly the same words.
enum LegalDocument: CaseIterable, Identifiable {
    var id: Self { self }
    case privacyPolicy
    case termsOfUse

    var title: String {
        switch self {
        case .privacyPolicy: return "Privacy Policy"
        case .termsOfUse: return "Terms of Use"
        }
    }

    var resourceName: String {
        switch self {
        case .privacyPolicy: return "PrivacyPolicy"
        case .termsOfUse: return "TermsOfUse"
        }
    }

    /// The document's full text, loaded from the app bundle. Returns
    /// nil only if the bundled copy is missing (a build error the
    /// unit tests catch); the view then says so plainly instead of
    /// rendering a blank screen.
    var text: String? {
        guard let url = Bundle.main.url(forResource: resourceName, withExtension: "md"),
              let raw = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        return raw
    }
}

/// Renders one bundled legal document: "# " lines are the title,
/// "## " lines are section headers, "- " lines are bullets, and
/// everything else is body text with inline **bold** preserved via
/// markdown parsing per line.
struct LegalDocumentView: View {
    let document: LegalDocument
    /// The document title keeps its design size and scales with
    /// Dynamic Type relative to title2 (A29).
    @ScaledMetric(relativeTo: .title2) private var titleSize: CGFloat = 24

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let text = document.text {
                    ForEach(Array(Self.blocks(from: text).enumerated()), id: \.offset) { _, block in
                        blockView(block)
                    }
                } else {
                    Text("This document could not be loaded from the app bundle. Reinstalling FuelForm restores it.")
                        .font(.ff(.subheadline))
                        .foregroundStyle(Color.ffTextSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .ffScreen()
        .navigationTitle(document.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private enum Block {
        case title(String)
        case header(String)
        case bullet(String)
        case paragraph(String)
    }

    /// Splits the markdown source into renderable blocks. Wrapped
    /// lines are joined into their paragraph (or bullet) so the text
    /// reads as prose, not as the raw file.
    private static func blocks(from text: String) -> [Block] {
        var blocks: [Block] = []
        var current: Block? = nil

        func flush() {
            if let current { blocks.append(current) }
            current = nil
        }

        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flush()
            } else if line.hasPrefix("## ") {
                flush()
                blocks.append(.header(String(line.dropFirst(3))))
            } else if line.hasPrefix("# ") {
                flush()
                blocks.append(.title(String(line.dropFirst(2))))
            } else if line.hasPrefix("- ") {
                flush()
                current = .bullet(String(line.dropFirst(2)))
            } else {
                switch current {
                case .bullet(let existing):
                    current = .bullet(existing + " " + line)
                case .paragraph(let existing):
                    current = .paragraph(existing + " " + line)
                default:
                    flush()
                    current = .paragraph(line)
                }
            }
        }
        flush()
        return blocks
    }

    @ViewBuilder
    private func blockView(_ block: Block) -> some View {
        switch block {
        case .title(let text):
            Text(text)
                .font(.system(size: titleSize, weight: .bold))
                .foregroundStyle(Color.ffTextPrimary)
        case .header(let text):
            Text(text)
                .font(.ff(.headline))
                .foregroundStyle(Color.ffTextPrimary)
                .padding(.top, 8)
        case .bullet(let text):
            HStack(alignment: .top, spacing: 8) {
                Text("•")
                    .font(.ff(.subheadline))
                    .foregroundStyle(Color.ffTextSecondary)
                inlineText(text)
            }
        case .paragraph(let text):
            inlineText(text)
        }
    }

    /// Body text with **bold** spans rendered bold. Falls back to
    /// the plain string if markdown parsing ever fails.
    private func inlineText(_ text: String) -> some View {
        Group {
            if let attributed = try? AttributedString(
                markdown: text,
                options: AttributedString.MarkdownParsingOptions(
                    interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                Text(attributed)
            } else {
                Text(text)
            }
        }
        .font(.ff(.subheadline))
        .foregroundStyle(Color.ffTextPrimary)
        .fixedSize(horizontal: false, vertical: true)
    }
}
