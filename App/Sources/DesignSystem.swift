import SwiftUI
import UIKit

// MARK: - Color helpers

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: alpha
        )
    }
}

// MARK: - Tokens

/// Values measured off the reference screenshots (390 x 844 pt frame).
enum AM {
    // Palette — Apple Music dark.
    static let red = Color(hex: 0xFA2D48)
    static let redDeep = Color(hex: 0xE01B3C)
    static let bg = Color(hex: 0x000000)
    static let elevated = Color(hex: 0x1C1C1E)
    static let card = Color(hex: 0x2C2C2E)
    static let rowFill = Color(white: 1.0, opacity: 0.06)
    static let rowStroke = Color(white: 1.0, opacity: 0.08)
    static let secondary = Color(white: 0.63)
    static let tertiary = Color(white: 0.42)
    static let quaternary = Color(white: 0.26)
    static let hairline = Color(white: 1.0, opacity: 0.09)

    // Metrics.
    static let gutter: CGFloat = 16
    static let rowHeight: CGFloat = 44
    static let artworkRadius: CGFloat = 6
    static let cardRadius: CGFloat = 12
    static let sheetRadius: CGFloat = 22
    static let miniHeight: CGFloat = 56
    static let tabHeight: CGFloat = 62
    static let miniArt: CGFloat = 40
    static let largeTitleSize: CGFloat = 34
}

enum Typo {
    static let largeTitle = Font.system(size: 34, weight: .bold)
    static let screenTitle = Font.system(size: 30, weight: .bold)
    static let title = Font.system(size: 22, weight: .bold)
    static let section = Font.system(size: 20, weight: .bold)
    static let headline = Font.system(size: 17, weight: .semibold)
    static let body = Font.system(size: 17, weight: .regular)
    static let rowTitle = Font.system(size: 16, weight: .regular)
    static let subheadline = Font.system(size: 15, weight: .regular)
    static let caption = Font.system(size: 13, weight: .regular)
    static let micro = Font.system(size: 11, weight: .medium)
    static let time = Font.system(size: 12, weight: .medium).monospacedDigit()
    static let tabLabel = Font.system(size: 10, weight: .medium)
}

// MARK: - Motion

/// One source of truth for timing. Everything is interruptible: springs are
/// re-targeted from the presentation value, never from the model value.
enum Motion {
    /// The player morph. Matches the reference expansion feel (0.48 / 0.82).
    static let morph = Animation.spring(response: 0.48, dampingFraction: 0.82, blendDuration: 0.30)
    /// Dragging a sheet / player with the finger attached.
    static let tracking = Animation.interactiveSpring(response: 0.34, dampingFraction: 0.86, blendDuration: 0.15)
    /// Small UI state, no overshoot.
    static let press = Animation.spring(response: 0.24, dampingFraction: 1.0)
    static let snappy = Animation.snappy(duration: 0.32, extraBounce: 0.04)
    static let smooth = Animation.smooth(duration: 0.42)
    static let bouncy = Animation.bouncy(duration: 0.44, extraBounce: 0.14)
    static let soft = Animation.spring(response: 0.5, dampingFraction: 0.92)
    /// Staggered list choreography.
    static let staggerStep: Double = 0.035
    /// Cross-dissolve for artwork-driven colour.
    static let paletteFade: Double = 1.2
}

// MARK: - Haptics

enum Haptics {
    private static var light = UIImpactFeedbackGenerator(style: .light)
    private static var medium = UIImpactFeedbackGenerator(style: .medium)
    private static var soft = UIImpactFeedbackGenerator(style: .soft)
    private static let selection = UISelectionFeedbackGenerator()
    private static let notifier = UINotificationFeedbackGenerator()

    static func prepare() {
        light.prepare()
        medium.prepare()
        soft.prepare()
    }

    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light, intensity: CGFloat = 1.0) {
        switch style {
        case .light: light.impactOccurred(intensity: intensity)
        case .medium: medium.impactOccurred(intensity: intensity)
        case .soft: soft.impactOccurred(intensity: intensity)
        case .heavy: UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: intensity)
        case .rigid: UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: intensity)
        @unknown default: light.impactOccurred(intensity: intensity)
        }
    }

    static func tick() {
        selection.selectionChanged()
    }

    static func success() {
        notifier.notificationOccurred(.success)
    }
}

// MARK: - Press physics

struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.88
    var haptic: UIImpactFeedbackGenerator.FeedbackStyle? = .light
    var intensity: CGFloat = 0.85

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(Motion.press, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed, let style = haptic {
                    Haptics.impact(style, intensity: intensity)
                }
            }
    }
}

extension ButtonStyle where Self == PressableStyle {
    /// Standard transport / icon press: 0.88 down, light impact, spring back.
    static var tactile: PressableStyle { PressableStyle() }
    /// Softer for large surfaces (album cards).
    static var cardPress: PressableStyle { PressableStyle(scale: 0.96, haptic: nil) }
}

// MARK: - Glass

struct GlassCapsule: ViewModifier {
    var opacity: Double = 0.06
    var stroke: Double = 0.10

    func body(content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: Capsule(style: .continuous))
            .background(Color.white.opacity(opacity), in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(stroke), lineWidth: 0.5))
    }
}

struct GlassRounded: ViewModifier {
    var radius: CGFloat = 16
    var opacity: Double = 0.06
    var stroke: Double = 0.09

    func body(content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .background(Color.white.opacity(opacity), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(stroke), lineWidth: 0.5)
            )
    }
}

extension View {
    func glassCapsule(opacity: Double = 0.06) -> some View {
        modifier(GlassCapsule(opacity: opacity))
    }

    func glassCard(radius: CGFloat = 16, opacity: Double = 0.06) -> some View {
        modifier(GlassRounded(radius: radius, opacity: opacity))
    }

    /// Squircle everywhere — the Apple continuous corner.
    func squircle(_ radius: CGFloat) -> some View {
        clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    func hairlineTop() -> some View {
        overlay(alignment: .top) {
            Rectangle().fill(AM.hairline).frame(height: 0.5)
        }
    }

    @ViewBuilder
    func hidden(_ condition: Bool) -> some View {
        if condition { self.hidden() } else { self }
    }
}
