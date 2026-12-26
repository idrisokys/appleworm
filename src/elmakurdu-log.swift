// elmakurdu terminal penceresi (elmakurdu-log).
//  - Canlı günlük: kurulum/derleme çıktısı burada akar (açılır uyarı penceresi yoktur).
//  - Alt satır = durum çubuğu: "Kurulum devam ediyor / cevabınızı bekliyor / hata verdi / durdu / tamamlandı".
//  - Kurulum bitince (tamamlandı, hata, durdu) günlüğün sonunda  kullanici@bilgisayar ~ %  satırı çıkar;
//    bu satır çıkınca komut yazabilirsiniz.
// Kullanım: konsol <günlük-dosyası> [durum-dosyası] [uygulama-pid]
//
// Durum dosyası tek satırdır: "<durum>|<mesaj>"; durum = calisiyor | bekliyor | bitti | hata | durdu
import AppKit

enum Durum: String {
    case calisiyor, bekliyor, bitti, hata, durdu
    /// İşlem hâlâ sürüyor mu (çalışıyor ya da cevap bekliyor)?
    var devam: Bool { self == .calisiyor || self == .bekliyor }
}

final class Konsol: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextViewDelegate {
    let path: String
    let statePath: String
    let parentPid: Int32
    let host: String
    let user = NSUserName()
    let home = NSHomeDirectory()
    let mono = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    let frames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]

    var offset: UInt64 = 0
    var panel: NSPanel!
    var text: NSTextView!
    var bar: NSTextField!

    // Kurulum durumu
    var durum = Durum.calisiyor
    var mesaj = ""
    var baslangic = Date()
    var bitis: Date?
    var sonCikti = Date()
    var spin = 0

    // Komut satırı
    var promptVisible = false
    var promptEnd = 0              // buradan sonrası kullanıcının yazdığı kısım
    var cwd = NSHomeDirectory()
    var komut: String?             // çalışan komut (varsa)
    var running: Process?
    var oneri: String?             // hata mesajındaki "Terminal'de: ..." komutu
    var oneriHazir = false

    override init() {
        let a = CommandLine.arguments
        path = a.count > 1 ? a[1] : "/tmp/elmakurdu.log"
        statePath = a.count > 2 ? a[2] : path + ".durum"
        parentPid = a.count > 3 ? (Int32(a[3]) ?? 0) : 0
        host = Konsol.hostShort()
        super.init()
    }

    static func hostShort() -> String {
        var buf = [CChar](repeating: 0, count: 256)
        gethostname(&buf, 255)
        let bytes = buf.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
        var h = String(decoding: bytes, as: UTF8.self)
        if let dot = h.firstIndex(of: ".") { h = String(h[..<dot]) }
        return h.isEmpty ? "mac" : h
    }

    // MARK: - Pencere

    func applicationDidFinishLaunching(_ n: Notification) {
        buildMenu()
        let w: CGFloat = 760, h: CGFloat = 460, barH: CGFloat = 26

        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                        styleMask: [.titled, .closable, .resizable, .miniaturizable],
                        backing: .buffered, defer: false)
        panel.title = "elmakurdu"
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self

        let content = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))

        let scroll = NSTextView.scrollableTextView()
        scroll.translatesAutoresizingMaskIntoConstraints = true
        scroll.frame = NSRect(x: 0, y: barH, width: w, height: h - barH)
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = true
        scroll.backgroundColor = .black
        text = (scroll.documentView as! NSTextView)
        text.delegate = self
        text.isEditable = false
        text.backgroundColor = .black
        text.insertionPointColor = .white
        text.font = mono
        text.textColor = .white
        text.textContainerInset = NSSize(width: 6, height: 6)
        // Komut yazarken "--" gibi karakterlerin bozulmaması için otomatik düzeltmeleri kapat
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isContinuousSpellCheckingEnabled = false
        text.isAutomaticLinkDetectionEnabled = false
        text.smartInsertDeleteEnabled = false

        bar = NSTextField(labelWithString: "")
        bar.translatesAutoresizingMaskIntoConstraints = true
        bar.frame = NSRect(x: 0, y: 0, width: w, height: barH)
        bar.autoresizingMask = [.width]
        bar.isBezeled = false
        bar.drawsBackground = true
        bar.textColor = .white
        bar.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)
        bar.lineBreakMode = .byTruncatingTail

        content.addSubview(scroll)
        content.addSubview(bar)
        panel.contentView = content
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        updateBar()

        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }

        // Çalışan komutu Ctrl+C ile durdur
        _ = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if let self = self, let p = self.running,
               e.modifierFlags.contains(.control), e.charactersIgnoringModifiers == "c" {
                p.interrupt()
                return nil
            }
            return e
        }
    }

    // Açık pencerede Cmd+C / Cmd+V çalışsın diye küçük bir menü
    func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "elmakurdu'dan çık", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Düzen")
        edit.addItem(withTitle: "Kes", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Kopyala", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Yapıştır", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Tümünü Seç", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        NSApp.mainMenu = main
    }

    func windowWillClose(_ n: Notification) {
        running?.terminate()
        NSApp.terminate(nil)
    }

    // MARK: - Ana döngü

    func tick() {
        readLog()
        readState()
        // Kurulumu yürüten uygulama, durum "bitti/hata" yazmadan kapandıysa: kurulum durmuştur
        if durum.devam, parentPid > 0, !alive(parentPid) {
            readState()                       // son anda yazılmış bir durum olabilir
            if durum.devam {
                readLog()
                append("■ Kurulum işlemi beklenmedik şekilde kapandı.\n", color: .systemOrange)
                setDurum(.durdu, "kurulum işlemi beklenmedik şekilde kapandı")
            }
        }
        if !durum.devam, running == nil, !promptVisible { showPrompt() }
        updateBar()
    }

    func alive(_ pid: Int32) -> Bool {
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    func readState() {
        if !durum.devam { return }            // bitmiş durum bir daha değişmez
        guard let data = FileManager.default.contents(atPath: statePath),
              let s = String(data: data, encoding: .utf8) else { return }
        let line = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = line.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard let first = parts.first, let d = Durum(rawValue: first) else { return }
        let m = parts.count > 1 ? parts[1] : ""
        if d == durum && m == mesaj { return }
        if !d.devam { readLog() }             // durumdan önce yazılan son günlük satırları da gelsin
        setDurum(d, m)
    }

    func setDurum(_ d: Durum, _ m: String) {
        durum = d
        mesaj = m
        if d.devam { bitis = nil } else if bitis == nil { bitis = Date() }
        // Hata mesajı "Terminal'de: <komut>" içeriyorsa komutu satıra hazır koy
        if d == .hata, let r = m.range(of: "Terminal'de: ") {
            var c = String(m[r.upperBound...])
            if let e = c.range(of: " · ") { c = String(c[..<e.lowerBound]) }
            c = c.trimmingCharacters(in: .whitespaces)
            if !c.isEmpty { oneri = c }
        }
        let t: String
        switch d {
        case .calisiyor: t = "kurulum devam ediyor"
        case .bekliyor: t = "cevabınız bekleniyor"
        case .bitti: t = "tamamlandı"
        case .hata: t = "hata verdi"
        case .durdu: t = "durdu"
        }
        panel?.title = "elmakurdu — " + t
    }

    // MARK: - Durum çubuğu

    func fmt(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
    }

    func updateBar() {
        spin = (spin + 1) % (frames.count * 10)
        let frame = frames[spin % frames.count]
        let sure = fmt((bitis ?? Date()).timeIntervalSince(baslangic))
        let ek = mesaj.isEmpty ? "" : " · " + mesaj
        let t: String
        var c: NSColor

        if let k = komut {
            t = "\(frame) Komut çalışıyor: \(k) · Ctrl+C ile durdur"
            c = .systemBlue
        } else {
            switch durum {
            case .calisiyor:
                let ago = max(0, Int(Date().timeIntervalSince(sonCikti)))
                t = "\(frame) Kurulum devam ediyor · \(sure) · son çıktı \(ago) sn önce" + ek
                c = .systemBlue
            case .bekliyor:
                t = "? Kurulum cevabınızı bekliyor · \(sure)" + ek
                // Dikkat çekmek için turuncu/kahverengi arasında yanıp söner
                c = (spin / 5) % 2 == 0 ? .systemOrange : .systemBrown
            case .bitti:
                t = "✓ Kurulum tamamlandı · \(sure) · komut yazabilirsiniz"
                c = NSColor(calibratedRed: 0.10, green: 0.45, blue: 0.20, alpha: 1)
            case .hata:
                t = "✗ Kurulum hata verdi" + ek + (oneriHazir ? " · önerilen komut hazır, Enter'a basın" : " · komut yazabilirsiniz")
                c = .systemRed
            case .durdu:
                t = "■ Kurulum durdu" + ek + " · komut yazabilirsiniz"
                c = .systemGray
            }
        }
        bar.stringValue = " " + t
        bar.backgroundColor = c
    }

    // MARK: - Günlük

    func append(_ s: String, color: NSColor) {
        guard let st = text.textStorage, !s.isEmpty else { return }
        st.append(NSAttributedString(string: s, attributes: [.font: mono, .foregroundColor: color]))
    }

    func colorFor(_ line: String) -> NSColor {
        let l = line.lowercased()
        if line.contains("✗") || l.contains("error:") || l.contains("failed") { return .systemRed }
        if line.contains("✓") { return .systemGreen }
        if line.contains("■") { return .systemOrange }
        if line.contains("?") && line.contains("bekleniyor") { return .systemOrange }
        if line.contains("▶") { return .systemCyan }
        if line.hasPrefix("$ ") { return .systemYellow }
        return .lightGray
    }

    func appendLog(_ s: String) {
        var rest = Substring(s)
        while !rest.isEmpty {
            let end = rest.firstIndex(of: "\n").map { rest.index(after: $0) } ?? rest.endIndex
            let line = String(rest[..<end])
            rest = rest[end...]
            append(line, color: colorFor(line))
        }
    }

    func readLog() {
        if promptVisible { return }
        guard let file = FileHandle(forReadingAtPath: path) else { return }
        defer { try? file.close() }
        try? file.seek(toOffset: offset)
        guard let data = try? file.readToEnd(), !data.isEmpty else { return }
        offset += UInt64(data.count)
        sonCikti = Date()
        appendLog(String(decoding: data, as: UTF8.self))
        // Çok uzun derlemelerde belleği sınırla
        if let s = text.textStorage, s.length > 400_000 {
            s.deleteCharacters(in: NSRange(location: 0, length: s.length - 300_000))
        }
        text.scrollToEndOfDocument(nil)
    }

    // MARK: - Komut satırı

    func promptText() -> String {
        var d = (cwd as NSString).lastPathComponent
        if cwd == home { d = "~" } else if cwd == "/" { d = "/" }
        return "\(user)@\(host) \(d) % "
    }

    func showPrompt() {
        guard let st = text.textStorage else { return }
        if st.length > 0, !st.string.hasSuffix("\n") { append("\n", color: .white) }
        append(promptText(), color: .systemCyan)
        promptEnd = st.length
        promptVisible = true
        text.isEditable = true
        text.typingAttributes = [.font: mono, .foregroundColor: NSColor.white]
        if let o = oneri {
            append(o, color: .white)
            oneri = nil
            oneriHazir = true
        }
        text.setSelectedRange(NSRange(location: st.length, length: 0))
        text.scrollToEndOfDocument(nil)
        panel.makeFirstResponder(text)
    }

    // İmleç, komut satırının başından önceye yazı yazdırmasın
    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        return promptVisible && affectedCharRange.location >= promptEnd
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if promptVisible && commandSelector == #selector(NSResponder.insertNewline(_:)) {
            submit()
            return true
        }
        return false
    }

    func submit() {
        guard let st = text.textStorage else { return }
        let all = st.string as NSString
        let cmd = all.substring(from: min(promptEnd, all.length)).trimmingCharacters(in: .whitespacesAndNewlines)
        promptVisible = false
        oneriHazir = false
        text.isEditable = false
        append("\n", color: .white)
        if cmd.isEmpty { showPrompt(); return }
        run(cmd)
    }

    func run(_ cmd: String) {
        let parts = cmd.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true).map(String.init)
        switch parts.first ?? "" {
        case "clear":
            text.textStorage?.setAttributedString(NSAttributedString(string: ""))
            showPrompt()
            return
        case "exit":
            NSApp.terminate(nil)
            return
        case "cd":
            var target = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : "~"
            target = (target as NSString).expandingTildeInPath
            if !target.hasPrefix("/") { target = (cwd as NSString).appendingPathComponent(target) }
            target = (target as NSString).standardizingPath
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: target, isDirectory: &isDir), isDir.boolValue {
                cwd = target
            } else {
                append("cd: böyle bir klasör yok: \(target)\n", color: .systemRed)
            }
            showPrompt()
            return
        default:
            break
        }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-l", "-c", cmd]
        p.currentDirectoryURL = URL(fileURLWithPath: cwd)
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.append(String(decoding: d, as: UTF8.self), color: .white) }
        }
        p.terminationHandler = { [weak self] proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            let rest = pipe.fileHandleForReading.readDataToEndOfFile()
            let code = proc.terminationStatus
            DispatchQueue.main.async {
                guard let self = self else { return }
                if !rest.isEmpty { self.append(String(decoding: rest, as: UTF8.self), color: .white) }
                if code != 0 { self.append("(çıkış kodu \(code))\n", color: .systemRed) }
                self.running = nil
                self.komut = nil
                self.showPrompt()
            }
        }
        running = p
        komut = cmd
        do {
            try p.run()
        } catch {
            append("Komut başlatılamadı: \(error.localizedDescription)\n", color: .systemRed)
            running = nil
            komut = nil
            showPrompt()
        }
    }
}

let app = NSApplication.shared
let delegate = Konsol()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
