import AppKit
import SwiftUI
import StashCore

struct ItemRow: View {
    let item: ClipboardItem
    let isSelected: Bool
    let imageStore: ImageStore
    let onTogglePin: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            icon
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(preview)
                    .lineLimit(2)
                    .font(.body)
                HStack(spacing: 6) {
                    if let appName = item.appName {
                        Text(appName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(item.lastCopiedAt, style: .relative)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            Button(action: onTogglePin) {
                Image(systemName: item.isPinned ? "pin.fill" : "pin")
            }
            .buttonStyle(.plain)
            .foregroundStyle(item.isPinned ? Color.accentColor : Color.secondary)
            .help(item.isPinned ? "Unpin" : "Pin (exempt from the 500-item cap)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(isSelected ? Color.accentColor.opacity(0.25) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }

    private var preview: String {
        switch item.kind {
        case .image: "Image"
        case .text, .richText:
            (item.text ?? "")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    @ViewBuilder
    private var icon: some View {
        if item.kind == .image,
           let filename = item.imageFilename,
           let data = imageStore.data(forFilename: filename),
           let nsImage = NSImage(data: data) {
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        } else if item.kind == .image {
            // Spec §6: a row whose image file is missing renders a placeholder.
            Image(systemName: "photo.badge.exclamationmark")
                .foregroundStyle(.secondary)
        } else {
            Image(systemName: item.kind == .richText ? "textformat" : "text.alignleft")
                .foregroundStyle(.secondary)
        }
    }
}
