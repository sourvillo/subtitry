// Субтитры — живые русские субтитры собеседника на экране мака. Локально, без облака.
//
// Три источника звука:
//   • «Звонок»  — то, что играет мак (Телеграм, Zoom, Телемост, видео): ScreenCaptureKit, только звук;
//   • «Рядом»   — микрофон мака (разговор за столом);
// Распознаёт свой whisper-server (large-v3-turbo, та же модель, что у диктовки) на 127.0.0.1:8973 —
// поднимается при старте и гасится при выходе, диктовке на :8971 не мешает.
// Расшифровки сохраняются только при явном включении записи.
//
//   Субтитры                          обычный запуск (значок 💬 в строке меню)
//   Субтитры --selftest file.wav      прогнать файл через тот же конвейер, печатая субтитры (без доступа к звуку)
//   Субтитры --selftest file.wav --show   то же, но с окном субтитров

import AVFoundation
import Cocoa
import CoreMedia
import ScreenCaptureKit

let SR = 16000
let ENV = ProcessInfo.processInfo.environment
let PORT = UInt16(ENV["SUBTITRY_PORT"] ?? "") ?? 8973
let HOME = FileManager.default.homeDirectoryForCurrentUser.path
let APP_DIR = HOME + "/Library/Application Support/Subtitry"
let MODEL = ENV["SUBTITRY_MODEL"] ?? APP_DIR + "/models/ggml-large-v3-turbo.bin"
let WHISPER = ENV["SUBTITRY_WHISPER_SERVER"] ?? ["/opt/homebrew/bin/whisper-server", "/usr/local/bin/whisper-server"].first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/opt/homebrew/bin/whisper-server"
let RECORDS = APP_DIR + "/Transcripts"
let LOG = APP_DIR + "/subtitry.log"
var DEBUG = false
func dbg(_ s: String) { if DEBUG { FileHandle.standardError.write("  · \(s)\n".data(using: .utf8)!) } }

func log(_ s: String) {
    try? FileManager.default.createDirectory(atPath: APP_DIR, withIntermediateDirectories: true)
    let line = "[\(Date().formatted(date: .omitted, time: .standard))] \(s)\n"
    if let h = FileHandle(forWritingAtPath: LOG) {
        h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
    } else {
        try? line.write(toFile: LOG, atomically: true, encoding: .utf8)
    }
}

// MARK: - whisper-server

final class Whisper {
    private var proc: Process?
    var language = "ru"

    func portOpen() -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        if fd < 0 { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = PORT.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        return r == 0
    }

    /// Поднять модель, если ещё не поднята. Ждёт до 40 с.
    func ensure() -> Bool {
        if proc?.isRunning == true && portOpen() { return true }
        guard !portOpen() else { log("Local port already in use: \(PORT)"); return false }
        guard FileManager.default.fileExists(atPath: MODEL) else { log("нет модели \(MODEL)"); return false }
        let p = Process()
        // через sh-сторожа: если «Субтитры» упадут или их снимут, модель (1,6 ГБ) не останется висеть в памяти
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        let guardScript = "P=$1; shift; \"$@\" & W=$!; trap 'kill $W 2>/dev/null; exit 0' TERM INT; " +
            "while kill -0 $P 2>/dev/null && kill -0 $W 2>/dev/null; do sleep 3; done; kill $W 2>/dev/null"
        // -ac 768: окно ~15 с вместо 30 — фраза короче, кодер втрое быстрее; -bo 1 -nf: без перебора
        p.arguments = ["-c", guardScript, "sh", String(getpid()), WHISPER, "-m", MODEL, "--host", "127.0.0.1",
                       "--port", String(PORT), "-l", "ru", "-t", "4", "-bo", "1", "-nf", "-ac", "768"]
        if ENV["SUBTITRY_CPU_ONLY"] == "1" { p.arguments?.append("-ng") }
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { log("whisper-server не запустился: \(error)"); return false }
        proc = p
        for _ in 0..<80 {
            usleep(500_000)
            if portOpen() { log("модель в памяти"); return true }
            if !p.isRunning { log("whisper-server вышел сразу"); return false }
        }
        return false
    }

    func stop() {
        if let p = proc, p.isRunning { p.terminate() }
        proc = nil
    }

    /// Распознать кусок 16 кГц моно. nil — сеть/сервер, "" — ничего внятного.
    func transcribe(_ samples: [Float], timeout: TimeInterval = 25) -> String? {
        // тихий собеседник (звонок на −30 дБ) — поднимаем до нормального уровня, Whisper так увереннее
        var peak: Float = 0
        for v in samples { peak = max(peak, abs(v)) }
        let gain: Float = peak > 0.0005 ? min(30, 0.9 / peak) : 1
        let wav = Whisper.wav(gain == 1 ? samples : samples.map { $0 * gain })
        let boundary = "----subtitry\(UInt32.random(in: 0...UInt32.max))"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a.wav\"\r\nContent-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(wav)
        body.append("\r\n".data(using: .utf8)!)
        field("response_format", "json")
        field("temperature", "0")
        if language != "auto" { field("language", language) }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(PORT)/inference")!, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        let sem = DispatchSemaphore(value: 0)
        var out: String?
        URLSession.shared.dataTask(with: req) { data, _, _ in
            if let data, let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let t = j["text"] as? String {
                out = t
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 2)
        if let o = out, clean(o).isEmpty, !o.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { dbg("отброшено как выдумка: «\(o.trimmingCharacters(in: .whitespacesAndNewlines))»") }
        return out.map(clean)
    }

    static func wav(_ s: [Float]) -> Data {
        var d = Data()
        let n = s.count
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + n * 2)); d.append("WAVE".data(using: .ascii)!)
        d.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(1); u32(UInt32(SR)); u32(UInt32(SR * 2)); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(UInt32(n * 2))
        var pcm = [Int16](repeating: 0, count: n)
        for i in 0..<n { pcm[i] = Int16(max(-1, min(1, s[i])) * 32767) }
        pcm.withUnsafeBufferPointer { d.append(Data(buffer: $0)) }
        return d
    }
}

/// Whisper на тишине и шуме выдумывает титры — такое не показываем.
let junk = try! NSRegularExpression(pattern:
    "^\\s*[\\[\\(\\*].*[\\]\\)\\*]\\s*$|продолжение следует|субтитр|редактор|спасибо за просмотр|подпишитесь|" +
    "dimatorzok|thanks for watching|thank you for watching|amara\\.org|^\\s*\\.+\\s*$",
    options: [.caseInsensitive])

func clean(_ t: String) -> String {
    // выдумка обычно приклеивается отдельным куском («…Субтитры сделал …») — режем по кускам, а не всю фразу
    var parts: [String] = []
    for line in t.components(separatedBy: "\n") {
        var cur = ""
        for ch in line {
            cur.append(ch)
            if ".!?…".contains(ch) { parts.append(cur); cur = "" }
        }
        if !cur.isEmpty { parts.append(cur) }
    }
    let kept = parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { p in
        !p.isEmpty && junk.firstMatch(in: p, range: NSRange(p.startIndex..., in: p)) == nil
    }
    return kept.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
}

// MARK: - нарезка на фразы (энергетический VAD)

final class Segmenter {
    private let frame = SR * 30 / 1000            // 30 мс
    private var pending: [Float] = []
    private(set) var utter: [Float] = []
    private var energies: [Float] = []            // RMS кадров текущей фразы — чтобы резать в тихом месте
    private var preroll: [Float] = []
    private var recent: [Float] = []              // RMS последних ~3 с — пол шума = их минимум
    private(set) var inSpeech = false
    private var silence = 0.0
    private var voicedFrames = 0
    var onFinal: (([Float]) -> Void)?

    let maxFrames = 14 * 1000 / 30                // длинную речь режем к 14 с (окно модели ~15 с)
    let endSilence = 0.7

    func feed(_ x: [Float]) {
        pending += x
        while pending.count >= frame {
            let f = Array(pending[0..<frame])
            pending.removeFirst(frame)
            step(f)
        }
    }

    private func step(_ f: [Float]) {
        var e: Float = 0
        for v in f { e += v * v }
        let rms = (e / Float(f.count)).squareRoot()
        recent.append(rms)
        if recent.count > 100 { recent.removeFirst(recent.count - 100) }
        // пол шума — минимум за 3 с: тихий собеседник не «съедается», ровный фон (кондиционер, музыка) не считается речью
        let noise = max(0.0003, recent.min() ?? 0.0003)
        let voiced = rms > max(0.0015, noise * 3)
        if !inSpeech {
            preroll += f
            if preroll.count > SR * 3 / 10 { preroll.removeFirst(preroll.count - SR * 3 / 10) }
            if voiced {
                inSpeech = true; utter = preroll + f; energies = [rms]; preroll = []; silence = 0; voicedFrames = 1
            }
            return
        }
        utter += f
        energies.append(rms)
        if voiced { silence = 0; voicedFrames += 1 } else { silence += 0.03 }
        if silence >= endSilence {
            emit(utter)
            inSpeech = false; utter = []; energies = []; silence = 0; voicedFrames = 0
        } else if energies.count >= maxFrames {
            // режем не по живому: в самом тихом месте последних 3 с, остаток — начало следующей фразы
            let from = max(1, energies.count - 100)
            var cut = from
            for i in from..<energies.count where energies[i] < energies[cut] { cut = i }
            let at = min(utter.count, cut * frame + (utter.count - energies.count * frame))
            emit(Array(utter[0..<at]))
            utter = Array(utter[at...]); energies = Array(energies[cut...]); voicedFrames = energies.count
        }
    }

    private func emit(_ seg: [Float]) {
        let enough = voicedFrames >= 10              // меньше ~0,3 с голоса — щелчок, не фраза
        dbg("конец фразы: \(String(format: "%.1f", Double(seg.count) / Double(SR))) с, голос \(enough)")
        if enough { onFinal?(seg) }
    }

    /// Текущая незаконченная фраза — для «живой» строки.
    func snapshot() -> [Float]? { inSpeech && utter.count > SR ? utter : nil }
}

// MARK: - конвейер: фразы → whisper → строки

final class Pipeline {
    let whisper = Whisper()
    private var seg = Segmenter()
    private let segQ = DispatchQueue(label: "seg")
    private let lock = NSLock()
    private var finals: [(UInt64, [Float])] = []
    private var generation: UInt64 = 0
    private var isPaused = false
    private var lastPartial = Date.distantPast
    private var file: FileHandle?
    private let fileLock = NSLock()
    private let recordsDirectory: String
    var onText: ((_ lines: [String], _ partial: String) -> Void)?
    private(set) var lines: [String] = []
    var paused: Bool {
        lock.lock(); defer { lock.unlock() }; return isPaused
    }

    init(recordsDirectory: String = RECORDS) {
        self.recordsDirectory = recordsDirectory
        bindSegmenter(to: 0)
        let t = Thread { [weak self] in self?.worker() }
        t.qualityOfService = .userInitiated
        t.start()
    }

    private func bindSegmenter(to source: UInt64) {
        seg.onFinal = { [weak self] audio in
            guard let self else { return }
            self.lock.lock(); defer { self.lock.unlock() }
            if self.generation == source && !self.isPaused { self.finals.append((source, audio)) }
        }
    }

    func active(_ source: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return generation == source && !isPaused
    }

    // Called on the main thread. Revoke the old token before dropping samples or changing files.
    func rotate(record mode: String? = nil, pause: Bool = false) -> UInt64 {
        lock.lock()
        generation &+= 1
        let source = generation
        isPaused = pause
        finals.removeAll()
        fileLock.lock()
        try? file?.close(); file = nil
        if let mode, !pause {
            try? FileManager.default.createDirectory(atPath: recordsDirectory, withIntermediateDirectories: true)
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH-mm-ss-SSS"
            let path = recordsDirectory + "/\(f.string(from: Date())) (\(mode)).txt"
            FileManager.default.createFile(atPath: path, contents: nil)
            file = FileHandle(forWritingAtPath: path)
        }
        fileLock.unlock()
        lock.unlock()
        segQ.sync {
            self.seg = Segmenter()
            self.bindSegmenter(to: source)
        }
        lines = []
        onText?([], "")
        return source
    }

    func feed(_ x: [Float], source: UInt64 = 0) {
        guard active(source) else { return }
        segQ.async { if self.active(source) { self.seg.feed(x) } }
    }

    // The generation and file are checked under the same lock order used by rotate.
    @discardableResult
    func acceptFinal(_ text: String, source: UInt64) -> Bool {
        guard !text.isEmpty else { return false }
        lock.lock()
        guard generation == source, !isPaused else { lock.unlock(); return false }
        fileLock.lock()
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        file?.write(Data("[\(f.string(from: Date()))] \(text)\n".utf8))
        fileLock.unlock()
        lock.unlock()
        DispatchQueue.main.async {
            guard self.active(source) else { return }
            self.lines.append(text)
            if self.lines.count > 50 { self.lines.removeFirst(self.lines.count - 50) }
            self.onText?(self.lines, "")
        }
        return true
    }

    /// Один рабочий поток: сперва законченные фразы, потом — свежий снимок текущей (не чаще раза в 1,2 с).
    private func worker() {
        while true {
            lock.lock()
            let fin = finals.isEmpty ? nil : finals.removeFirst()
            lock.unlock()
            if let (source, fin) = fin {
                let t0 = Date()
                let text = whisper.transcribe(fin) ?? ""
                dbg("финал \(String(format: "%.1f", Double(fin.count) / Double(SR))) с за \(String(format: "%.1f", Date().timeIntervalSince(t0))) с: «\(text)»")
                acceptFinal(text, source: source)
                continue
            }
            lock.lock(); let source = generation; lock.unlock()
            if active(source), Date().timeIntervalSince(lastPartial) > 1.2,
               let snap = segQ.sync(execute: { self.active(source) ? self.seg.snapshot() : nil }) {
                lastPartial = Date()
                let t0 = Date()
                let t = whisper.transcribe(snap, timeout: 8) ?? ""
                dbg("частичное \(String(format: "%.1f", Double(snap.count) / Double(SR))) с за \(String(format: "%.1f", Date().timeIntervalSince(t0))) с")
                lock.lock(); let stale = !finals.isEmpty; lock.unlock()   // фраза уже кончилась — не мигать устаревшим
                if !t.isEmpty && !stale {
                    DispatchQueue.main.async { if self.active(source) { self.onText?(self.lines, t) } }
                }
                continue
            }
            usleep(80_000)
        }
    }
}

// MARK: - источники звука

/// Перевод в 16 кГц моно Float32 любого входа.
final class Resampler {
    private var conv: AVAudioConverter?
    private var inFmt: AVAudioFormat?
    let outFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(SR), channels: 1, interleaved: false)!

    func convert(_ buf: AVAudioPCMBuffer) -> [Float] {
        if inFmt != buf.format { inFmt = buf.format; conv = AVAudioConverter(from: buf.format, to: outFmt) }
        guard let conv else { return [] }
        let cap = AVAudioFrameCount(Double(buf.frameLength) * Double(SR) / buf.format.sampleRate + 64)
        guard let out = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: cap) else { return [] }
        var fed = false
        var err: NSError?
        conv.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true; status.pointee = .haveData; return buf
        }
        guard let ch = out.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: ch[0], count: Int(out.frameLength)))
    }
}

final class MicSource {
    private let engine = AVAudioEngine()
    private let rs = Resampler()
    func start(_ sink: @escaping ([Float]) -> Void) -> Bool {
        let input = engine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        guard fmt.sampleRate > 0 else { log("микрофон: нет входа"); return false }
        input.installTap(onBus: 0, bufferSize: 4096, format: fmt) { [rs] buf, _ in sink(rs.convert(buf)) }
        do { try engine.start(); return true }
        catch {
            input.removeTap(onBus: 0)
            engine.stop()
            log("микрофон не стартовал: \(error)")
            return false
        }
    }
    func stop() { engine.inputNode.removeTap(onBus: 0); engine.stop() }
}

final class SystemSource: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private var sink: (([Float]) -> Void)?
    private let q = DispatchQueue(label: "sck")
    private var stopped = false  // main queue only
    private var starting = false // main queue only

    func start(_ sink: @escaping ([Float]) -> Void, done: @escaping (String?) -> Void) {
        self.sink = sink
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, error in
            DispatchQueue.main.async {
                guard !self.stopped else { return }
                guard let display = content?.displays.first else {
                    done("нет доступа к звуку мака: разреши «Субтитрам» Запись экрана и звука в Настройках → Конфиденциальность, потом перезапусти")
                    log("SCK: \(String(describing: error))")
                    return
                }
                let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
                let cfg = SCStreamConfiguration()
                cfg.capturesAudio = true
                cfg.sampleRate = SR
                cfg.channelCount = 1
                cfg.excludesCurrentProcessAudio = true
                cfg.width = 64; cfg.height = 36                       // картинка не нужна — минимальная
                cfg.minimumFrameInterval = CMTime(value: 1, timescale: 1)
                cfg.queueDepth = 3
                let s = SCStream(filter: filter, configuration: cfg, delegate: self)
                do {
                    try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: self.q)
                    try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.q)
                } catch { done("SCK: \(error.localizedDescription)"); return }
                self.stream = s
                self.starting = true
                s.startCapture { err in
                    DispatchQueue.main.async {
                        self.starting = false
                        if self.stopped {
                            if err == nil { s.stopCapture(completionHandler: nil) }
                            return
                        }
                        if let err { self.stream = nil; done("звук мака не пошёл: \(err.localizedDescription)") }
                        else { done(nil) }
                    }
                }
            }
        }
    }

    func stop() {
        stopped = true
        if !starting { stream?.stopCapture(completionHandler: nil) }
        stream = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, let sink, let fd = CMSampleBufferGetFormatDescription(sb),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd)?.pointee else { return }
        var abl = AudioBufferList()
        var block: CMBlockBuffer?
        let st = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sb, bufferListSizeNeededOut: nil, bufferListOut: &abl, bufferListSize: MemoryLayout<AudioBufferList>.size,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: &block)
        guard st == noErr, let data = abl.mBuffers.mData else { return }
        let n = Int(abl.mBuffers.mDataByteSize) / MemoryLayout<Float>.size
        var x = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: n))
        let ch = Int(asbd.mChannelsPerFrame)
        if ch > 1 && (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0 {
            x = stride(from: 0, to: x.count, by: ch).map { x[$0] }
        }
        if Int(asbd.mSampleRate) != SR && asbd.mSampleRate > 0 {      // запасной ресемплинг
            let ratio = asbd.mSampleRate / Double(SR)
            let m = Int(Double(x.count) / ratio)
            x = (0..<m).map { x[min(x.count - 1, Int(Double($0) * ratio))] }
        }
        sink(x)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { log("SCK остановлен: \(error.localizedDescription)") }
}

// MARK: - окно субтитров

final class CaptionPanel: NSPanel {
    let label = NSTextField(wrappingLabelWithString: "")
    var fontSize: CGFloat = UserDefaults.standard.object(forKey: "font") as? CGFloat ?? 30 {
        didSet { UserDefaults.standard.set(fontSize, forKey: "font"); layoutForFont(); render(lastLines, lastPartial) }
    }
    private var lastLines: [String] = []
    private var lastPartial = ""
    var status = "" { didSet { render(lastLines, lastPartial) } }

    init() {
        let scr = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let w = min(1180, scr.width * 0.72)
        super.init(contentRect: NSRect(x: scr.midX - w / 2, y: scr.minY + 70, width: w, height: 150),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = NSColor(calibratedWhite: 0.05, alpha: 0.78)   // фон окном, не слоем (CALayer из кода не красится)
        hasShadow = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        label.textColor = .white
        label.maximumNumberOfLines = 0
        label.isSelectable = false
        label.translatesAutoresizingMaskIntoConstraints = false
        contentView?.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: contentView!.leadingAnchor, constant: 22),
            label.trailingAnchor.constraint(equalTo: contentView!.trailingAnchor, constant: -22),
            label.bottomAnchor.constraint(equalTo: contentView!.bottomAnchor, constant: -14),
        ])
        setFrameAutosaveName("subtitry.panel")
        layoutForFont()
    }

    private func layoutForFont() {
        var f = frame
        let h = fontSize * 1.32 * 3 + 30
        f.origin.y += f.height - h; f.size.height = h
        if f.origin.y < 0 { f.origin.y = 40 }
        setFrame(f, display: true)
    }

    /// Последние законченные фразы — приглушённо, текущая — ярко; влезает в три строки.
    func render(_ lines: [String], _ partial: String) {
        lastLines = lines; lastPartial = partial
        let perLine = max(20, Int((frame.width - 44) / (fontSize * 0.52)))
        let budget = perLine * 3
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let out = NSMutableAttributedString()
        if lines.isEmpty && partial.isEmpty {
            out.append(NSAttributedString(string: status.isEmpty ? "Слушаю…" : status,
                                          attributes: [.font: NSFont.systemFont(ofSize: fontSize * 0.7), .foregroundColor: NSColor(white: 0.7, alpha: 1)]))
            label.attributedStringValue = out
            return
        }
        var tail = partial
        var prev = ""
        for l in lines.reversed() {
            if prev.count + l.count + tail.count + 1 > budget { break }
            prev = l + (prev.isEmpty ? "" : " " + prev)
        }
        if prev.isEmpty, let last = lines.last, partial.isEmpty { prev = String(last.suffix(budget)) }
        if tail.count > budget { tail = "…" + tail.suffix(budget - 1) }
        out.append(NSAttributedString(string: prev, attributes: [.font: font, .foregroundColor: NSColor(white: partial.isEmpty ? 1 : 0.62, alpha: 1)]))
        if !tail.isEmpty {
            out.append(NSAttributedString(string: (prev.isEmpty ? "" : " ") + tail, attributes: [.font: font, .foregroundColor: NSColor.white]))
        }
        label.attributedStringValue = out
    }

    override var canBecomeKey: Bool { false }
}

// MARK: - приложение

enum Mode: String { case call = "звонок", near = "рядом" }

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let pipe = Pipeline()
    let panel = CaptionPanel()
    var item: NSStatusItem!
    var mic: MicSource?
    var sys: SystemSource?
    var mode: Mode = Mode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .call

    func applicationDidFinishLaunching(_ n: Notification) {
        try? FileManager.default.createDirectory(atPath: APP_DIR, withIntermediateDirectories: true)
        pipe.whisper.language = UserDefaults.standard.string(forKey: "lang") ?? "ru"
        pipe.onText = { [weak self] lines, partial in self?.panel.render(lines, partial) }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "💬"
        let menu = NSMenu(); menu.delegate = self; item.menu = menu
        panel.status = "Поднимаю модель распознавания…"
        panel.orderFrontRegardless()
        DispatchQueue.global().async {
            let ok = self.pipe.whisper.ensure()
            DispatchQueue.main.async {
                if ok { self.startSource() } else { self.panel.status = "Модель не поднялась — см. Library/Application Support/Subtitry/subtitry.log" }
            }
        }
    }

    func applicationWillTerminate(_ n: Notification) { _ = pipe.rotate(pause: true); stopSource(); pipe.whisper.stop() }

    private var recording = false
    @objc func toggleRecording() {
        recording.toggle()
        if !pipe.paused { startSource() }
    }

    func startSource() {
        let source = pipe.rotate(record: recording ? mode.rawValue : nil)
        stopSource()
        let sink: ([Float]) -> Void = { [weak self] x in self?.pipe.feed(x, source: source) }
        switch mode {
        case .near:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async {
                    guard self.pipe.active(source) else { return }
                    guard granted else { self.panel.status = "Нет доступа к микрофону: Настройки → Конфиденциальность → Микрофон → Субтитры"; return }
                    let m = MicSource()
                    if m.start(sink) { self.mic = m; self.panel.status = "Рядом: слушаю микрофон…" } else { self.panel.status = "Микрофон не запустился" }
                }
            }
        case .call:
            let s = SystemSource()
            sys = s
            s.start(sink) { err in
                DispatchQueue.main.async {
                    guard self.pipe.active(source) else { return }
                    self.panel.status = err ?? "Звонок: слушаю звук мака…"
                }
            }
        }
    }

    func stopSource() { mic?.stop(); mic = nil; sys?.stop(); sys = nil }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ t: String, _ sel: Selector, on: Bool = false, key: String = "") {
            let i = NSMenuItem(title: t, action: sel, keyEquivalent: key); i.target = self; i.state = on ? .on : .off; menu.addItem(i)
        }
        add("Звонок — звук мака", #selector(setCall), on: mode == .call)
        add("Рядом — микрофон", #selector(setNear), on: mode == .near)
        menu.addItem(.separator())
        add(pipe.paused ? "Продолжить" : "Пауза", #selector(togglePause))
        add(panel.isVisible ? "Спрятать окно" : "Показать окно", #selector(toggleWindow))
        add("Крупнее", #selector(bigger), key: "+")
        add("Мельче", #selector(smaller), key: "-")
        let lang = pipe.whisper.language
        add("Язык: русский", #selector(langRu), on: lang == "ru")
        add("Язык: английский", #selector(langEn), on: lang == "en")
        add("Язык: определять сам", #selector(langAuto), on: lang == "auto")
        menu.addItem(.separator())
        add("Сохранять текст разговора", #selector(toggleRecording), on: recording)
        add("Открыть записи разговоров", #selector(openRecords))
        add("Выйти", #selector(quit), key: "q")
    }

    @objc func setCall() { mode = .call; UserDefaults.standard.set(mode.rawValue, forKey: "mode"); if !pipe.paused { startSource() } }
    @objc func setNear() { mode = .near; UserDefaults.standard.set(mode.rawValue, forKey: "mode"); if !pipe.paused { startSource() } }
    @objc func togglePause() {
        if pipe.paused { startSource() }
        else { _ = pipe.rotate(pause: true); stopSource(); panel.status = "Пауза" }
    }
    @objc func toggleWindow() { if panel.isVisible { panel.orderOut(nil) } else { panel.orderFrontRegardless() } }
    @objc func bigger() { panel.fontSize = min(64, panel.fontSize + 4) }
    @objc func smaller() { panel.fontSize = max(16, panel.fontSize - 4) }
    func setLang(_ l: String) { pipe.whisper.language = l; UserDefaults.standard.set(l, forKey: "lang") }
    @objc func langRu() { setLang("ru") }
    @objc func langEn() { setLang("en") }
    @objc func langAuto() { setLang("auto") }
    @objc func openRecords() {
        try? FileManager.default.createDirectory(atPath: RECORDS, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: RECORDS))
    }
    @objc func quit() { NSApp.terminate(nil) }
}

// MARK: - самопроверка на файле

func selftest(_ path: String, show: Bool) {
    DEBUG = true
    let p = Pipeline()
    var panel: CaptionPanel?
    if show { panel = CaptionPanel(); panel?.orderFrontRegardless() }
    var finals = 0
    p.onText = { lines, partial in
        if partial.isEmpty { finals = lines.count; print("✔︎ \(lines.last ?? "")") } else { print("… \(partial)") }
        panel?.render(lines, partial)
    }
    let t0 = Date()
    guard p.whisper.ensure() else { print("модель не поднялась"); exit(2) }
    print("модель готова за \(String(format: "%.1f", Date().timeIntervalSince(t0))) с")
    guard let f = try? AVAudioFile(forReading: URL(fileURLWithPath: path)),
          let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)) else { print("не читается \(path)"); exit(2) }
    try? f.read(into: buf)
    let x = Resampler().convert(buf)
    print("звук: \(String(format: "%.1f", Double(x.count) / Double(SR))) с")
    DispatchQueue.global().async {
        let chunk = SR / 10
        var i = 0
        while i < x.count {                                  // в реальном времени, как с живого звука
            p.feed(Array(x[i..<min(x.count, i + chunk)])); i += chunk
            usleep(100_000)
        }
        p.feed([Float](repeating: 0, count: SR * 2))          // хвост тишины — закрыть последнюю фразу
        sleep(45)
        DispatchQueue.main.async {
            print("распознано фраз: \(finals)")
            if let i = args.firstIndex(of: "--png"), i + 1 < args.count {      // картинка окна без показа на экране
                let pn = panel ?? CaptionPanel()
                pn.render(p.lines.dropLast().map { $0 }, p.lines.last ?? "")
                let v = pn.contentView!
                if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    let img = NSImage(size: v.bounds.size)
                    img.lockFocus()
                    NSColor(calibratedWhite: 0.05, alpha: 1).setFill(); v.bounds.fill()
                    rep.draw(in: v.bounds)
                    img.unlockFocus()
                    if let tiff = img.tiffRepresentation, let b = NSBitmapImageRep(data: tiff), let png = b.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: args[i + 1]))
                    }
                }
            }
            p.whisper.stop()
            exit(finals > 0 ? 0 : 3)
        }
    }
}

// Deterministic regression: no audio device or recognizer is started.
func testSourceIsolation() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let p = Pipeline(recordsDirectory: root.path)
    let call = p.rotate(record: "call")
    let latePermission = { p.active(call) }
    precondition(latePermission())
    precondition(p.acceptFinal("first source", source: call))
    let near = p.rotate(record: "near")
    precondition(!latePermission())
    p.feed([0.2], source: call)
    precondition(!p.acceptFinal("stale source", source: call))
    precondition(p.acceptFinal("second source", source: near))
    let paused = p.rotate(pause: true)
    precondition(!p.active(near) && !p.active(paused))
    precondition(!p.acceptFinal("after pause", source: near))
    var files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
    let callFile = files.first { $0.lastPathComponent.hasSuffix("(call).txt") }!
    let nearFile = files.first { $0.lastPathComponent.hasSuffix("(near).txt") }!
    let first = try String(contentsOf: callFile, encoding: .utf8)
    let second = try String(contentsOf: nearFile, encoding: .utf8)
    precondition(first.contains("first source") && !first.contains("second source"))
    precondition(second.contains("second source") && !second.contains("stale") && !second.contains("after pause"))
    let resumed = p.rotate()
    precondition(p.acceptFinal("recording disabled", source: resumed))
    files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
    precondition(files.count == 2)
    print("Source isolation: stale callbacks, transcript routing, pause and opt-out passed")
}

// MARK: - запуск

let args = CommandLine.arguments
if args.contains("--test-source-isolation") {
    do { try testSourceIsolation(); exit(0) }
    catch { fputs("\(error)\n", stderr); exit(1) }
}
let app = NSApplication.shared
if args.contains("--uitest") {      // собрать меню и окно, ничего не показывая и не слушая
    app.setActivationPolicy(.prohibited)
    let a = App()
    let m = NSMenu()
    a.menuNeedsUpdate(m)
    print("меню: " + m.items.map { $0.isSeparatorItem ? "—" : $0.title + ($0.state == .on ? " ✓" : "") }.joined(separator: " | "))
    a.panel.render(["Первая фраза собеседника."], "Вторая, ещё звучит")
    a.panel.status = "Слушаю…"
    a.bigger(); a.smaller()
    print("окно: \(Int(a.panel.frame.width))×\(Int(a.panel.frame.height)), шрифт \(Int(a.panel.fontSize)), видно: \(a.panel.isVisible)")
    print("текст: \(a.panel.label.stringValue)")
    exit(0)
}
if let i = args.firstIndex(of: "--selftest"), i + 1 < args.count {
    app.setActivationPolicy(.accessory)
    selftest(args[i + 1], show: args.contains("--show"))
    app.run()
} else {
    let delegate = App()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
