import SwiftUI

extension ReaderPreferences.Theme {
    var name: String {
        rawValue.capitalized
    }

    var isDark: Bool { self == .dark || self == .charcoal || self == .midnight }
    var scheme: ColorScheme { isDark ? .dark : .light }

    func textInk(_ contrast: Double) -> Color {
        contrast <= 1 ? ink.mix(with: background, by: 1 - contrast)
            : ink.mix(with: isDark ? .white : .black, by: (contrast - 1) * 4)
    }

    var background: Color {
        switch self {
        case .sepia: Paper.background
        case .light: .white
        case .dark: Color(red: 0.085, green: 0.10, blue: 0.105)
        case .ivory: Color(red: 1, green: 0.99, blue: 0.94)
        case .parchment: Color(red: 0.94, green: 0.87, blue: 0.74)
        case .sage: Color(red: 0.88, green: 0.92, blue: 0.85)
        case .mist: Color(red: 0.89, green: 0.93, blue: 0.96)
        case .charcoal: Color(red: 0.18, green: 0.18, blue: 0.19)
        case .midnight: Color(red: 0.05, green: 0.09, blue: 0.16)
        }
    }

    var ink: Color {
        switch self {
        case .sepia: Paper.ink
        case .light: Color(white: 0.11)
        case .dark, .charcoal: Color(red: 0.87, green: 0.85, blue: 0.79)
        case .midnight: Color(red: 0.82, green: 0.87, blue: 0.94)
        case .ivory, .parchment: Color(red: 0.22, green: 0.16, blue: 0.10)
        case .sage: Paper.ink
        case .mist: Color(red: 0.12, green: 0.19, blue: 0.26)
        }
    }

    var accent: Color {
        isDark ? Color(red: 0.92, green: 0.72, blue: 0.46) : Paper.ochre
    }
}

struct ReadingPaper: View {
    let theme: ReaderPreferences.Theme
    let textured: Bool

    static let grainOpacity = 0.045

    private static let grain: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128), format: format).image { renderer in
            for y in 0..<128 {
                for x in 0..<128 {
                    renderer.cgContext.setFillColor(gray: CGFloat.random(in: 0...1), alpha: 1)
                    renderer.cgContext.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
    }()

    var body: some View {
        theme.background.overlay {
            if textured {
                Image(uiImage: Self.grain).resizable(resizingMode: .tile).opacity(Self.grainOpacity).accessibilityHidden(true)
            }
        }.allowsHitTesting(false)
    }
}

struct ReaderAppearance: View {
    let page: ReflowPage?
    let block: Int
    let scale: CGFloat
    @State private var naming = false
    @State private var presetName = ""
    @Environment(\.verticalSizeClass) private var verticalSize
    @Binding var preferences: ReaderPreferences
    @Binding var cinematic: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var systemContrast
    private var theme: ReaderPreferences.Theme {
        preferences.autoAppearance ? (systemScheme == .dark ? .dark : .light) : preferences.theme
    }

    private var previewPage: ReflowPage {
        var sample = ReflowPage(index: 0, bounds: .zero)
        if let page {
            let body = page.blocks.dropFirst(block).filter { $0.role != .heading && $0.role != .figure }
            let start = body.firstIndex { $0.text.count >= 40 } ?? body.startIndex
            sample.blocks = Array(body[start...].prefix(3))
        }
        if sample.blocks.isEmpty {
            let text = "The afternoon light fell across the page. Outside, the trees stirred in the breeze."
            let line = SourceLine(page: 0, range: NSRange(location: 0, length: text.utf16.count), bounds: .zero,
                                  font: nil, size: 20, text: text)
            sample.blocks = [ReflowBlock(role: .paragraph, lines: [line])]
        }
        return sample
    }

    private var preview: some View {
        GeometryReader { proxy in
            let type = previewType
            let width = max(1, min(proxy.size.width - 2 * type.margin, type.points * 20))
            let size = CGSize(width: width, height: proxy.size.height - 12)
            let layout = BookLayout(page: previewPage, size: size, typography: type)
            PagedText(layout: layout, sheet: 0, ink: theme.textInk(preferences.contrast),
                      paper: theme.background, grainOpacity: preferences.texture ? ReadingPaper.grainOpacity : 0,
                      increaseContrast: systemContrast == .increased, highlight: nil,
                      highlightColor: .clear, focusTint: theme.accent, focusPosition: preferences.focusPosition,
                      focusBoldness: preferences.focusBoldness, focusBackgroundOpacity: preferences.focusBackgroundOpacity,
                      focusFontScale: preferences.focusFontScale, cinematic: cinematic)
                .frame(width: width, height: size.height).clipped()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: verticalSize == .compact ? 84 : 154)
        .background(ReadingPaper(theme: theme, textured: preferences.texture))
        .accessibilityElement(children: .ignore).accessibilityLabel("Reflow preview").accessibilityIdentifier("readingPreview")
    }

    private var previewType: Typography {
        var type = preferences.typography
        type.points *= scale
        return type
    }

    private var presets: some View {
        Menu {
            Button("Save current settings…") { presetName = ""; naming = true }
            ForEach(preferences.presets) { preset in
                Button(preset.name) { preferences.apply(preset) }
            }
            if !preferences.presets.isEmpty {
                Menu("Delete preset") {
                    ForEach(preferences.presets) { preset in
                        Button(preset.name, role: .destructive) { preferences.presets.removeAll { $0.id == preset.id } }
                    }
                }
            }
        } label: { Text("Presets") }
        .accessibilityIdentifier("presets")
    }

    private var comfort: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Font")
                Spacer()
                Picker("Font", selection: $preferences.typography.face) {
                    ForEach(Typography.Face.allCases, id: \.self) { face in
                        Text(face.rawValue).tag(face)
                    }
                }.pickerStyle(.menu).accessibilityIdentifier("readerFont")
            }
            Toggle("Paper texture", isOn: $preferences.texture).accessibilityIdentifier("texture")
            Text("Text contrast · \(Int((preferences.contrast * 100).rounded()))%")
            Slider(value: $preferences.contrast, in: 0.75...1.25, step: 0.05).accessibilityLabel("Text contrast")
            Text("Letter spacing · \(preferences.typography.letterSpacing, specifier: "%.1f") pt")
            Slider(value: $preferences.typography.letterSpacing, in: 0...2, step: 0.1).accessibilityLabel("Letter spacing")
            Text("Word spacing · \(preferences.typography.wordSpacing, specifier: "%.1f") pt")
            Slider(value: $preferences.typography.wordSpacing, in: 0...6, step: 0.5).accessibilityLabel("Word spacing")
            Text("Paragraph spacing · \(preferences.typography.paragraphSpacing, specifier: "%.2f") em")
            Slider(value: $preferences.typography.paragraphSpacing, in: 0.2...1.5, step: 0.05).accessibilityLabel("Paragraph spacing")
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                preview
                Divider()
                controls
            }
            .background(theme.background)
            .navigationTitle("Reading settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { presets }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .alert("Save preset", isPresented: $naming) {
                TextField("Preset name", text: $presetName)
                Button("Cancel", role: .cancel) {}
                Button("Save") { preferences.savePreset(named: presetName) }
                    .disabled(presetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } message: { Text("Using an existing name replaces that preset.") }
        }
        .foregroundStyle(theme.ink)
        .tint(theme.ink)
        .preferredColorScheme(preferences.autoAppearance ? nil : theme.scheme)
        .presentationDetents([.large])
    }

    private var controls: some View {
        ScrollView {
                VStack(spacing: 22) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 8) {
                        ForEach(ReaderPreferences.Theme.allCases, id: \.self) { choice in
                            Button {
                                preferences.autoAppearance = false
                                preferences.theme = choice
                            } label: {
                                VStack(spacing: 6) {
                                    Text("Aa").font(.system(.title, design: .serif))
                                    Text(choice.name).font(.caption.weight(.medium))
                                }
                                .frame(maxWidth: .infinity, minHeight: 60)
                                .foregroundStyle(choice.ink)
                                .background(choice.background, in: RoundedRectangle(cornerRadius: 14))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 14)
                                        .stroke(choice == theme ? theme.accent : theme.ink.opacity(0.25),
                                                lineWidth: choice == theme ? 2 : 1)
                                }
                            }
                            .accessibilityLabel(choice.name)
                            .accessibilityAddTraits(choice == theme ? .isSelected : [])
                        }
                    }
                    Picker("Layout", selection: $preferences.scrolling) {
                        Text("Paged").tag(false)
                        Text("Scroll").tag(true)
                    }.pickerStyle(.segmented)
                    HStack {
                        Text("Text size")
                        Spacer()
                        Button { preferences.typography.points -= 2 } label: {
                            Image(systemName: "minus").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Decrease text size").accessibilityIdentifier("smaller")
                        .disabled(preferences.typography.points <= 14)
                        Text("\(Int(preferences.typography.points)) pt").monospacedDigit()
                        Button { preferences.typography.points += 2 } label: {
                            Image(systemName: "plus").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Increase text size").accessibilityIdentifier("larger")
                        .disabled(preferences.typography.points >= 34)
                    }
                    Toggle(isOn: $cinematic) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Cinematic reading")
                            Text("Experimental · Dim other paragraphs for this session.")
                                .font(.caption).foregroundStyle(theme.ink.opacity(0.75))
                        }
                    }.accessibilityIdentifier("cinematic")
                    comfort
                    VStack(alignment: .leading) {
                        Text("Line spacing · \(preferences.typography.spacing, specifier: "%.2f")×")
                        Slider(value: $preferences.typography.spacing, in: 1.2...1.8, step: 0.05)
                            .accessibilityLabel("Line spacing")
                    }
                    VStack(alignment: .leading) {
                        Text("Margins · \(Int(preferences.typography.margin)) pt")
                        Slider(value: $preferences.typography.margin, in: 12...44, step: 4)
                            .accessibilityLabel("Margins")
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Paragraph focus").font(.headline)
                        VStack(alignment: .leading) {
                            Text("Position · \(Int((preferences.focusPosition * 100).rounded()))% from top")
                            Slider(value: $preferences.focusPosition, in: ReaderPreferences.focusPositionRange, step: 0.01)
                                .accessibilityLabel("Focus position")
                                .accessibilityIdentifier("focusPosition")
                        }
                        VStack(alignment: .leading) {
                            Text("Boldness · \(Int((preferences.focusBoldness * 100).rounded()))%")
                            Slider(value: $preferences.focusBoldness, in: ReaderPreferences.focusBoldnessRange, step: 0.1)
                                .accessibilityLabel("Focus boldness")
                                .accessibilityIdentifier("focusBoldness")
                        }
                        VStack(alignment: .leading) {
                            Text("Font size · \(Int((preferences.focusFontScale * 100).rounded()))%")
                            Slider(value: $preferences.focusFontScale, in: ReaderPreferences.focusFontScaleRange, step: 0.01)
                                .accessibilityLabel("Focus font size")
                                .accessibilityIdentifier("focusFontScale")
                        }
                        VStack(alignment: .leading) {
                            Text("Background · \(Int((preferences.focusBackgroundOpacity * 100).rounded()))%")
                            Slider(value: $preferences.focusBackgroundOpacity,
                                   in: ReaderPreferences.focusBackgroundOpacityRange, step: 0.01)
                                .accessibilityLabel("Focus background intensity")
                                .accessibilityIdentifier("focusBackgroundOpacity")
                        }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Match system appearance", isOn: $preferences.autoAppearance)
                            .accessibilityIdentifier("autoAppearance")
                        Toggle("Resume context tint", isOn: $preferences.contextTint)
                            .accessibilityIdentifier("contextTintOption")
                        Toggle("Left-edge brightness", isOn: $preferences.edgeBrightness)
                            .accessibilityIdentifier("edgeBrightness")
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Reading Focus").font(.headline)
                        Text("For fewer interruptions, turn on a Focus in Settings or Shortcuts while reading. Deep Folio stays offline and never changes Focus automatically.")
                            .font(.footnote).foregroundStyle(theme.ink.opacity(0.75))
                            .accessibilityIdentifier("readingFocusGuidance")
                    }
                }
                .padding(24)
        }
    }
}
