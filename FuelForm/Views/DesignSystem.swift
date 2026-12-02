import SwiftUI

// FuelForm design tokens. Dark-first: near-black surfaces with a single
// electric-lime accent. Light mode keeps the same accent on white.
public extension Color {
    static let ffAccent = Color(red: 0.639, green: 0.902, blue: 0.212)        // #A3E635
    static let ffBackground = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.043, green: 0.043, blue: 0.047, alpha: 1)        // #0B0B0C
            : UIColor(red: 0.976, green: 0.976, blue: 0.969, alpha: 1)
    })
    static let ffSurface = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.086, green: 0.086, blue: 0.094, alpha: 1)
            : UIColor.white
    })
    static let ffSurfaceRaised = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.125, green: 0.125, blue: 0.133, alpha: 1)
            : UIColor(red: 0.937, green: 0.937, blue: 0.929, alpha: 1)
    })
    static let ffTextPrimary = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor.white : UIColor.black
    })
    static let ffTextSecondary = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.62, green: 0.62, blue: 0.64, alpha: 1)
            : UIColor(red: 0.38, green: 0.38, blue: 0.40, alpha: 1)
    })
    static let ffProtein = Color(red: 0.639, green: 0.902, blue: 0.212)       // lime
    static let ffCarbs = Color(red: 0.984, green: 0.749, blue: 0.141)         // amber
    static let ffFat = Color(red: 0.376, green: 0.647, blue: 0.980)           // blue
    static let ffWarning = Color(red: 0.949, green: 0.435, blue: 0.302)
}

public struct FFCard<Content: View>: View {
    @ViewBuilder public var content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        content
            .padding(16)
            .background(Color.ffSurface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

public struct FFPrimaryButton: View {
    public let title: String
    public let action: () -> Void
    public init(title: String, action: @escaping () -> Void) {
        self.title = title; self.action = action
    }
    public var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.black)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Color.ffAccent)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

public enum Haptics {
    public static func tap() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
    }
    public static func success() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }
}

/// Big ring showing progress toward a goal, with a bold number in the middle.
public struct MacroRing: View {
    public let fraction: Double      // 0...1 (clamped for display)
    public let color: Color
    public let size: CGFloat
    public let lineWidth: CGFloat
    public init(fraction: Double, color: Color, size: CGFloat = 76, lineWidth: CGFloat = 8) {
        self.fraction = fraction; self.color = color; self.size = size; self.lineWidth = lineWidth
    }
    public var body: some View {
        ZStack {
            Circle()
                .stroke(Color.ffSurfaceRaised, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.02, min(1, fraction)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.6), value: fraction)
        }
        .frame(width: size, height: size)
    }
}

public extension View {
    func ffScreen() -> some View {
        self
            .background(Color.ffBackground.ignoresSafeArea())
            .foregroundStyle(Color.ffTextPrimary)
    }
}

public extension Double {
    var ffRounded: String { String(format: "%.0f", rounded()) }
    var ffOneDecimal: String { String(format: "%.1f", self) }
}
