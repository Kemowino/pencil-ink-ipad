import SwiftUI

private struct LiveCoverPreviewCard: View {
    let title: String
    let coverColor: Color
    let badgeText: String?
    let template: PaperTemplate?

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack {
            Spacer()
            HStack(spacing: 16) {
                // Miniature Book Cover
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(coverColor)

                    VStack(spacing: 4) {
                        if let badge = badgeText {
                            Text(badge)
                                .font(.system(size: 7, weight: .heavy))
                                .tracking(1.0)
                                .foregroundColor(Color(red: 0.61, green: 0.49, blue: 0.33))
                        }
                        Text(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled" : title)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(Color(white: 0.14))
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 7)
                    .frame(maxWidth: .infinity)
                    .background(Color.white.opacity(0.94))
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .padding(.leading, 16)
                    .padding(.trailing, 9)
                    .padding(.top, 14)
                    .frame(maxHeight: .infinity, alignment: .top)

                    LinearGradient(
                        colors: [Color.black.opacity(0.26), Color.white.opacity(0.14), Color.black.opacity(0.20), Color.clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 11)
                }
                .frame(width: 92, height: 124)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(DesignTokens.elevatedBorder(colorScheme), lineWidth: 0.9)
                )

                // Optional Live Paper Template Swatch
                if let tpl = template {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.white)
                        Canvas { ctx, sz in
                            let strokeCol = Color(red: 0.72, green: 0.78, blue: 0.86)
                            switch tpl {
                            case .blank:
                                break
                            case .lined:
                                var y: CGFloat = 14
                                while y < sz.height - 6 {
                                    var p = Path()
                                    p.move(to: CGPoint(x: 8, y: y))
                                    p.addLine(to: CGPoint(x: sz.width - 8, y: y))
                                    ctx.stroke(p, with: .color(strokeCol), lineWidth: 0.7)
                                    y += 11
                                }
                            case .grid:
                                let step: CGFloat = 10
                                var x: CGFloat = 8
                                while x < sz.width - 4 {
                                    var p = Path()
                                    p.move(to: CGPoint(x: x, y: 6))
                                    p.addLine(to: CGPoint(x: x, y: sz.height - 6))
                                    ctx.stroke(p, with: .color(strokeCol.opacity(0.75)), lineWidth: 0.6)
                                    x += step
                                }
                                var y: CGFloat = 8
                                while y < sz.height - 4 {
                                    var p = Path()
                                    p.move(to: CGPoint(x: 6, y: y))
                                    p.addLine(to: CGPoint(x: sz.width - 6, y: y))
                                    ctx.stroke(p, with: .color(strokeCol.opacity(0.75)), lineWidth: 0.6)
                                    y += step
                                }
                            case .dot:
                                let step: CGFloat = 10
                                var y: CGFloat = 10
                                while y < sz.height - 6 {
                                    var x: CGFloat = 10
                                    while x < sz.width - 6 {
                                        ctx.fill(Path(ellipseIn: CGRect(x: x - 0.9, y: y - 0.9, width: 1.8, height: 1.8)), with: .color(strokeCol))
                                        x += step
                                    }
                                    y += step
                                }
                            case .cornell:
                                let cueX: CGFloat = sz.width * 0.30
                                let headerY: CGFloat = 18
                                let summaryY: CGFloat = sz.height - 22
                                var y: CGFloat = headerY + 9
                                while y < summaryY - 3 {
                                    var p = Path()
                                    p.move(to: CGPoint(x: cueX + 3, y: y))
                                    p.addLine(to: CGPoint(x: sz.width - 6, y: y))
                                    ctx.stroke(p, with: .color(strokeCol), lineWidth: 0.65)
                                    y += 9
                                }
                                let ruleCol = Color(red: 0.78, green: 0.48, blue: 0.48)
                                var divider = Path()
                                divider.move(to: CGPoint(x: 6, y: headerY))
                                divider.addLine(to: CGPoint(x: sz.width - 6, y: headerY))
                                divider.move(to: CGPoint(x: cueX, y: headerY))
                                divider.addLine(to: CGPoint(x: cueX, y: summaryY))
                                divider.move(to: CGPoint(x: 6, y: summaryY))
                                divider.addLine(to: CGPoint(x: sz.width - 6, y: summaryY))
                                ctx.stroke(divider, with: .color(ruleCol), lineWidth: 0.85)
                            }
                        }
                    }
                    .frame(width: 78, height: 108)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(DesignTokens.elevatedBorder(colorScheme), lineWidth: 0.8)
                    )
                }
            }
            Spacer()
        }
        .padding(.vertical, 8)
    }
}

struct NewNotebookSheet: View {
    @ObservedObject var vault: VaultManager
    let targetFolder: String
    let onCreated: (URL, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var title: String = "Untitled Notebook"
    @State private var selectedCoverID: Int = 0
    @State private var selectedTemplate: PaperTemplate = .lined
    @State private var errorMsg: String = ""

    private var selectedPalette: CoverPalette {
        HobonichiEngine.palette(for: title, customID: selectedCoverID)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LiveCoverPreviewCard(
                        title: title,
                        coverColor: Color(selectedPalette.bgColor),
                        badgeText: nil,
                        template: selectedTemplate
                    )
                }
                .listRowBackground(Color.clear)

                Section("Notebook Title") {
                    TextField("e.g. Lecture Notes, Organic Chemistry...", text: $title)
                }

                Section("Cover Color") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(HobonichiEngine.notebookPalettes) { pal in
                                Button {
                                    selectedCoverID = pal.id
                                    Haptics.selection()
                                } label: {
                                    Circle()
                                        .fill(Color(pal.bgColor))
                                        .frame(width: 34, height: 34)
                                        .overlay(
                                            Circle().stroke(
                                                selectedCoverID == pal.id ? DesignTokens.accent(colorScheme) : Color.white.opacity(0.25),
                                                lineWidth: selectedCoverID == pal.id ? 3 : 1.5
                                            )
                                        )
                                        .scaleEffect(selectedCoverID == pal.id ? 1.08 : 1.0)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }

                Section("Paper Template") {
                    Picker("Template", selection: $selectedTemplate) {
                        ForEach(PaperTemplate.allCases) { tpl in
                            Text(tpl.title).tag(tpl)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if !errorMsg.isEmpty {
                    Section {
                        Text(errorMsg).foregroundColor(.red).font(.caption)
                    }
                }
            }
            .navigationTitle("New Notebook")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Create") {
                        do {
                            let res = try vault.createNotebook(
                                title: title,
                                template: selectedTemplate,
                                coverID: selectedCoverID,
                                inFolder: targetFolder
                            )
                            dismiss()
                            onCreated(res.url, res.relPath)
                        } catch {
                            errorMsg = error.localizedDescription
                        }
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

struct NewHobonichiSheet: View {
    @ObservedObject var vault: VaultManager
    let targetFolder: String
    let onCreated: (URL, String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var title: String = "\(Calendar.current.component(.year, from: Date())) Hobonichi Techo Weeks"
    @State private var selectedCoverID: Int = 100
    @State private var startMode: String = "month"
    @State private var initialWeeks: Int = 12
    @State private var errorMsg: String = ""

    private var selectedPalette: CoverPalette {
        HobonichiEngine.palette(for: title, customID: selectedCoverID)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LiveCoverPreviewCard(
                        title: title,
                        coverColor: Color(selectedPalette.bgColor),
                        badgeText: "HOBONICHI",
                        template: nil
                    )
                }
                .listRowBackground(Color.clear)

                Section("Journal Title") {
                    TextField("e.g. 2026 Hobonichi Weeks", text: $title)
                }

                Section("Hobonichi Cover Fabric") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(HobonichiEngine.hoboPalettes) { pal in
                                Button {
                                    selectedCoverID = pal.id
                                    Haptics.selection()
                                } label: {
                                    Circle()
                                        .fill(Color(pal.bgColor))
                                        .frame(width: 34, height: 34)
                                        .overlay(
                                            Circle().stroke(
                                                selectedCoverID == pal.id ? DesignTokens.warmGold : Color.white.opacity(0.25),
                                                lineWidth: selectedCoverID == pal.id ? 3 : 1.5
                                            )
                                        )
                                        .scaleEffect(selectedCoverID == pal.id ? 1.08 : 1.0)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }

                Section("Starting Point") {
                    Picker("Start From", selection: $startMode) {
                        Text("This Week").tag("week")
                        Text("This Month").tag("month")
                        Text("Jan 1 (Full Year)").tag("year")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: startMode) { newVal in
                        if newVal == "year" { initialWeeks = 52 }
                    }
                }

                Section(
                    header: Text("Initial Weeks (Expandable Anytime)"),
                    footer: Text("Includes Page 1 Year-at-a-Glance & Glossary Index, Monthly Calendar spreads, Monday–Sunday Weekly + 3.55mm Graph spreads, and Back Notes — 100% compatible with Obsidian Pencil Ink.")
                ) {
                    Picker("Initial Weeks", selection: $initialWeeks) {
                        Text("4 Wks").tag(4)
                        Text("12 Wks").tag(12)
                        Text("26 Wks").tag(26)
                        Text("52 Wks").tag(52)
                    }
                    .pickerStyle(.segmented)
                }

                if !errorMsg.isEmpty {
                    Section {
                        Text(errorMsg).foregroundColor(.red).font(.caption)
                    }
                }
            }
            .navigationTitle("New Hobonichi Journal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Create") {
                        do {
                            let res = try vault.createHobonichiJournal(
                                title: title,
                                coverID: selectedCoverID,
                                startMode: startMode,
                                initialWeeks: initialWeeks,
                                inFolder: targetFolder
                            )
                            dismiss()
                            onCreated(res.url, res.relPath)
                        } catch {
                            errorMsg = error.localizedDescription
                        }
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}
