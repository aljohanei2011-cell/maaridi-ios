import Photos
import PhotosUI
import SwiftUI

struct ViewerStart: Identifiable { let id: String; let assets: [PHAsset] }

struct PhotosView: View {
    @Binding var selecting: Bool
    @EnvironmentObject private var prefs: Prefs
    @EnvironmentObject private var photos: PhotoLibrary
    @EnvironmentObject private var vault: VaultStore
    @EnvironmentObject private var toast: ToastCenter
    @Namespace private var ns
    @State private var filter = PhotoFilter.all
    @State private var range: ClosedRange<Date>?
    @State private var picked: Set<String> = []
    @State private var viewer: ViewerStart?
    @State private var maker: MakerStart?
    @State private var calendar = false
    @State private var toVault: VaultIntake?
    @State private var pinch: CGFloat = 1
    @State private var list: [PHAsset] = []
    @State private var sections: [PhotoSection] = []
    @State private var width: CGFloat = 0

    var body: some View {
        ZStack {
            Sky()
            ScrollView {
                VStack(spacing: 12) {
                    PageHeader(title: "الصور") {
                        if photos.ready {
                            IconButton(icon: "checkmark.circle", label: "تحديد عدة صور", active: selecting) { withAnimation(.snappy) { selecting.toggle(); picked = [] } }
                            IconButton(icon: "calendar", label: "تصفية بالتاريخ", active: range != nil) { calendar = true }
                        }
                    }
                    if photos.ready {
                        Segments(items: [(PhotoFilter.all, "الكل"), (.video, "فيديو"), (.favorite, "المفضلة")], value: $filter)
                        if let range { rangeCard(range) }
                        if photos.status == .limited { limitedCard }
                        grid
                    } else { PhotoAccess() }
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 110)
            }
            if selecting { VStack { Spacer(); selectionBar }.padding(.horizontal, 14).padding(.bottom, 4) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 - 32; rebuild() }
        .onChange(of: photos.assets, initial: true) { rebuild() }
        .onChange(of: filter) { rebuild() }.onChange(of: range) { rebuild() }.onChange(of: prefs.columns) { rebuild() }
        .onDisappear { selecting = false }
        .fullScreenCover(item: $viewer) { v in
            PhotoViewer(assets: v.assets, current: v.id) { a in viewer = nil; after { maker = MakerStart(assetID: a.localIdentifier) } } hide: { a in viewer = nil; after { toVault = VaultIntake(assets: [a]) } }
                .navigationTransition(.zoom(sourceID: v.id, in: ns))
        }
        .fullScreenCover(item: $maker) { MakerView(start: $0) }
        .sheet(isPresented: $calendar) { CalendarSheet(assets: photos.assets, range: $range).sheetStyle([.height(560)]) }
        .sheet(item: $toVault) { VaultIntakeView(intake: $0).sheetStyle([.medium, .large]) }
    }

    private func after(_ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: f) }
    private func rebuild() {
        guard width > 0 else { return }
        list = photos.filtered(filter, range); sections = PhotoLibrary.sections(list, columns: prefs.columns, width: width)
    }
    private var chosen: [PHAsset] { list.filter { picked.contains($0.localIdentifier) } }

    @ViewBuilder private var grid: some View {
        if sections.isEmpty {
            EmptyNote(icon: "photo", text: range != nil ? "لا توجد صور في هذه الأيام." : filter == .favorite ? "لا توجد مفضلة بعد. اضغط مطولًا على صورة لإضافتها." : "لا يوجد شيء هنا بعد.")
        } else {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(sections) { s in
                    Text(s.id).font(.headline).padding(.top, 10).padding(.horizontal, 4)
                    ForEach(s.rows) { row in rowView(row) }
                }
            }
            .scaleEffect(pinch, anchor: .top)
            .simultaneousGesture(MagnifyGesture().onChanged { pinch = min(1.08, max(0.92, $0.magnification)) }.onEnded { v in
                let m = v.magnification, step = m > 1.8 ? -2 : m > 1.18 ? -1 : m < 0.5 ? 2 : m < 0.84 ? 1 : 0
                withAnimation(.snappy) { pinch = 1; prefs.columns = min(5, max(2, prefs.columns + step)) }
                if step != 0 { prefs.tap() }
            })
        }
    }

    private func rowView(_ row: PhotoRow) -> some View {
        let n = CGFloat(row.assets.count), unit = (width - 6 * (n - 1)) / (row.wide == nil ? n : n + 0.55)
        return HStack(spacing: 6) {
            ForEach(Array(row.assets.enumerated()), id: \.element.localIdentifier) { i, a in
                cell(a).frame(width: max(1, i == row.wide ? unit * 1.55 : unit), height: row.height)
            }
        }
    }

    private func cell(_ a: PHAsset) -> some View {
        let on = picked.contains(a.localIdentifier)
        return Button {
            if selecting { if on { picked.remove(a.localIdentifier) } else { picked.insert(a.localIdentifier) }; prefs.tap() } else { viewer = ViewerStart(id: a.localIdentifier, assets: list) }
        } label: {
            AssetThumb(asset: a, pixels: prefs.columns > 3 ? 360 : 700)
                .overlay(alignment: .bottomTrailing) { if a.mediaType == .video && prefs.columns < 5 { Badge(text: Fmt.time(a.duration)) } }
                .overlay(alignment: .topLeading) { if a.isFavorite { Image(systemName: "heart.fill").foregroundStyle(.white).shadow(radius: 3).padding(9) } }
                .overlay(alignment: .topTrailing) { if selecting { CheckMark(on: on) } }
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay { if on { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.tint, lineWidth: 4) } }
        }
        .buttonStyle(.plain).accessibilityIdentifier("asset")
        .accessibilityLabel((a.mediaType == .video ? "فيديو " : "صورة ") + Fmt.day(a.creationDate ?? .now))
        .matchedTransitionSource(id: a.localIdentifier, in: ns)
        .contextMenu {
            if a.mediaType == .video { Button("استخدام كخلفية حية", systemImage: "platter.filled.bottom.iphone") { maker = MakerStart(assetID: a.localIdentifier) } }
            Button(a.isFavorite ? "إزالة من المفضلة" : "إضافة إلى المفضلة", systemImage: a.isFavorite ? "heart.slash" : "heart") { Task { await photos.toggleFavorite([a], on: !a.isFavorite) } }
            Button("نقل إلى الخزنة", systemImage: "lock") { toVault = VaultIntake(assets: [a]) }
            Button("حذف", systemImage: "trash", role: .destructive) { Task { await photos.delete([a]) } }
        }
    }

    private func rangeCard(_ r: ClosedRange<Date>) -> some View {
        let one = Fmt.calendar.isDate(r.lowerBound, inSameDayAs: r.upperBound)
        return HStack { Text(one ? Fmt.day(r.lowerBound) : "من \(Fmt.day(r.lowerBound)) إلى \(Fmt.day(r.upperBound))"); Spacer(); Button("إلغاء") { range = nil }.bold().frame(minHeight: 44) }.font(.subheadline).padding(.horizontal, 14).card(2, radius: 18)
    }
    private var limitedCard: some View {
        HStack { Text("معرضي يرى الصور التي اخترتها فقط").font(.subheadline); Spacer()
            Button("تغيير") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }.font(.subheadline.bold()).frame(minHeight: 44) }.padding(.horizontal, 14).card(2, radius: 18)
    }
    private var selectionBar: some View {
        HStack(spacing: 8) {
            Text(picked.isEmpty ? "اختر الصور" : "المحدد: \(picked.count)").font(.body.weight(.semibold)); Spacer()
            IconButton(icon: "lock", label: "نقل المحدد إلى الخزنة") { let c = chosen; if !c.isEmpty { toVault = VaultIntake(assets: c); selecting = false } }
            IconButton(icon: "heart", label: "إضافة المحدد إلى المفضلة") { let c = chosen; if !c.isEmpty { Task { await photos.toggleFavorite(c, on: true); selecting = false; toast.show("أُضيفت إلى المفضلة") } } }
            IconButton(icon: "trash", label: "حذف المحدد") { let c = chosen; if !c.isEmpty { Task { if await photos.delete(c) { selecting = false } } } }.foregroundStyle(Theme.danger)
        }
        .padding(.horizontal, 16).frame(height: 70).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30, style: .continuous)).overlay { GlassEdge(radius: 30) }
    }
}

struct CalendarSheet: View {
    let assets: [PHAsset]
    @Binding var range: ClosedRange<Date>?
    @Environment(\.dismiss) private var dismiss
    @State private var month = Fmt.calendar.dateInterval(of: .month, for: .now)!.start
    @State private var from: Date?
    @State private var to: Date?
    @State private var marked: Set<Date> = []

    var body: some View {
        let cal = Fmt.calendar, count = cal.range(of: .day, in: .month, for: month)!.count, lead = cal.component(.weekday, from: month) - 1
        VStack(spacing: 14) {
            HStack {
                Text(Fmt.month(month)).font(.title3.weight(.semibold)); Spacer()
                IconButton(icon: "chevron.right", label: "الشهر السابق") { move(-1) }
                IconButton(icon: "chevron.left", label: "الشهر التالي") { move(1) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 4) {
                ForEach(["حد", "ن", "ث", "ر", "خ", "ج", "س"], id: \.self) { Text($0).font(.footnote).foregroundStyle(Theme.dim) }
                ForEach(0..<(lead + count), id: \.self) { i in
                    if i < lead { Color.clear.frame(height: 46) } else { dayCell(cal.date(byAdding: .day, value: i - lead, to: month)!, i - lead + 1) }
                }
            }
            Spacer(minLength: 0)
            Button(from == nil ? "اختر يومًا أو مدة" : "عرض الصور") {
                guard let from else { return }
                range = from...cal.date(byAdding: DateComponents(day: 1, second: -1), to: to ?? from)!; dismiss()
            }
            .buttonStyle(MainButton()).disabled(from == nil)
        }
        .padding(20).padding(.top, 10)
        .onAppear { marked = Set(assets.compactMap { $0.creationDate.map { cal.startOfDay(for: $0) } }) }
    }
    private func move(_ n: Int) { month = Fmt.calendar.date(byAdding: .month, value: n, to: month)! }
    private func dayCell(_ d: Date, _ n: Int) -> some View {
        let edge = d == from || d == to, inside = from != nil && to != nil && d > from! && d < to!
        return Button { if let f = from, to == nil, d >= f { to = d } else { from = d; to = nil } } label: {
            Text("\(n)").font(.body.weight(edge ? .semibold : .regular)).frame(maxWidth: .infinity).frame(height: 46)
                .foregroundStyle(edge ? Theme.pillText : Theme.ink)
                .background { if edge { RoundedRectangle(cornerRadius: 16).fill(Theme.pill) } else if inside { Theme.line } }
                .overlay(alignment: .bottom) { if marked.contains(d) { Circle().fill(.tint).frame(width: 5).padding(.bottom, 5) } }
        }
        .buttonStyle(.plain)
    }
}
