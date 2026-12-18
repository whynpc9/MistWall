import AppKit
import KubaiIcons
import SwiftUI

/// Single source of truth for the control panel palette and its shared surfaces.
enum Theme {
    /// Dusk indigo: selection, live playback and every "this is active" affordance.
    static let accent = appearanceAware(
        light: NSColor(srgbRed: 0.329, green: 0.353, blue: 0.816, alpha: 1),
        dark: NSColor(srgbRed: 0.576, green: 0.600, blue: 0.973, alpha: 1)
    )
    /// The accent becomes pale indigo in Dark Mode. Invert the label on solid fills.
    static let onAccent = appearanceAware(light: .white, dark: .black)
    static let caution = appearanceAware(
        light: NSColor(srgbRed: 0.722, green: 0.471, blue: 0.067, alpha: 1),
        dark: NSColor(srgbRed: 0.937, green: 0.729, blue: 0.333, alpha: 1)
    )
    static let alert = appearanceAware(
        light: NSColor(srgbRed: 0.800, green: 0.325, blue: 0.180, alpha: 1),
        dark: NSColor(srgbRed: 0.976, green: 0.541, blue: 0.396, alpha: 1)
    )

    /// The artwork overlay is dark in both appearances, so its accents are fixed.
    enum OnMedia {
        static let accent = Color(red: 0.706, green: 0.725, blue: 1.0)
        static let caution = Color(red: 1.0, green: 0.812, blue: 0.439)
        static let alert = Color(red: 1.0, green: 0.608, blue: 0.459)
    }

    static let supportingText = Color.primary.opacity(0.8)
    static let cardFill = Color.primary.opacity(0.045)
    static let cardStroke = Color.primary.opacity(0.07)
    static let cardRadius: CGFloat = 12

    private static func appearanceAware(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
}

/// The panel's chrome icons, from the Kubai line set. Only the line style is used: it is drawn
/// natively, so none of the package's JavaScriptCore motion path is ever loaded.
/// Menus and their labels keep SF Symbols, the only content AppKit menus render.
struct PanelIcon: View {
    @Environment(\.isEnabled) private var isEnabled
    let name: KubaiLineName
    var size: CGFloat = 16
    var color: Color = .primary
    /// Replays the icon's motion whenever the state it stands for turns on.
    var isActive: Bool?

    var body: some View {
        KubaiLineIcon(name, isActive: isActive, size: size,
                      strokeWidth: size <= 14 ? 1.7 : 1.9, color: color)
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// `Label`-shaped pairing of a Kubai icon and its title, for buttons outside menus.
struct PanelLabel: View {
    let title: String
    let icon: KubaiLineName
    var size: CGFloat = 15
    var color: Color = .primary
    var isActive: Bool?

    var body: some View {
        HStack(spacing: 5) {
            PanelIcon(name: icon, size: size, color: color, isActive: isActive)
            Text(title)
        }
    }
}

/// Indent that lines a row's detail text up with its title, past the leading icon.
let panelRowLabelIndent: CGFloat = 27

/// Inspector row: an icon, a label, an optional detail line, and its control pinned trailing.
/// Same rhythm as the sidebar's display rows and the settings popover's switch rows, so the
/// three regions of the panel read as one language.
struct PanelRow<Trailing: View>: View {
    let icon: KubaiLineName
    let title: String
    var detail: String?
    var detailColor: Color = Theme.supportingText
    /// Replaces the detail line with a determinate bar while a background job runs.
    var progress: Double?
    var iconColor: Color = .secondary
    var iconActive: Bool?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        // The detail line runs the full width under the row rather than sharing the label
        // column, so it stays on one line instead of wrapping beside the controls.
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 9) {
                PanelIcon(name: icon, size: 16, color: iconColor, isActive: iconActive)
                    .frame(width: 18, height: 18)
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer(minLength: 10)
                trailing
            }
            .frame(minHeight: 22)
            if let progress {
                ProgressView(value: progress).progressViewStyle(.linear).controlSize(.small)
                    .padding(.leading, panelRowLabelIndent)
            } else if let detail {
                Text(detail)
                    .font(.system(size: 11)).foregroundStyle(detailColor)
                    .lineSpacing(3)
                    .monospacedDigit().lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, panelRowLabelIndent)
            }
        }
    }
}

/// Grouped container shared by the detail pane blocks and the settings popover.
struct Card<Content: View>: View {
    var inset: CGFloat = 14
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.cardFill, in: .rect(cornerRadius: Theme.cardRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).strokeBorder(Theme.cardStroke))
    }
}

/// Small caption that titles a card or a settings group.
struct GroupCaption: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.primary)
            .padding(.leading, 3)
    }
}

/// Toggle row with the switch pinned to the trailing edge so every switch in a group lines up.
struct SwitchRow<Label: View>: View {
    let isOn: Binding<Bool>
    @ViewBuilder var label: Label

    var body: some View {
        Toggle(isOn: isOn) {
            label
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }
}
