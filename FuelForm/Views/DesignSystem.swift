import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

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

public extension Font {
    /// FuelForm type tokens (A29). All app text goes through this
    /// helper and lands on a Dynamic Type text style, so text scales
    /// with the user's preferred content size instead of sitting at a
    /// fixed point size. Mapping from the old fixed sizes:
    /// 13 → footnote, 14/15 → subheadline, 16 → callout,
    /// 17 → body (17 semibold → headline), 20 → title3,
    /// 22 → title2, 28 → title. Large numeric readouts (the hero
    /// deficit number, the rest timer, the water amount) keep their
    /// display sizes through @ScaledMetric relative to a text style
    /// at the call site, which scales the same way.
    static func ff(_ style: Font.TextStyle, weight: Font.Weight? = nil) -> Font {
        let base = Font.system(style)
        guard let weight else { return base }
        return base.weight(weight)
    }
}

/// Spacing tokens on the 8 pt grid (A29). Stack spacings and
/// paddings use these values (with 2/4 as the sub-grid steps for
/// tight text pairings) instead of ad-hoc numbers.
public enum FFSpacing {
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
    public static let xl: CGFloat = 20
    public static let xxl: CGFloat = 24
    public static let xxxl: CGFloat = 32
}

public struct FFCard<Content: View>: View {
    @ViewBuilder public var content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        content
            .padding(FFSpacing.lg)
            .background(Color.ffSurface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// The visible label every screen carrying WHOOP-derived numbers
/// must show while the WHOOP source is the mock server: demo data
/// must never pass as the user's own numbers. Shown only when
/// WhoopConfig.dataSource == .mock; in App Store builds the source
/// is always Live, so the banner never appears there.
public struct SampleDataBanner: View {
    public init() {}
    public var body: some View {
        FFCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "testtube.2")
                    .foregroundStyle(Color.ffWarning)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Sample WHOOP data").font(.ff(.headline))
                    Text("WHOOP is set to the demo source, so the recovery, sleep, strain, and burn figures on this screen can be a fictional user's demo data, not yours. Switch to Live WHOOP in Profile (Developer) to use your real account.")
                        .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Sample WHOOP data. Figures on this screen may be demo data, not yours.")
    }
}

/// Brief floating confirmation/error pill shown above the tab bar
/// whenever the user saves, deletes, unlocks Pro, or syncs a source.
public struct FFToastOverlay: View {
    public let toast: AppState.ToastMessage?

    public init(toast: AppState.ToastMessage?) {
        self.toast = toast
    }

    public var body: some View {
        VStack {
            Spacer()
            if let toast {
                HStack(spacing: 8) {
                    Image(systemName: toast.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(toast.isError ? Color.ffWarning : Color.ffAccent)
                        .accessibilityHidden(true)
                    Text(toast.text)
                        .font(.ff(.subheadline, weight: .semibold))
                        .foregroundStyle(Color.ffTextPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.ffSurfaceRaised)
                .overlay(
                    Capsule()
                        .strokeBorder(toast.isError ? Color.ffWarning.opacity(0.5) : Color.ffAccent.opacity(0.4), lineWidth: 1)
                )
                .clipShape(Capsule())
                .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
                .padding(.horizontal, 20)
                .padding(.bottom, 64)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("ff.toast")
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: toast?.id)
        .allowsHitTesting(false)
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
                .font(.ff(.headline))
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

/// Layout chrome shared by Today, Workouts, and History.
/// iPhone SE is 375×667: after the status bar, navigation bar,
/// 49 pt tab bar, and this add-button band, the scroll viewport
/// is short enough that Eaten / Remaining and the last History
/// rows sit at the fold. These constants keep the + button and
/// the tab bar from covering those values.
enum FFChrome {
    /// 56 pt + button, 8 pt gap above it, 16 pt pad below it.
    static let addButtonBandMinHeight: CGFloat = 80
    /// Extra scroll inset so the last Today card and the last
    /// Workouts / History row can sit fully above the band.
    static let scrollBottomClearance: CGFloat = 28
    /// iPhone SE logical size the clearance math is written for.
    static let compactPhoneWidth: CGFloat = 375
    static let compactPhoneHeight: CGFloat = 667

    /// Opaque tab-bar fill. The system default is translucent, so
    /// calorie figures that rest against the bar wash out.
    static func applyOpaqueTabBarAppearance() {
        #if canImport(UIKit) && os(iOS)
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.043, green: 0.043, blue: 0.047, alpha: 1)
                : UIColor(red: 0.976, green: 0.976, blue: 0.969, alpha: 1)
        }
        appearance.shadowColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 1, alpha: 0.12)
                : UIColor(white: 0, alpha: 0.12)
        }
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
        UITabBar.appearance().isTranslucent = false
        #endif
    }
}

/// The fixed band under a tab's scrolling content that carries
/// its add (+) button (audit fix, build 31). The button first
/// floated as an overlay, then in a safe-area inset; in this
/// app's TabView neither displaced the scrolling content — the
/// build 31 proof stills on Food and Workouts came out
/// byte-identical to build 30's, the button still covering the
/// Breakfast row's calories and the Insights rows. As a plain
/// band in the layout flow below the scroll view, no content
/// can ever be under the button, and the band ends above the
/// tab bar, so the last row always scrolls fully clear of both.
/// The band is tall enough for the 56 pt button plus its pad,
/// and its fill is opaque so a value resting at the fold on
/// iPhone SE cannot show through the button or the tab bar.
struct FFAddButtonBand<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack {
            Spacer()
            content
        }
        .padding(.top, FFSpacing.sm)
        .frame(minHeight: FFChrome.addButtonBandMinHeight, alignment: .bottom)
        .frame(maxWidth: .infinity)
        .background(Color.ffBackground)
    }
}

public extension View {
    func ffScreen() -> some View {
        self
            .background(Color.ffBackground.ignoresSafeArea())
            .foregroundStyle(Color.ffTextPrimary)
    }

    /// Bottom inset for a tab scroll view so the last row can
    /// travel fully clear of `FFAddButtonBand` on iPhone SE.
    func ffTabScrollClearance() -> some View {
        self
            .contentMargins(.bottom, FFChrome.scrollBottomClearance, for: .scrollContent)
    }

    /// Solid tab bar so numbers never wash out through the bar.
    func ffOpaqueTabBar() -> some View {
        self
            .toolbarBackground(Color.ffBackground, for: .tabBar)
            .toolbarBackground(.visible, for: .tabBar)
            .onAppear { FFChrome.applyOpaqueTabBarAppearance() }
    }

    /// Decimal pads have no Done key. Without this, Continue and
    /// Add can sit under the keyboard with no way forward.
    func ffKeyboardDone() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    #if canImport(UIKit)
                    UIApplication.shared.sendAction(
                        #selector(UIResponder.resignFirstResponder),
                        to: nil, from: nil, for: nil)
                    #endif
                }
                .font(.ff(.headline))
            }
        }
    }
}

public extension Double {
    var ffRounded: String { String(format: "%.0f", rounded()) }
    var ffOneDecimal: String { String(format: "%.1f", self) }
}

extension String {
    /// A typed number, accepting a comma decimal separator as many
    /// locales' keyboards type one ("72,5"). Nil when empty or not
    /// a number.
    var ffNumber: Double? {
        let t = trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !t.isEmpty else { return nil }
        return Double(t)
    }
}

// MARK: - Log day

/// The day new food is logged to. The Food tab sets it to the day
/// it is showing, so moving back to yesterday and adding a food
/// files it on yesterday. Unset everywhere else, which means now.
private struct FFLogDayKey: EnvironmentKey {
    static let defaultValue: Date? = nil
}

extension EnvironmentValues {
    var ffLogDay: Date? {
        get { self[FFLogDayKey.self] }
        set { self[FFLogDayKey.self] = newValue }
    }
}

/// The timestamp for a new log: now when the log day is unset or
/// today; otherwise the chosen day at the current time of day.
func ffLogTimestamp(_ logDay: Date?) -> Date {
    let cal = Calendar.current
    let now = Date()
    guard let logDay, !cal.isDate(logDay, inSameDayAs: now) else { return now }
    let t = cal.dateComponents([.hour, .minute, .second], from: now)
    return cal.date(bySettingHour: t.hour ?? 12, minute: t.minute ?? 0,
                    second: t.second ?? 0, of: logDay) ?? logDay
}

extension Double {
    /// Up to two decimals with trailing zeros dropped: "60", "62.5".
    var ffTrimmed: String {
        var t = String(format: "%.2f", self)
        while t.hasSuffix("0") { t.removeLast() }
        if t.hasSuffix(".") { t.removeLast() }
        return t
    }
}
