import SwiftUI
import LocalAuthentication

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
}

extension Color {
    init(_ light: UInt32, _ dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark, alpha: darkAlpha) : UIColor(hex: light, alpha: lightAlpha) })
    }
}

enum Theme {
    static let ink = Color(0x15181A, 0xF7F6F4)
    static let dim = Color(0x535D62, 0xC8D0DB)
    static let card = Color(0xFFFFFF, 0xFFFFFF, lightAlpha: 0.94, darkAlpha: 0.07)
    static let fill = Color(0xF1F3F3, 0xFFFFFF, darkAlpha: 0.09)
    static let line = Color(0xE4E8E8, 0xFFFFFF, darkAlpha: 0.13)
    static let pill = Color(0x111416, 0xFFFFFF)
    static let pillText = Color(0xFFFFFF, 0x15181A)
    static let photo = Color(0x4C93D8, 0x79B5EE)
    static let video = Color(0xEFB443, 0xF5C568)
    static let file = Color(0x3F9A72, 0x6CC79D)
    static let danger = Color(0xC93325, 0xFF9D8F)
}

/// The calm sky behind every screen: morning in light mode, deep navy at night.
struct Sky: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                if scheme == .dark {
                    LinearGradient(colors: [Color(uiColor: UIColor(hex: 0x0A1220)), Color(uiColor: UIColor(hex: 0x101B2F)), Color(uiColor: UIColor(hex: 0x142238))], startPoint: .top, endPoint: .bottom)
                    glow(0xF0A56B, 0.24, w * 0.95, h * 0.03, w * 0.8)
                    glow(0x245080, 0.34, 0, h, w)
                } else {
                    LinearGradient(colors: [Color(uiColor: UIColor(hex: 0xFBF3EA)), Color(uiColor: UIColor(hex: 0xF3F5F4))], startPoint: .top, endPoint: .bottom)
                    glow(0xFFDDB8, 1, w * 0.7, 0, w * 0.95)
                    glow(0xCFE8FB, 1, 0, h * 0.38, w * 0.9)
                    glow(0xD5F1DD, 1, w, h * 0.54, w * 0.9)
                }
            }
        }
        .ignoresSafeArea()
        .environment(\.layoutDirection, .leftToRight)
    }
    private func glow(_ c: UInt32, _ a: CGFloat, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> some View {
        RadialGradient(colors: [Color(uiColor: UIColor(hex: c, alpha: a)), Color(uiColor: UIColor(hex: c, alpha: 0))], center: .center, startRadius: 0, endRadius: r)
            .frame(width: r * 2, height: r * 2).position(x: x, y: y)
    }
}

struct GlassEdge: View {
    var radius: CGFloat = 24
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(LinearGradient(colors: scheme == .dark ? [.white.opacity(0.6), .white.opacity(0.1), .white.opacity(0.07), Color(uiColor: UIColor(hex: 0xFFE3CF, alpha: 0.4))] : [.white, .white.opacity(0.5)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            .allowsHitTesting(false)
    }
}

extension View {
    func card(_ padding: CGFloat = 16, radius: CGFloat = 24) -> some View {
        self.padding(padding)
            .background { RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.card).shadow(color: Color(0x2B4A5A, 0x000000, lightAlpha: 0.1, darkAlpha: 0), radius: 12, y: 6) }
            .overlay { GlassEdge(radius: radius) }
    }
    func sheetStyle(_ detents: Set<PresentationDetent> = [.medium, .large]) -> some View {
        self.presentationDetents(detents).presentationCornerRadius(30).presentationDragIndicator(.visible)
            .presentationBackground { Sky() }
            .environment(\.layoutDirection, .rightToLeft).environment(\.locale, Fmt.locale)
    }
}

/// The floating bars: glass, but solid enough to read over any photo.
struct BarFill: View {
    var radius: CGFloat = 30
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.ultraThinMaterial)
            .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color(0xFFFFFF, 0x101B2F, lightAlpha: 0.8, darkAlpha: 0.72)) }
            .overlay { GlassEdge(radius: radius) }.shadow(color: .black.opacity(0.14), radius: 16, y: 8)
    }
}

struct MainButton: ButtonStyle {
    @EnvironmentObject private var prefs: Prefs
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.body.weight(.semibold)).frame(maxWidth: .infinity).frame(height: 52)
            .foregroundStyle(enabled ? Color.white : Theme.dim)
            .background(enabled ? prefs.accentColor : Theme.line, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .scaleEffect(c.isPressed ? 0.98 : 1)
    }
}

struct SoftButton: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.body.weight(.semibold)).frame(maxWidth: .infinity).frame(height: 50)
            .background(Theme.fill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay { GlassEdge(radius: 18) }.contentShape(Rectangle()).scaleEffect(c.isPressed ? 0.98 : 1)
    }
}

struct IconButton: View {
    let icon: String, label: String
    var active = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 18, weight: .medium)).frame(width: 46, height: 46)
                .foregroundStyle(active ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.ink))
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).overlay { GlassEdge(radius: 16) }
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }
}

/// Dark glass control used over photos and video.
struct GlassIcon: View {
    let icon: String, label: String
    var color = Color.white
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 19, weight: .medium)).frame(width: 50, height: 50).foregroundStyle(color)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous)).overlay { GlassEdge(radius: 18) }
                .environment(\.colorScheme, .dark)
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }
}

struct Segments<T: Hashable>: View {
    let items: [(T, String)]
    @Binding var value: T
    @Namespace private var ns
    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.0) { item in
                Button { value = item.0 } label: {
                    Text(item.1).font(.system(size: 14, weight: value == item.0 ? .semibold : .regular)).lineLimit(1)
                        .frame(maxWidth: .infinity).frame(height: 42)
                        .foregroundStyle(value == item.0 ? Theme.pillText : Theme.dim)
                        .background { if value == item.0 { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.pill).matchedGeometryEffect(id: "pill", in: ns) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(value == item.0 ? .isSelected : [])
            }
        }
        .padding(3).background(Theme.fill, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .animation(.snappy(duration: 0.2), value: value)
    }
}

struct PageHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 8) { Text(title).font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader); Spacer(); trailing }.frame(minHeight: 46)
    }
}

struct LockBadge: View {
    var size: CGFloat = 50
    var body: some View {
        Image(systemName: "lock.fill").font(.system(size: size * 0.4)).frame(width: size, height: size)
            .foregroundStyle(Color(0xFFFFFF, 0x14233B)).background(Color(0x14233B, 0xFFFFFF), in: RoundedRectangle(cornerRadius: size * 0.33, style: .continuous))
    }
}

struct Ring: View {
    let parts: [(Double, Color)]
    var width: CGFloat = 10
    var body: some View {
        ZStack {
            Circle().stroke(Theme.line, lineWidth: width * 0.35)
            ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                let start = parts.prefix(i).reduce(0) { $0 + $1.0 }
                Circle().trim(from: start, to: min(1, start + p.0)).stroke(p.1, style: StrokeStyle(lineWidth: width, lineCap: .round)).rotationEffect(.degrees(-90))
            }
        }
        .padding(width / 2).environment(\.layoutDirection, .leftToRight)
    }
}

struct EmptyNote: View {
    let icon: String, text: String
    var body: some View {
        VStack(spacing: 12) { Image(systemName: icon).font(.system(size: 34)); Text(text).multilineTextAlignment(.center) }
            .foregroundStyle(Theme.dim).frame(maxWidth: .infinity).padding(.vertical, 50).padding(.horizontal, 24)
    }
}

@MainActor final class ToastCenter: ObservableObject {
    struct Item: Identifiable { let id = UUID(); let text: String; let undo: (() -> Void)? }
    @Published var item: Item?
    func show(_ text: String, undo: (() -> Void)? = nil) {
        let new = Item(text: text, undo: undo); withAnimation(.snappy) { item = new }; AccessibilityNotification.Announcement(text).post()
        Task { try? await Task.sleep(for: .seconds(undo == nil ? 3 : 5)); if item?.id == new.id { withAnimation { item = nil } } }
    }
}

struct ToastView: View {
    @EnvironmentObject private var center: ToastCenter
    var body: some View {
        if let t = center.item {
            HStack {
                Text(t.text).font(.subheadline); Spacer()
                if let undo = t.undo { Button("تراجع") { undo(); center.item = nil }.font(.subheadline.bold()).frame(minHeight: 44) }
            }
            .padding(.horizontal, 18).frame(minHeight: 52).foregroundStyle(Theme.pillText)
            .background(Theme.pill, in: RoundedRectangle(cornerRadius: 18, style: .continuous)).tint(Theme.pillText)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

enum Fmt {
    static let locale = Locale(identifier: "ar_SA@calendar=gregorian;numbers=latn")
    static let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.locale = locale; c.firstWeekday = 1; return c }()
    private static func make(_ f: String) -> DateFormatter { let d = DateFormatter(); d.locale = locale; d.calendar = calendar; d.dateFormat = f; return d }
    private static let dayF = make("d MMMM"), monthF = make("MMMM yyyy"), longF = make("EEEE، d MMMM"), clockF = make("h:mm")
    static func day(_ d: Date) -> String { dayF.string(from: d) }
    static func month(_ d: Date) -> String { monthF.string(from: d) }
    static func long(_ d: Date) -> String { longF.string(from: d) }
    private static let yearF = make("d MMMM yyyy")
    static func full(_ d: Date) -> String { yearF.string(from: d) }
    static let hijri: Calendar = { var c = Calendar(identifier: .islamicUmmAlQura); c.locale = Locale(identifier: "ar_SA@calendar=islamic-umalqura;numbers=latn"); c.firstWeekday = 1; return c }()
    private static let hijriMonthF: DateFormatter = { let d = DateFormatter(); d.locale = hijri.locale; d.calendar = hijri; d.dateFormat = "MMMM yyyy"; return d }()
    static func month(_ d: Date, hijri h: Bool) -> String { h ? hijriMonthF.string(from: d) : month(d) }
    static func seconds(_ s: Double) -> String {
        let r = (s * 10).rounded() / 10; guard r == r.rounded() else { return String(format: "%.1f ثانية", r) }
        return r == 1 ? "ثانية" : r == 2 ? "ثانيتان" : "\(Int(r)) ثوانٍ"
    }
    static func clock(_ d: Date) -> String { clockF.string(from: d) }
    static func size(_ b: Int64) -> String {
        let m = Double(b) / 1_000_000
        if m >= 1000 { return String(format: "%.1f غ.ب", m / 1000) }
        return m >= 1 ? String(format: "%.0f م.ب", m) : "\(max(b > 0 ? 1 : 0, b / 1000)) ك.ب"
    }
    static func time(_ s: Double) -> String { let n = Int(s.rounded()); return String(format: "%d:%02d", n / 60, n % 60) }
    static func files(_ n: Int) -> String { n == 0 ? "فارغ" : n == 1 ? "ملف واحد" : n == 2 ? "ملفان" : n < 11 ? "\(n) ملفات" : "\(n) ملفًا" }
}

@MainActor final class Prefs: ObservableObject {
    @AppStorage("theme") var theme = "auto"
    @AppStorage("accent") var accent = "coral"
    @AppStorage("columns") var columns = 3
    @AppStorage("autoplay") var autoplay = true
    @AppStorage("extensions") var extensions = true
    @AppStorage("clip") var clip = 3
    @AppStorage("haptics") var haptics = true
    @AppStorage("appLock") var appLock = false
    @AppStorage("hideInSwitcher") var hideInSwitcher = true
    @AppStorage("album") var album = true
    @AppStorage("hijri") var hijri = false
    var scheme: ColorScheme? { theme == "light" ? .light : theme == "dark" ? .dark : nil }
    var accentColor: Color { accent == "blue" ? Color(0x2F6DF6, 0x2F6DF6) : accent == "green" ? Color(0x1F7D52, 0x1F7D52) : Color(0xD5411C, 0xD5411C) }
    func tap() { if haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() } }
    func reset() { theme = "auto"; accent = "coral"; columns = 3; autoplay = true; extensions = true; clip = 3; haptics = true; hideInSwitcher = true; album = true }
}

/// True while iOS shows its own prompt over the app, so the privacy cover stays away.
@MainActor enum SystemPrompt {
    static var active = 0
    static func during<T>(_ f: () async -> T) async -> T { active += 1; let r = await f(); try? await Task.sleep(for: .milliseconds(400)); active -= 1; return r }
}

enum Biometrics {
    static func authenticate(_ reason: String) async -> Bool {
        await SystemPrompt.during { (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false }
    }
    /// With no passcode on the iPhone nothing can be asked, so the app lock must not shut the owner out.
    static var noPasscode: Bool { var e: NSError?; return !LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &e) && e?.code == LAError.passcodeNotSet.rawValue }
    static var available: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }
}
