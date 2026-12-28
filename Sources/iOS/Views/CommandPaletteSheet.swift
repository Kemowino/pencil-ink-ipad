import SwiftUI

/// Strictly opaque, zero-blur, zero-shadow `Cmd+K` Command Palette sheet for iPadOS/iOS.
struct CommandPaletteSheet: View {
    let candidates: [CommandPaletteCandidate]
    let maxPageCount: Int?
    let onSelect: (CommandPaletteTarget) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @FocusState private var isSearchFocused: Bool

    private var results: [CommandPaletteResult] {
        CommandPaletteEngine.search(
            query: query,
            candidates: candidates,
            maxPageCount: maxPageCount,
            limit: 30
        )
    }

    var body: some View {
        let items = results
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.secondary)

                TextField("Jump to page (:12), tab, book, or command…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($isSearchFocused)
                    .onSubmit {
                        if !items.isEmpty {
                            let idx = max(0, min(items.count - 1, selectedIndex))
                            let target = items[idx].target
                            dismiss()
                            onSelect(target)
                        }
                    }

                if !query.isEmpty {
                    Button {
                        query = ""
                        selectedIndex = 0
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                Button("Cancel") { dismiss() }
                    .font(.system(size: 14, weight: .medium))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(DesignTokens.chromePrimary(colorScheme))

            Rectangle()
                .fill(DesignTokens.hairline(colorScheme))
                .frame(height: 0.5)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if items.isEmpty {
                            Text("No matching commands, tabs, or books.")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .padding(.vertical, 36)
                        } else {
                            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                                let isSelected = (idx == min(selectedIndex, max(0, items.count - 1)))
                                Button {
                                    dismiss()
                                    onSelect(item.target)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: item.iconName)
                                            .font(.system(size: 16, weight: .medium))
                                            .foregroundColor(DesignTokens.accent(colorScheme))
                                            .frame(width: 24)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.title)
                                                .font(.system(size: 14.5, weight: .semibold))
                                                .foregroundColor(.primary)
                                                .lineLimit(1)
                                            if !item.subtitle.isEmpty {
                                                Text(item.subtitle)
                                                    .font(.system(size: 11.5))
                                                    .foregroundColor(.secondary)
                                                    .lineLimit(1)
                                            }
                                        }

                                        Spacer()

                                        if !item.shortcutHint.isEmpty {
                                            Text(item.shortcutHint)
                                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                                .foregroundColor(.secondary)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 3)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 5)
                                                        .fill(DesignTokens.controlFill(colorScheme))
                                                )
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .background(isSelected ? DesignTokens.accent(colorScheme).opacity(0.14) : Color.clear)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .id(item.id)

                                Rectangle()
                                    .fill(DesignTokens.hairline(colorScheme))
                                    .frame(height: 0.5)
                                    .padding(.leading, 52)
                            }
                        }
                    }
                }
                .onChange(of: selectedIndex) { newIdx in
                    if newIdx >= 0 && newIdx < items.count {
                        proxy.scrollTo(items[newIdx].id, anchor: .center)
                    }
                }
            }
            .background(DesignTokens.canvasBackdrop(colorScheme))
        }
        .background(DesignTokens.chromePrimary(colorScheme))
        .background(
            Group {
                Button("") {
                    if !items.isEmpty { selectedIndex = min(items.count - 1, selectedIndex + 1) }
                }
                .keyboardShortcut(.downArrow, modifiers: [])

                Button("") {
                    if !items.isEmpty { selectedIndex = max(0, selectedIndex - 1) }
                }
                .keyboardShortcut(.upArrow, modifiers: [])

                Button("") { dismiss() }
                    .keyboardShortcut(.escape, modifiers: [])
            }
            .opacity(0)
            .allowsHitTesting(false)
        )
        .onChange(of: query) { _ in
            selectedIndex = 0
        }
        .onAppear {
            selectedIndex = 0
            isSearchFocused = true
        }
    }
}
