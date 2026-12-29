import SwiftUI

/// Strictly opaque, zero-blur, zero-shadow Quick Daily Capture sheet for iPadOS/iOS.
/// Appends a line-snapped note directly onto today's Hobonichi Week spread without leaving the current tab.
struct QuickCaptureSheet: View {
    let journals: [PDFItem]
    let preferredRelativePath: String?
    let onCapture: (_ text: String, _ target: PDFItem) -> Void
    let onCreateJournal: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var noteText: String = ""
    @State private var selectedRelPath: String = ""
    @FocusState private var isEditorFocused: Bool

    private var selectedJournal: PDFItem? {
        journals.first(where: { $0.relativePath == selectedRelPath }) ?? journals.first
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                if journals.isEmpty {
                    VStack(spacing: 14) {
                        Spacer()
                        Image(systemName: "calendar.badge.plus")
                            .font(.system(size: 42, weight: .light))
                            .foregroundColor(DesignTokens.accent(colorScheme))
                        Text("No Hobonichi Journal Yet")
                            .font(.headline)
                        Text("Create a Hobonichi Weeks journal first to capture daily notes from anywhere.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                        Button {
                            dismiss()
                            onCreateJournal()
                        } label: {
                            Text("Create Hobonichi Journal")
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 10)
                                .background(DesignTokens.accent(colorScheme))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    if journals.count > 1 {
                        HStack {
                            Text("Journal")
                                .font(.subheadline.weight(.medium))
                                .foregroundColor(.secondary)
                            Spacer()
                            Picker("Journal", selection: $selectedRelPath) {
                                ForEach(journals) { j in
                                    Text(j.name).tag(j.relativePath)
                                }
                            }
                            .pickerStyle(.menu)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                    } else if let only = journals.first {
                        HStack(spacing: 6) {
                            Image(systemName: "calendar")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(DesignTokens.accent(colorScheme))
                            Text("Today's Week in \(only.name)")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                    }

                    TextEditor(text: $noteText)
                        .font(.system(size: 15.5))
                        .scrollContentBackground(.hidden)
                        .padding(10)
                        .background(DesignTokens.chromePrimary(colorScheme))
                        .overlay(
                            RoundedRectangle(cornerRadius: DesignTokens.radiusCard, style: .continuous)
                                .stroke(DesignTokens.elevatedBorder(colorScheme), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.radiusCard, style: .continuous))
                        .focused($isEditorFocused)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 160)

                    Text("Tip: Prefix tasks with `- [ ] ` for clickable checkboxes.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 18)

                    Spacer()
                }
            }
            .background(DesignTokens.canvasBackdrop(colorScheme))
            .navigationTitle("Quick Daily Capture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                if !journals.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Capture") {
                            let trimmed = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty, let target = selectedJournal else { return }
                            dismiss()
                            onCapture(trimmed, target)
                        }
                        .fontWeight(.semibold)
                        .disabled(noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
        .onAppear {
            if let pref = preferredRelativePath, journals.contains(where: { $0.relativePath == pref }) {
                selectedRelPath = pref
            } else {
                selectedRelPath = journals.first?.relativePath ?? ""
            }
            isEditorFocused = true
        }
    }
}
