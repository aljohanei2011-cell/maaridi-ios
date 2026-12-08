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
    @State private var restoring = false
    @ViewBuilder var content: Content

    var body: some View {
        if vault.isOpen { content } else {
            VStack(spacing: 14) {
                LockBadge(size: 68).padding(.top, 10)
                if !vault.exists {
                    Text("جهّز خزنتك").font(.title3.weight(.semibold))
                    Text("اكتب كلمة استرداد من 8 أحرف أو أكثر. تحتاجها عند الانتقال إلى آيفون جديد، أو إذا تعذّر Face ID. احفظها، فلا يمكن استعادتها.").font(.subheadline).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
                    field("كلمة الاسترداد", $phrase); field("أعد كتابتها", $again)
                    Button("إنشاء الخزنة") { make() }.buttonStyle(MainButton()).disabled(phrase.count < 8 || busy).accessibilityIdentifier("vault-create")
                    Button("استرجاع نسخة محفوظة") { restoring = true }.foregroundStyle(Theme.ink).frame(minHeight: 44)
                    Text("حذف التطبيق من الآيفون يحذف الخزنة. احفظ نسخة احتياطية خارجه.").font(.footnote).foregroundStyle(Theme.danger).multilineTextAlignment(.center)
                } else if usePhrase {
                    Text("افتح بكلمة الاسترداد").font(.title3.weight(.semibold)); field("كلمة الاسترداد", $phrase)
                    Button("فتح") { busy = true; Task { if await vault.unlock(phrase: phrase) { phrase = "" } else { note = "الكلمة غير صحيحة" }; busy = false } }.buttonStyle(MainButton()).disabled(phrase.isEmpty || busy).accessibilityIdentifier("vault-open")
                } else {
                    Text("الخزنة مقفلة").font(.title3.weight(.semibold))
                    Button("فتح الخزنة") { open() }.buttonStyle(MainButton()); Button("استخدام كلمة الاسترداد") { usePhrase = true }.foregroundStyle(Theme.ink).frame(minHeight: 44)
                }
                if busy { ProgressView() }
                if let note { Text(note).font(.subheadline).foregroundStyle(Theme.danger) }
            }
            .card(20).onAppear { if vault.exists { open() } }.sheet(isPresented: $restoring) { RestoreBackupView().sheetStyle([.medium, .large]) }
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
    @State private var backup: URL?
    @State private var saving = false
    @State private var restoring = false
    @State private var asking = false
    @State private var phrase = ""
    @State private var title = "تعذّر إكمال العملية"

    var body: some View {
        ZStack {
            Sky()
            ScrollView {
                VStack(spacing: 12) {
                    PageHeader(title: "الخزنة") {
                        LockBadge(size: 36)
                        if vault.isOpen { Menu {
                            Button("حفظ نسخة احتياطية", systemImage: "externaldrive.badge.plus") { work { backup = try await vault.backup(); saving = true } }.disabled(vault.items.isEmpty)
                            Button("استرجاع نسخة", systemImage: "arrow.down.doc") { restoring = true }
                            Button("تغيير كلمة الاسترداد", systemImage: "key") { phrase = ""; asking = true }
                        } label: { MenuIcon(icon: "ellipsis") }.accessibilityLabel("خيارات الخزنة").accessibilityIdentifier("vault-options") }
                        IconButton(icon: "xmark", label: "إغلاق الخزنة") { dismiss() } }
                    VaultGate { inside }
                }.padding(16)
            }
            if busy { ProgressView().controlSize(.large).padding(26).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20)) }
        }
        .quickLookPreview($preview).onDisappear { vault.lock() }.onChange(of: vault.isOpen) { _, o in if !o { preview = nil } }
        .fileMover(isPresented: $saving, file: backup) { r in
            if case .success(let u) = r, FileStore.owns(u) { title = "انقل النسخة إلى مكان آخر"; note = "حفظتها داخل مجلد معرضي، وستضيع إذا حُذف التطبيق. افتح الملفات وانقلها إلى iCloud أو جهاز آخر."; files.reload() }
            else if case .success = r { title = "حُفظت النسخة"; note = "تفتحها كلمة الاسترداد فقط. تبقى معك حتى لو حُذف التطبيق." } else if let b = backup { try? FileManager.default.removeItem(at: b) }
        }
        .sheet(isPresented: $restoring) { RestoreBackupView().sheetStyle([.medium, .large]) }
        .alert("كلمة استرداد جديدة", isPresented: $asking) { TextField("8 أحرف أو أكثر", text: $phrase); Button("حفظ") { let p = phrase; phrase = ""; if p.count < 8 { title = "لم تتغير الكلمة"; note = "اكتب 8 أحرف أو أكثر." } else { work { try await vault.changePhrase(p); title = "تغيّرت الكلمة"; note = "النسخ الاحتياطية القديمة تفتح بالكلمة القديمة." } } }; Button("إلغاء", role: .cancel) {} }
        .alert(title, isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) { Button("حسنًا") {} } message: { Text(note ?? "") }
        .alert("حذف نهائي؟", isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } })) { Button("حذف", role: .destructive) { if let d = doomed { vault.delete(d) } }; Button("إلغاء", role: .cancel) {} } message: { Text("لن تستطيع استعادته بعد الحذف.") }
        .tint(prefs.accentColor).environment(\.layoutDirection, .rightToLeft).environment(\.colorScheme, .dark).preferredColorScheme(.dark)
    }
    @ViewBuilder private var inside: some View {
        let media = vault.items.filter { $0.kind != .file }, docs = vault.items.filter { $0.kind == .file }
        if vault.items.isEmpty { EmptyNote(icon: "lock.open", text: "الخزنة فارغة. اضغط مطولًا على صورة، أو افتح خيارات ملف، ثم اختر نقل إلى الخزنة.") }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(media) { i in
                Menu { actions(i) } label: {
                    Color.clear.aspectRatio(0.75, contentMode: .fit).overlay { if let t = vault.thumb(i) { Image(uiImage: t).resizable().scaledToFill() } else { Theme.fill } }
                        .overlay(alignment: .bottomTrailing) { if i.kind == .video { Badge(text: Fmt.time(i.duration)) } }.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                } primaryAction: { show(i) }.accessibilityIdentifier("vault-item").accessibilityLabel((i.kind == .video ? "فيديو " : "صورة ") + Fmt.day(i.date ?? .now))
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
        Button(i.kind == .file ? "إرجاع إلى الملفات" : "إرجاع إلى الصور", systemImage: "arrow.uturn.backward") { work { if try await !vault.restore(i, files: files) { title = "رجعت النسخة الرئيسية"; note = "لم يقبل الآيفون كل أجزاء الصورة، فبقيت نسختها الكاملة في الخزنة." } } }
        Button("حذف نهائي", systemImage: "trash", role: .destructive) { doomed = i }
    }
    private func show(_ i: VaultItem) { work { preview = try await vault.preview(i) } }
    private func work(_ f: @escaping () async throws -> Void) { busy = true; Task { do { try await f() } catch { title = "تعذّر إكمال العملية"; note = error.localizedDescription }; busy = false } }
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
                            if !intake.assets.isEmpty { Text("بعد التشفير يطلب الآيفون حذف النسخة من الصور. تبقى في ألبوم المحذوفة مؤخرًا 30 يومًا، فاحذفها منه أيضًا. أبقِ التطبيق مفتوحًا حتى ينتهي النقل.").font(.subheadline).foregroundStyle(Theme.dim).multilineTextAlignment(.center) }
                            Button("نقل") { run() }.buttonStyle(MainButton()).accessibilityIdentifier("intake-go")
                        } else { Button("تم") { dismiss() }.buttonStyle(MainButton()).accessibilityIdentifier("intake-done") }
                    }.card(20)
                }
            }.padding(18).padding(.top, 14)
        }
        .interactiveDismissDisabled(running).tint(prefs.accentColor).onDisappear { vault.lock(); files.reload() }
    }
    private func run() {
        running = true; UIApplication.shared.isIdleTimerDisabled = true; PhotoLibrary.clearShares()
        Task {
            defer { UIApplication.shared.isIdleTimerDisabled = false }
            var moved: [PHAsset] = [], failed = 0
            for a in intake.assets { do { try await vault.add(a); moved.append(a) } catch { failed += 1 }; done += 1 }
            for f in intake.files { do { try await vault.add(file: f) } catch { failed += 1 }; done += 1 }
            let cleared = moved.isEmpty ? true : await photos.delete(moved)
            let burst = intake.assets.contains { $0.burstIdentifier != nil }, kept = cleared ? "" : "، ونسخة مما نُقل باقية في الصور"
            result = failed > 0 ? "نُقل \(total - failed) من \(total)، والباقي في مكانه" + kept + (burst ? ". اللقطات المتتابعة لا تُنقل إلى الخزنة" : "") : cleared ? "صارت في الخزنة" : "في الخزنة الآن، ونسخة باقية في الصور"
            running = false; prefs.tap()
        }
    }
}

struct RestoreBackupView: View {
    @EnvironmentObject private var vault: VaultStore
    @EnvironmentObject private var prefs: Prefs
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var file: URL?
    @State private var phrase = ""
    @State private var busy = false
    @State private var note: String?
    @State private var done = false
    var body: some View {
        VStack(spacing: 14) {
            LockBadge(size: 60); Text(done ? (note ?? "") : "استرجاع نسخة الخزنة").font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            if done { Button("تم") { dismiss() }.buttonStyle(MainButton()) } else {
                Button { picking = true } label: { Label(file?.lastPathComponent ?? "اختر ملف النسخة", systemImage: "doc").lineLimit(1) }.buttonStyle(SoftButton())
                SecureField("كلمة الاسترداد", text: $phrase).textContentType(.oneTimeCode).padding(.horizontal, 16).frame(height: 52).background(Theme.fill, in: RoundedRectangle(cornerRadius: 18))
                Button("استرجاع") { go() }.buttonStyle(MainButton()).disabled(file == nil || phrase.isEmpty || busy)
                if busy { ProgressView() } else if let note { Text(note).font(.subheadline).foregroundStyle(Theme.danger).multilineTextAlignment(.center) }
            }
        }
        .padding(22).padding(.top, 10).tint(prefs.accentColor).interactiveDismissDisabled(busy)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item]) { if let u = try? $0.get() { file = u } }
    }
    private func go() {
        guard let file else { return }; busy = true; note = nil
        Task { do { let n = try await vault.restoreBackup(file, phrase: phrase); note = n == 0 ? "كل ما في النسخة موجود في خزنتك" : "رجعت العناصر: \(n)"; done = true } catch { note = error.localizedDescription }; busy = false }
    }
}
