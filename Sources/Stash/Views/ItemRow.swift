import AppKit
import StashCore
import SwiftUI

struct ItemRow: View {
    let item: ClipboardItem
    let isSelected: Bool
    let imageStore: ImageStore
    let onTogglePin: () -> Void
    /// Lifted out of the row so the panel can tell which row a right-click landed on.
    var onHoverChanged: (Bool) -> Void = { _ in }

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 10) {
            ItemThumbnail(item: item, imageStore: imageStore, size: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(preview)
                    .lineLimit(2)
                    .font(.system(size: 13))
                    // White on the accent fill; `.primary` is near-black in light mode.
                    .foregroundStyle(isSelected ? Color.white : Color.primary)

                metadata
            }

            Spacer(minLength: 8)

            Button(action: onTogglePin) {
                Image(systemName: item.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 11, weight: .medium))
                    .rotationEffect(.degrees(item.isPinned ? 0 : 45))
            }
            .buttonStyle(.plain)
            .foregroundStyle(isSelected ? Color.white : item.isPinned ? Color.accentColor : Color.secondary)
            .opacity(item.isPinned || isHovering ? 1 : 0)
            // Invisible is not enough: a hidden pin still caught clicks meant for the row.
            .allowsHitTesting(item.isPinned || isHovering)
            .help(item.isPinned ? "Unpin" : "Pin (exempt from the history limit)")
            .accessibilityLabel(item.isPinned ? "Unpin" : "Pin")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(background)
        .contentShape(Rectangle())
        .onHover {
            isHovering = $0
            onHoverChanged($0)
        }
    }

    @ViewBuilder
    private var background: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        if isSelected {
            shape.fill(Color.accentColor.opacity(0.85))
        } else if isHovering {
            shape.fill(Color.primary.opacity(0.07))
        } else {
            shape.fill(Color.clear)
        }
    }

    private var metadata: some View {
        HStack(spacing: 5) {
            if let icon = item.appIcon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 11, height: 11)
            }
            if let appName = item.appName {
                Text(appName)
            }
            Text("·")
            // The timeline wraps only this text, so a tick redraws the timestamp
            // rather than the whole panel and its preview.
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                Text(item.lastCopiedAt, format: .relative(presentation: .numeric))
            }
            if let detail = kindDetail {
                Text("·")
                Text(detail)
            }
            if item.hasFormatting {
                Image(systemName: "textformat")
                    .help("Keeps its formatting when pasted")
            }
        }
        .font(.system(size: 10))
        .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
        .lineLimit(1)
    }

    /// The one extra fact worth a row: image dimensions, file count, link host.
    private var kindDetail: String? {
        switch item.kind {
        case .image:
            guard let filename = item.imageFilename,
                  let size = ThumbnailCache.shared.pixelSize(forFilename: filename, in: imageStore)
            else { return nil }
            return "\(Int(size.width)) × \(Int(size.height))"
        case .file:
            let count = item.filePaths.count
            return count == 1 ? "1 file" : "\(count) files"
        case .link:
            return URL(string: item.text ?? "")?.host()
        case .text, .color:
            return nil
        }
    }

    private var preview: String {
        switch item.kind {
        case .image:
            return "Image"
        case .file:
            return item.filePaths
                .map { URL(fileURLWithPath: $0).lastPathComponent }
                .joined(separator: ", ")
        case .text, .link, .color:
            // Bounded before transforming. Doing it the other way round rebuilt the
            // whole string on every render pass, and `lineLimit(2)` does not help:
            // it truncates display, not measurement.
            return TextPreview.singleLine(item.text ?? "")
        }
    }
}

/// The leading badge: a real thumbnail for images, a colour swatch for colours,
/// the source-app-agnostic kind glyph for everything else.
struct ItemThumbnail: View {
    let item: ClipboardItem
    let imageStore: ImageStore
    let size: CGFloat

    var body: some View {
        Group {
            switch item.kind {
            case .image:
                imageBadge
            case .color:
                colorBadge
            case .text, .link, .file:
                glyphBadge
            }
        }
        .frame(width: size, height: size)
    }

    @ViewBuilder
    private var imageBadge: some View {
        if let filename = item.imageFilename,
           let thumbnail = ThumbnailCache.shared.thumbnail(forFilename: filename, in: imageStore)
        {
            Image(nsImage: thumbnail)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        } else {
            // Spec §6: a row whose image file is missing renders a placeholder.
            glyph("photo.badge.exclamationmark")
        }
    }

    @ViewBuilder
    private var colorBadge: some View {
        let swatch = item.colorHex.flatMap { NSColor(hexString: $0) }.map(Color.init(nsColor:))
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(swatch ?? Color.secondary.opacity(0.2))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
            )
    }

    private var glyphBadge: some View {
        glyph(item.kind.symbolName)
    }

    private func glyph(_ name: String) -> some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(Color.primary.opacity(0.07))
            .overlay(
                Image(systemName: name)
                    .font(.system(size: size * 0.42, weight: .regular))
                    .foregroundStyle(.secondary)
            )
    }
}
