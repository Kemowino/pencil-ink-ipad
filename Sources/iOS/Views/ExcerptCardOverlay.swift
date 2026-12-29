import SwiftUI

/// Lightweight, opaque, zero-blur, zero-shadow corner excerpt card for iPadOS/iOS.
/// Displays a static cropped snapshot of another page with Jump to Source, Collapse/Expand, and Close
/// (immediately freeing the UIImage from RAM on close; zero timers).
struct ExcerptCardOverlay: View {
    @ObservedObject var hud: NotebookHUDState
    let cardBg: Color
    let hairlineColor: Color
    let onJump: (Int) -> Void
    let onClose: () -> Void

    @State private var isCollapsed: Bool = false

    var body: some View {
        if let img = hud.excerptImage, let pageIdx = hud.excerptPageIndex {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("Excerpt · P.\(pageIdx + 1)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Jump") {
                        onJump(pageIdx)
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(.borderless)
                    Button {
                        isCollapsed.toggle()
                    } label: {
                        Image(systemName: isCollapsed ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    Button {
                        isCollapsed = false
                        onClose()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(cardBg)

                if !isCollapsed {
                    Divider()
                    Image(uiImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 260, maxHeight: 190)
                        .background(Color.white)
                }
            }
            .frame(width: 260)
            .background(cardBg)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.radiusCard, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.radiusCard, style: .continuous)
                    .strokeBorder(hairlineColor, lineWidth: 1)
            )
        }
    }
}
