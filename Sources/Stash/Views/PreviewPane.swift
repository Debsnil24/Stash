import AppKit
import StashCore
import SwiftData
import SwiftUI

/// The right-hand detail for the selected row. Answers "is this the thing I want?"
/// without having to paste it somewhere and find out.
struct PreviewPane: View {
    let item: ClipboardItem?
    /// The whole selection. When it holds more than one row the pane previews the
    /// combined block instead of a single item — pasting several things at once
    /// should never be a blind action.
    var selection: [ClipboardItem] = []
    let imageStore: ImageStore

    var body: some View {
        Group {
            if selection.count > 1 {
                multiPreview(selection)
            } else if let item {
                VStack(alignment: .leading, spacing: 0) {
                    content(for: item)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    Divider()
                    footer(for: item)
                }
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Shows the exact text that will be written, in paste order.
    private func multiPreview(_ items: [ClipboardItem]) -> some View {
        let plan = PasteComposer.plan(for: items)

        return VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                Group {
                    switch plan.payload {
                    case .text(let text):
                        let bounded = TextPreview.bounded(text)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(bounded.text)
                                .font(.system(size: 12))
                                .textSelection(.enabled)
                            if bounded.isTruncated {
                                truncationNote(shown: bounded.text.count, of: bounded.fullCount)
                            }
                        }
                    case .files(let paths):
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(paths, id: \.self) { path in
                                Text(path).font(.system(size: 11, design: .monospaced))
                            }
                        }
                    case .nothing:
                        Text("Images cannot be combined into one paste.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            HStack(spacing: 6) {
                Image(systemName: "square.on.square")
                Text("\(items.count) items, oldest first")
                if plan.skippedImageCount > 0 {
                    Text("·")
                    Text("\(plan.skippedImageCount) image\(plan.skippedImageCount == 1 ? "" : "s") left out")
                }
                Spacer(minLength: 0)
                Text("Pastes as one block")
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private func content(for item: ClipboardItem) -> some View {
        switch item.kind {
        case .image:
            imagePreview(for: item)
        case .color:
            colorPreview(for: item)
        case .file:
            filePreview(for: item)
        case .text, .link:
            textPreview(for: item)
        }
    }

    @ViewBuilder
    private func imagePreview(for item: ClipboardItem) -> some View {
        if let filename = item.imageFilename,
           let image = ThumbnailCache.shared.fullImage(forFilename: filename, in: imageStore)
        {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(14)
        } else {
            placeholder("photo.badge.exclamationmark", "The image file is missing.")
        }
    }

    private func colorPreview(for item: ClipboardItem) -> some View {
        let color = item.colorHex.flatMap { NSColor(hexString: $0) }.map(Color.init(nsColor:))
        return VStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(color ?? Color.secondary.opacity(0.2))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                )
                .frame(height: 120)
            Text(item.colorHex ?? "")
                .font(.system(size: 15, weight: .medium, design: .monospaced))
                .textSelection(.enabled)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private func filePreview(for item: ClipboardItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(item.filePaths, id: \.self) { path in
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                            .resizable()
                            .frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(URL(fileURLWithPath: path).lastPathComponent)
                                .font(.system(size: 12))
                                .lineLimit(1)
                            Text(URL(fileURLWithPath: path).deletingLastPathComponent().path)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.head)
                        }
                        Spacer(minLength: 0)
                        if !FileManager.default.fileExists(atPath: path) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.system(size: 10))
                                .foregroundStyle(.orange)
                                .help("This file no longer exists at that path")
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func textPreview(for item: ClipboardItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if item.kind == .link, let url = URL(string: item.text ?? ""), let host = url.host() {
                    Label(host, systemImage: "link")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                // The attributed rendering when the source gave us formatting, so a
                // styled snippet looks the way it will paste. Plain otherwise.
                if let formatted = FormattedPreviewCache.preview(for: item) {
                    Text(formatted.text)
                        .textSelection(.enabled)
                    if formatted.isTruncated {
                        truncationNote(shown: formatted.text.characters.count, of: nil)
                    }
                } else {
                    let bounded = TextPreview.bounded(item.text ?? "")
                    Text(bounded.text)
                        .font(.system(size: 12, design: item.kind == .link ? .monospaced : .default))
                        .textSelection(.enabled)
                    if bounded.isTruncated {
                        truncationNote(shown: bounded.text.count, of: bounded.fullCount)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Says what was held back, so a truncated preview is never mistaken for a
    /// truncated item — the whole thing still pastes.
    private func truncationNote(shown: Int, of total: Int?) -> some View {
        let suffix = total.map { " of \($0.formatted())" } ?? ""
        return Label(
            "Showing the first \(shown.formatted())\(suffix) characters. Pasting uses the whole item.",
            systemImage: "text.append"
        )
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
    }

    private func placeholder(_ symbol: String, _ message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 26))
            Text(message)
                .font(.system(size: 11))
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func footer(for item: ClipboardItem) -> some View {
        HStack(spacing: 6) {
            Image(systemName: item.kind.symbolName)
            Text(item.kind.displayName)
            if let appName = item.appName {
                Text("·")
                Text(appName)
            }
            Spacer(minLength: 0)
            Text(item.lastCopiedAt, format: .dateTime.hour().minute())
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

/// The last parsed formatted preview, keyed by the item it came from. `body` re-runs
/// on every selection and list change, and re-parsing the RTF each time was the
/// expensive part. One entry is enough: the pane shows one item at a time.
@MainActor
private enum FormattedPreviewCache {
    typealias Preview = (text: AttributedString, isTruncated: Bool)

    private static var last: (id: PersistentIdentifier, preview: Preview?)?

    static func preview(for item: ClipboardItem) -> Preview? {
        if let last, last.id == item.persistentModelID { return last.preview }
        let preview: Preview? = item.rtfData
            .flatMap { TextPreview.formatted(rtf: $0) }
            .flatMap { formatted in
                (try? AttributedString(formatted.text)).map { ($0, formatted.isTruncated) }
            }
        last = (item.persistentModelID, preview)
        return preview
    }
}
