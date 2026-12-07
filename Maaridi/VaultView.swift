import Photos
import QuickLook
import SwiftUI

struct VaultIntake: Identifiable { let id = UUID(); var assets: [PHAsset] = []; var files: [URL] = [] }

/// Creates or unlocks the vault, then shows its content.
struct VaultGate<Content: View>: View {
    @EnvironmentObject private var vault: VaultStore
    @State private var phrase = ""
    @State private var again = ""
    @State private var usePhrase = false
    @State private var note: String?
    @State private var busy = false
    @ViewBuilder var content: Content

    var body: some View {
        if vault.isOpen { content } else {
            VStack(spacing: 14) {
                LockBadge(size: 68).padding(.top, 10)
                if !vault.exists {
                    Text("جهّز خزنتك").font(.title3.weight(.semibold))
                    Text("اكتب كلمة استرداد من 8 أحرف أو أكثر. تفتح بها الخزنة إذا تعذّر Face ID أو رمز الآيفون. احفظها، فلا يمكن استعادتها.").font(.subheadline).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
                    field("كلمة الاسترداد", $phrase); field("أعد كتابتها", $again)
                    Button("إنشاء الخزنة") { make() }.buttonStyle(MainButton()).disabled(phrase.count < 8 || busy).accessibilityIdentifier("vault-create")
                    Text("حذف التطبيق من الآيفون يحذف الخزنة وكل ما فيها.").font(.footnote).foregroundStyle(Theme.danger).multilineTextAlignment(.center)
                } else if usePhrase {
                    Text("افتح بكلمة الاسترداد").font(.title3.weight(.semibold)); field("كلمة الاسترداد", $phrase)
                    Button("فتح") { busy = true; Task { if await vault.unlock(phrase: phrase) { phrase = "" } else { note = "الكلمة غير صحيحة" }; busy = false } }.buttonStyle(MainButton()).disabled(phrase.isEmpty || busy).accessibilityIdentifier("vault-open")
                } else {
                    Text("الخزنة مقفلة").font(.title3.weight(.semibold))
                    Button("فتح الخزنة") { open() }.buttonStyle(MainButton()); Button("استخدام كلمة الاسترداد") { usePhrase = true }.frame(minHeight: 44)
                }
                if busy { ProgressView() }
                if let note { Text(note).font(.subheadline).foregroundStyle(Theme.danger) }
            }
            .card(20).onAppear { if vault.exists { open() } }
        }
    }
    private func field(_ t: String, _ b: Binding<String>) -> some View { SecureField(t, text: b).textContentType(.oneTimeCode).padding(.horizontal, 16).frame(height: 52).background(Theme.fill, in: RoundedRectangle(cornerRadius: 18)) }
    private func make() {
        guard phrase == again else { note = "الكلمتان مختلفتان"; return }
        busy = true; note = nil; Task { do { try await vault.create(phrase); phrase = ""; again = "" } catch { note = "تعذّر إنشاء الخزنة" }; busy = false }
    }
    private func open() { Task { if await vault.unlock() == .needsPhrase { usePhrase = true } } }
}

struct VaultView: View {
    @EnvironmentObject private var vault: VaultStore
    @EnvironmentObject private var files: FileStore
    @EnvironmentObject private var prefs: Prefs
    @Environment(\.dismiss) private var dismiss
    @State private var preview: URL?
    @State private var busy = false
    @State private var note: String?
    @State private var doomed: VaultItem?

    var body: some View {
        ZStack {
            Sky()
            ScrollView {
                VStack(spacing: 12) {
                    PageHeader(title: "الخزنة") { IconButton(icon: "xmark", label: "إغلاق الخزنة") { dismiss() } }
                    VaultGate { inside }
                }.padding(16)
            }
            if busy { ProgressView().controlSize(.large).padding(26).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20)) }
        }
        .quickLookPreview($preview).onDisappear { vault.lock() }.onChange(of: vault.isOpen) { _, o in if !o { preview = nil } }
        .alert("تعذّر إكمال العملية", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) { Button("حسنًا") {} } message: { Text(note ?? "") }
        .alert("حذف نهائي؟", isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } })) { Button("حذف", role: .destructive) { if let d = doomed { vault.delete(d) } }; Button("إلغاء", role: .cancel) {} } message: { Text("لن تستطيع استعادته بعد الحذف.") }
        .tint(prefs.accentColor).environment(\.layoutDirection, .rightToLeft)
    }
    @ViewBuilder private var inside: some View {
        let media = vault.items.filter { $0.kind != .file }, docs = vault.items.filter { $0.kind == .file }
        if vault.items.isEmpty { EmptyNote(icon: "lock.open", text: "الخزنة فارغة. اضغط مطولًا على صورة، أو افتح خيارات ملف، ثم اختر نقل إلى الخزنة.") }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(media) { i in
                Menu { actions(i) } label: {
                    Color.clear.aspectRatio(0.75, contentMode: .fit).overlay { if let t = vault.thumb(i) { Image(uiImage: t).resizable().scaledToFill() } else { Theme.fill } }
                        .overlay(alignment: .bottomTrailing) { if i.kind == .video { Badge(text: Fmt.time(i.duration)) } }.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                } primaryAction: { show(i) }.accessibilityIdentifier("vault-item")
            }
        }
        if !docs.isEmpty {
            VStack(spacing: 0) {
                ForEach(docs) { i in
                    Menu { actions(i) } label: { HStack { Image(systemName: "doc").frame(width: 36); VStack(alignment: .leading) { Text(i.name).lineLimit(1); Text(Fmt.size(i.bytes)).font(.footnote).foregroundStyle(Theme.dim) }; Spacer() }.frame(minHeight: 60).foregroundStyle(Theme.ink) } primaryAction: { show(i) }
                    if i != docs.last { Divider() }
                }
            }.padding(.horizontal, 16).card(0)
        }
        if !vault.items.isEmpty { Text("اضغط مطولًا لإرجاع عنصر أو حذفه. تُقفل الخزنة عند إغلاقها.").font(.footnote).foregroundStyle(Theme.dim).padding(.top, 6) }
    }
    @ViewBuilder private func actions(_ i: VaultItem) -> some View {
        Button("عرض", systemImage: "eye") { show(i) }
        Button(i.kind == .file ? "إرجاع إلى الملفات" : "إرجاع إلى الصور", systemImage: "arrow.uturn.backward") { work { try await vault.restore(i, files: files) } }
        Button("حذف نهائي", systemImage: "trash", role: .destructive) { doomed = i }
    }
    private func show(_ i: VaultItem) { work { preview = try await vault.preview(i) } }
    private func work(_ f: @escaping () async throws -> Void) { busy = true; Task { do { try await f() } catch { note = error.localizedDescription }; busy = false } }
}

struct VaultIntakeView: View {
    let intake: VaultIntake
    @EnvironmentObject private var vault: VaultStore
    @EnvironmentObject private var photos: PhotoLibrary
    @EnvironmentObject private var files: FileStore
    @EnvironmentObject private var prefs: Prefs
    @Environment(\.dismiss) private var dismiss
    @State private var done = 0
    @State private var running = false
    @State private var result: String?
    private var total: Int { intake.assets.count + intake.files.count }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                VaultGate {
                    VStack(spacing: 14) {
                        LockBadge(size: 68)
                        Text(result ?? (running ? "ننقل ونشفّر \(done) من \(total)" : "نقل إلى الخزنة")).font(.title3.weight(.semibold)).multilineTextAlignment(.center).accessibilityIdentifier("intake-title")
                        if running { ProgressView(value: Double(done), total: Double(max(1, total))) }
                        else if result == nil {
                            if !intake.assets.isEmpty { Text("بعد التشفير يطلب الآيفون حذف النسخة من الصور. تبقى في ألبوم المحذوفة مؤخرًا 30 يومًا، فاحذفها منه أيضًا.").font(.subheadline).foregroundStyle(Theme.dim).multilineTextAlignment(.center) }
                            Button("نقل") { run() }.buttonStyle(MainButton()).accessibilityIdentifier("intake-go")
                        } else { Button("تم") { dismiss() }.buttonStyle(MainButton()).accessibilityIdentifier("intake-done") }
                    }.card(20)
                }
            }.padding(18).padding(.top, 14)
        }
        .interactiveDismissDisabled(running).tint(prefs.accentColor).onDisappear { vault.lock(); files.reload() }
    }
    private func run() {
        running = true
        Task {
            var moved: [PHAsset] = [], failed = 0
            for a in intake.assets { do { try await vault.add(a); moved.append(a) } catch { failed += 1 }; done += 1 }
            for f in intake.files { do { try await vault.add(file: f) } catch { failed += 1 }; done += 1 }
            let cleared = moved.isEmpty ? true : await photos.delete(moved)
            result = failed > 0 ? "تعذّر نقل \(failed) من \(total)، وهي باقية في مكانها" : cleared ? "صارت في الخزنة" : "في الخزنة الآن، ونسخة باقية في الصور"
            running = false; prefs.tap()
        }
    }
}
