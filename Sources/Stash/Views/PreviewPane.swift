import AppKit
import StashCore
import SwiftUI

/// The right-hand detail for the selected row. Answers "is this the thing I want?"
/// without having to paste it somewhere and find out.
struct PreviewPane: View {
    let item: ClipboardItem?
    let imageStore: ImageStore

    var body: some View {
        Group {
            if let item {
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
                if let rtf = item.rtfData,
                   let attributed = try? AttributedString(
                       NSAttributedString(rtf: rtf, documentAttributes: nil) ?? NSAttributedString()
                   )
                {
                    Text(attributed)
                        .textSelection(.enabled)
                } else {
                    Text(item.text ?? "")
                        .font(.system(size: 12, design: item.kind == .link ? .monospaced : .default))
                        .textSelection(.enabled)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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
