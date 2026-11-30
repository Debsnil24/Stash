import StashCore
import SwiftUI

struct PanelView: View {
    @Bindable var model: AppModel
    @FocusState private var searchFocused: Bool
    /// Which row the pointer is over, so a right-click can select it without the
    /// context menu builder having to mutate anything.
    @State private var hoveredIndex: Int?

    var body: some View {
        // One timeline for the whole panel drives every relative timestamp, instead
        // of each row owning a timer.
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            VStack(spacing: 0) {
                header
                Divider().opacity(0.5)
                categoryChips
                Divider().opacity(0.5)

                HSplitLayout {
                    listOrEmptyState(now: timeline.date)
                } detail: {
                    PreviewPane(
                        item: model.selectedItem,
                        selection: model.selectedItems,
                        imageStore: model.store.imageStore
                    )
                }

                Divider().opacity(0.5)
                shortcutBar

                if let message = model.statusMessage {
                    statusBar(message)
                }
            }
        }
        .background(PanelBackground())
        .onAppear {
            searchFocused = true
            model.panel.installKeyMonitor(
                onDown: { model.moveSelection(by: 1, extending: $0) },
                onUp: { model.moveSelection(by: -1, extending: $0) },
                onReturn: { model.pasteSelected() },
                onEscape: { model.escape() },
                onDelete: { model.deleteSelected() },
                onNumber: { model.pasteRow(at: $0 - 1) },
                onSettings: { model.openSettings() },
                onRightClick: {
                    guard let index = hoveredIndex else { return }
                    model.selectForContextMenu(at: index)
                }
            )
        }
        .onDisappear { model.panel.uninstallKeyMonitor() }
        .onChange(of: model.searchText) {
            model.resetSelection()
            model.refresh()
        }
        .onChange(of: model.kindFilter) {
            model.resetSelection()
            model.refresh()
        }
        .alert(
            "Grant Accessibility to paste automatically",
            isPresented: Binding(
                get: { model.accessibilityExplainer != nil },
                set: {
                    if !$0 {
                        model.accessibilityExplainer = nil
                    }
                }
            )
        ) {
            Button("Open System Settings") { Paster.openAccessibilitySettings() }
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.accessibilityExplainer ?? "")
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            TextField("Search", text: $model.searchText)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .font(.system(size: 14))

            if !model.searchText.isEmpty {
                Text(model.items.count == 1 ? "1 result" : "\(model.items.count) results")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .transition(.opacity)

                Button {
                    model.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }

            Divider()
                .frame(height: 16)
                .padding(.horizontal, 2)

            Button {
                model.openSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Settings (⌘,)")
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 11)
        .animation(.easeOut(duration: 0.12), value: model.searchText.isEmpty)
    }

    // MARK: - Categories

    /// A scrolling chip row rather than a segmented control: six categories do not
    /// fit a segmented picker at this width, and chips can carry counts.
    private var categoryChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                chip(title: "All", symbol: "square.grid.2x2", kind: nil)
                ForEach(ItemKind.allCases, id: \.self) { kind in
                    chip(title: kind.displayName, symbol: kind.symbolName, kind: kind)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.never)
    }

    private func chip(title: String, symbol: String, kind: ItemKind?) -> some View {
        let isActive = model.kindFilter == kind
        let count = model.count(of: kind)

        return Button {
            model.kindFilter = kind
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 10))
                Text(title)
                    .font(.system(size: 11, weight: isActive ? .semibold : .regular))
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 10))
                        .foregroundStyle(isActive ? Color.white.opacity(0.7) : Color.secondary)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                Capsule().fill(isActive ? Color.accentColor : Color.primary.opacity(0.07))
            )
            .foregroundStyle(isActive ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        // An empty category is still shown, but dimmed, so the set of chips does not
        // reshuffle under the pointer as history changes.
        .opacity(count == 0 && !isActive ? 0.45 : 1)
    }

    // MARK: - List

    @ViewBuilder
    private func listOrEmptyState(now: Date) -> some View {
        if model.items.isEmpty {
            emptyState
        } else {
            list(now: now)
        }
    }

    private func list(now: Date) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(model.items.enumerated()), id: \.element.persistentModelID) { index, item in
                        ItemRow(
                            item: item,
                            isSelected: model.isSelected(item),
                            imageStore: model.store.imageStore,
                            now: now,
                            onTogglePin: { model.togglePin(item) },
                            onHoverChanged: { hovering in
                                if hovering { hoveredIndex = index }
                                else if hoveredIndex == index { hoveredIndex = nil }
                            }
                        )
                        // Keyed by identity, not by index: indices shift when the
                        // filter or the search changes, which sent `scrollTo` to the
                        // wrong row.
                        .id(item.persistentModelID)
                        // SwiftUI's tap gestures do not report modifier flags, so the
                        // live `NSEvent` state is read at the moment of the click.
                        .onTapGesture {
                            let flags = NSEvent.modifierFlags
                            if flags.contains(.command) {
                                model.toggleSelection(at: index)
                            } else if flags.contains(.shift) {
                                model.extendSelection(to: index)
                            } else {
                                model.selectOnly(at: index)
                            }
                        }
                        .simultaneousGesture(
                            TapGesture(count: 2).onEnded {
                                guard !NSEvent.modifierFlags.contains(.command),
                                      !NSEvent.modifierFlags.contains(.shift)
                                else { return }
                                model.paste(item)
                            }
                        )
                        .contextMenu { contextMenu(for: item, at: index) }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .onChange(of: model.selectedIndex) { _, index in
                guard model.items.indices.contains(index) else { return }
                withAnimation(.easeOut(duration: 0.12)) {
                    proxy.scrollTo(model.items[index].persistentModelID, anchor: .center)
                }
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.items.count)
    }

    /// The row's context menu, plus the selection move that has to accompany it.
    ///
    /// SwiftUI gives no "menu is about to open" hook, but this closure is evaluated at
    /// exactly that moment, so the selection update rides along — deferred by one turn
    /// so it is not a state mutation during view building.
    ///
    /// The menu is built from what the selection is *about* to be rather than what it
    /// currently is: right-clicking an unselected row while three others are selected
    /// must not offer "Paste 3 items" and then act on one.
    private func contextMenu(for item: ClipboardItem, at index: Int) -> some View {
        // No mutation here. SwiftUI evaluates this during ordinary layout, so anything
        // that changes state would invalidate the view and loop forever. The selection
        // has already been moved by the right-click monitor in PanelController.
        let actsOnSelection = model.selectionCount > 1 && model.isSelected(item)

        return Group {
            if actsOnSelection {
                Button("Paste \(model.selectionCount) items as one block") {
                    model.pasteSelected()
                }
                Button("Delete \(model.selectionCount) items", role: .destructive) {
                    model.deleteSelected()
                }
            } else {
                Button("Paste") { model.paste(item) }
                Button(item.isPinned ? "Unpin" : "Pin") { model.togglePin(item) }
                Divider()
                Button("Delete", role: .destructive) { model.delete(item) }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 7) {
            Image(systemName: emptyStateSymbol)
                .font(.system(size: 26, weight: .light))
            Text(emptyStateTitle)
                .font(.system(size: 12, weight: .medium))
            Text(emptyStateDetail)
                .font(.system(size: 11))
                .multilineTextAlignment(.center)
                .foregroundStyle(.tertiary)
        }
        .foregroundStyle(.secondary)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyStateSymbol: String {
        if !model.searchText.isEmpty { return "magnifyingglass" }
        return model.kindFilter?.symbolName ?? "tray"
    }

    private var emptyStateTitle: String {
        if !model.searchText.isEmpty { return "No matches" }
        if let kind = model.kindFilter { return "No \(kind.displayName.lowercased()) yet" }
        return "Nothing copied yet"
    }

    private var emptyStateDetail: String {
        if !model.searchText.isEmpty { return "Nothing in your history matches “\(model.searchText)”." }
        if model.kindFilter != nil { return "Items land here as soon as you copy one." }
        return "Copy something and it will appear here."
    }

    // MARK: - Shortcuts

    /// A single click now only selects — the preview pane is the point of selecting —
    /// so the ways to actually paste need to be visible.
    private var shortcutBar: some View {
        HStack(spacing: 12) {
            if model.selectionCount > 1 {
                hint("↩", "Paste \(model.selectionCount) as one block")
                hint("⌘⌫", "Delete \(model.selectionCount)")
            } else {
                hint("↩", "Paste")
                hint("⌘1–9", "Paste row")
                hint("⌘⌫", "Delete")
            }
            hint("⌘/⇧ click", "Select several")
            Spacer(minLength: 0)
            hint("esc", "Close")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    private func hint(_ keys: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(keys)
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
            Text(label)
                .font(.system(size: 10))
        }
        .foregroundStyle(.secondary)
    }

    // MARK: - Status

    private func statusBar(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
            Button {
                model.statusMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.orange.opacity(0.08))
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// A fixed-width list beside a flexible detail pane. `HSplitView` would let the user
/// drag the divider to zero, and `NavigationSplitView` brings a sidebar chrome this
/// panel does not want.
private struct HSplitLayout<Primary: View, Detail: View>: View {
    @ViewBuilder let primary: Primary
    @ViewBuilder let detail: Detail

    var body: some View {
        HStack(spacing: 0) {
            primary
                .frame(width: 330)
            Divider().opacity(0.5)
            detail
        }
        .frame(maxHeight: .infinity)
    }
}
