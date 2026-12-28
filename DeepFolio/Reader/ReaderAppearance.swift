import SwiftUI

extension ReaderPreferences.Theme {
    var name: String {
        switch self {
        case .sepia: "Sepia"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var background: Color {
        switch self {
        case .sepia: Paper.background
        case .light: .white
        case .dark: Color(red: 0.085, green: 0.10, blue: 0.105)
        }
    }

    var ink: Color {
        switch self {
        case .sepia: Paper.ink
        case .light: Color(white: 0.11)
        case .dark: Color(red: 0.87, green: 0.85, blue: 0.79)
        }
    }

    var accent: Color {
        self == .dark ? Color(red: 0.92, green: 0.72, blue: 0.46) : Paper.ochre
    }
}

struct ReaderAppearance: View {
    @Binding var preferences: ReaderPreferences
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var systemScheme
    private var theme: ReaderPreferences.Theme {
        preferences.autoAppearance ? (systemScheme == .dark ? .dark : .light) : preferences.theme
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    HStack(spacing: 12) {
                        ForEach(ReaderPreferences.Theme.allCases, id: \.self) { choice in
                            Button {
                                preferences.theme = choice
                            } label: {
                                VStack(spacing: 6) {
                                    Text("Aa").font(.system(.title, design: .serif))
                                    Text(choice.name).font(.caption.weight(.medium))
                                }
                                .frame(maxWidth: .infinity, minHeight: 84)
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
            .background(theme.background)
            .navigationTitle("Reading settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .foregroundStyle(theme.ink)
        .tint(theme.ink)
        .preferredColorScheme(preferences.autoAppearance ? nil : (theme == .dark ? ColorScheme.dark : ColorScheme.light))
        .presentationDetents([.large])
    }
}
