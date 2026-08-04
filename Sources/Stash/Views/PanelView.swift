import SwiftUI
import StashCore

struct PanelView: View {
    @Bindable var model: AppModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            searchField
            categoryTabs
            Divider()
            list
            if let message = model.statusMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(8)
            }
        }
        .background(PanelBackground().ignoresSafeArea())
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .onAppear {
            searchFocused = true
            model.panel.installKeyMonitor(
                onDown: { model.moveSelection(by: 1) },
                onUp: { model.moveSelection(by: -1) },
                onReturn: { model.pasteSelected() },
                onEscape: { model.panel.hide(restoringFocus: true) }
            )
        }
        .onDisappear { model.panel.uninstallKeyMonitor() }
        // Live filtering. This replaces the `didSet` observers that @Observable removes.
        .onChange(of: model.searchText) { model.refresh() }
        .onChange(of: model.kindFilter) { model.refresh() }
        .alert(
            "Grant Accessibility to paste automatically",
            isPresented: Binding(
                get: { model.accessibilityExplainer != nil },
                set: { if !$0 { model.accessibilityExplainer = nil } }
            )
        ) {
            Button("Open System Settings") { Paster.openAccessibilitySettings() }
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.accessibilityExplainer ?? "")
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search", text: $model.searchText)
                .textFieldStyle(.plain)
                .focused($searchFocused)
        }
        .padding(10)
    }

    private var categoryTabs: some View {
        Picker("", selection: $model.kindFilter) {
            Text("All").tag(ItemKind?.none)
            ForEach(ItemKind.allCases, id: \.self) { kind in
                Text(kind.displayName).tag(ItemKind?.some(kind))
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(model.items.enumerated()), id: \.element.persistentModelID) { index, item in
                        ItemRow(
                            item: item,
                            isSelected: index == model.selectedIndex,
                            imageStore: model.store.imageStore,
                            onTogglePin: { model.togglePin(item) }
                        )
                        .id(index)
                        .onTapGesture { model.selectedIndex = index; model.paste(item) }
                        .contextMenu {
                            Button(item.isPinned ? "Unpin" : "Pin") { model.togglePin(item) }
                            Button("Delete", role: .destructive) { model.delete(item) }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            .onChange(of: model.selectedIndex) { _, index in
                proxy.scrollTo(index, anchor: .center)
            }
        }
    }
}
