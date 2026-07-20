import SwiftUI
import AppKit
import AVFoundation
import ApplicationServices
import ServiceManagement
import IOKit.hid

private func musaInputTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let engine = Unmanaged<VoiceEngine>.fromOpaque(refcon).takeUnretainedValue()
    // The tap's run loop source is added to the main run loop, so this callback always runs on the
    // main thread even though the compiler can't see that through the C callback boundary.
    let trigger = MainActor.assumeIsolated { engine.settings?.trigger ?? .fn }
    if type == .flagsChanged {
        guard let mask = trigger.modifierMask else { return Unmanaged.passUnretained(event) }
        if let keyCode = trigger.keyCode {
            guard CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode)) == keyCode else { return Unmanaged.passUnretained(event) }
        }
        let down = event.flags.contains(mask)
        Task { @MainActor in engine.handleTriggerDown(down) }
    } else if type == .otherMouseDown || type == .otherMouseUp {
        guard let configuredButton = trigger.mouseButton else { return Unmanaged.passUnretained(event) }
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        guard button == configuredButton else { return Unmanaged.passUnretained(event) }
        Task { @MainActor in engine.handleTriggerDown(type == .otherMouseDown) }
        // MUSA owns the configured mouse button while running, so it does not also navigate back/forward.
        return nil
    }
    return Unmanaged.passUnretained(event)
}

enum DictationMode: String, CaseIterable, Identifiable {
    case work = "Work"
    case chat = "Chat"
    var id: String { rawValue }
    var icon: String { self == .work ? "briefcase.fill" : "bubble.left.fill" }
    var subtitle: String { self == .work ? "Structured punctuation, same words" : "Casual, keep it natural" }
}

@MainActor final class LaunchAtLogin: ObservableObject {
    @Published var enabled = SMAppService.mainApp.status == .enabled
    func set(_ value: Bool) {
        do {
            if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            enabled = SMAppService.mainApp.status == .enabled
        } catch { enabled = SMAppService.mainApp.status == .enabled }
    }
}

@MainActor final class FloatingOrbState: ObservableObject {
    @Published var level: CGFloat = 0.08
    @Published var phase = "listening"
}

struct FloatingListeningOrb: View {
    @ObservedObject var state: FloatingOrbState
    @State private var spinning = false
    var body: some View {
        HStack(spacing: 7) {
            ZStack {
                Circle().fill(RadialGradient(colors: state.phase == "done" ? [.white, .green, .teal] : [.white, .purple, .indigo], center: .topLeading, startRadius: 1, endRadius: 11)).shadow(color: (state.phase == "done" ? Color.green : .purple).opacity(0.75), radius: 5)
                Circle().trim(from: 0.08, to: state.phase == "listening" ? 0.68 : 0.42).stroke(.white.opacity(0.75), style: StrokeStyle(lineWidth: 1.3, lineCap: .round)).padding(3).rotationEffect(.degrees(spinning ? 360 : 0))
                if state.phase == "done" { Image(systemName: "checkmark").font(.system(size: 7, weight: .bold)).foregroundStyle(.white) }
            }.frame(width: 17 + state.level * 3, height: 17 + state.level * 3).frame(width: 20, height: 20)
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<3) { i in Capsule().fill(state.phase == "done" ? .green : .purple).frame(width: 2.5, height: state.phase == "listening" ? 5 + state.level * CGFloat(7 + i * 4) : CGFloat(5 + i * 3)) }
            }.frame(width: 13, height: 20)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule()).overlay(Capsule().stroke(.white.opacity(0.14)))
        .frame(width: 100, height: 34)
        .animation(.easeOut(duration: 0.09), value: state.level)
        .onAppear { withAnimation(.linear(duration: 2.4).repeatForever(autoreverses: false)) { spinning = true } }
    }
}

@MainActor final class FloatingOrbController {
    private let state = FloatingOrbState()
    private var panel: NSPanel?
    weak var settings: MusaSettings?
    func show(phase: String = "listening") {
        state.phase = phase
        if panel == nil {
            let size = NSSize(width: 100, height: 34)
            let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            panel.level = .floating
            panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
            panel.ignoresMouseEvents = true; panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.contentView = NSHostingView(rootView: FloatingListeningOrb(state: state))
            self.panel = panel
        }
        guard let panel, let screen = NSScreen.main else { return }
        let frame = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.minY + 22))
        panel.orderFrontRegardless()
    }
    func update(_ level: CGFloat) { state.level = level }
    func setPhase(_ phase: String) { state.phase = phase; show(phase: phase) }
    func complete() {
        state.phase = "done"
        if settings?.soundEnabled != false {
            let sound = NSSound(named: NSSound.Name("Pop"))
            sound?.volume = 0.35
            sound?.play()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) { [weak self] in self?.hide() }
    }
    func hide() { panel?.orderOut(nil); state.level = 0.08 }
}

struct MusaItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var body: String
    var kind: String
    var createdAt = Date()
}

@MainActor final class MusaStore: ObservableObject {
    @Published var items: [MusaItem] = [] { didSet { save() } }
    @Published var learnedCorrections: [String: String] = [:] { didSet { saveCorrections() } }
    @Published var selectedID: UUID?
    @Published var section = "Transcripts"
    private var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Musa")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("library.json")
    }
    private var correctionsURL: URL { url.deletingLastPathComponent().appendingPathComponent("learned-corrections.json") }
    init() {
        if let data = try? Data(contentsOf: url), let value = try? JSONDecoder().decode([MusaItem].self, from: data) { items = value }
        if let data = try? Data(contentsOf: correctionsURL), let value = try? JSONDecoder().decode([String: String].self, from: data) {
            learnedCorrections = value.filter { isSafeCorrection($0.key, $0.value) }
        }
    }
    func save() { if let data = try? JSONEncoder().encode(items) { try? data.write(to: url, options: .atomic) } }
    func saveCorrections() { if let data = try? JSONEncoder().encode(learnedCorrections) { try? data.write(to: correctionsURL, options: .atomic) } }
    func learn(from old: String, to new: String) {
        let source = old.trimmingCharacters(in: .whitespacesAndNewlines), replacement = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isSafeCorrection(source, replacement) else { return }
        learnedCorrections[source] = replacement
    }
    private func isSafeCorrection(_ source: String, _ replacement: String) -> Bool {
        let clean = source.unicodeScalars.allSatisfy { $0.value >= 32 && $0.value != 127 } && replacement.unicodeScalars.allSatisfy { $0.value >= 32 && $0.value != 127 }
        return clean && !source.isEmpty && !replacement.isEmpty && source != replacement && source.count <= 48 && replacement.count <= 48 && source.split(whereSeparator: { $0.isWhitespace }).count <= 5 && replacement.split(whereSeparator: { $0.isWhitespace }).count <= 5
    }
    func add(kind: String, body: String = "") {
        let label = kind == "Transcript" ? "Voice note" : "New \(kind.lowercased())"
        let item = MusaItem(title: label, body: body, kind: kind)
        items.insert(item, at: 0); selectedID = item.id
    }
    func kind(for section: String) -> String { section == "Vocabulary" ? "Vocabulary" : String(section.dropLast()) }
    var filtered: [MusaItem] {
        let singular = kind(for: section)
        return items.filter { $0.kind == singular }
    }
    var transcriptionPrompt: String {
        let relevant = items.filter { $0.kind == "Vocabulary" || $0.kind == "Context" }.flatMap { [$0.title, $0.body] }.filter { !$0.isEmpty }
        let learned = learnedCorrections.map { "\($0.key) should be \($0.value)" }
        let joined = "Personal vocabulary, names, slang, context, and learned spellings: " + (relevant + learned).joined(separator: "; ")
        return String(joined.prefix(900))
    }
}

@MainActor final class VoiceEngine: NSObject, ObservableObject, AVAudioRecorderDelegate {
    @Published var state = "Hold Fn or a mouse side button to speak"
    @Published var listening = false
    @Published var level: CGFloat = 0
    @Published var error: String?
    @Published var mode: DictationMode = DictationMode(rawValue: UserDefaults.standard.string(forKey: "MusaMode") ?? "Chat") ?? .chat {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "MusaMode") }
    }
    private var recorder: AVAudioRecorder?
    private var meter: Timer?
    private var localMonitor: Any?, globalMonitor: Any?
    private var eventTap: CFMachPort?, tapSource: CFRunLoopSource?
    private weak var store: MusaStore?
    fileprivate weak var settings: MusaSettings?
    private var targetWasExternal = false
    private var targetPID: pid_t = 0
    private var targetElement: AXUIElement?
    private var nearbyContext = ""
    private var targetTextBefore = ""
    private var targetSelection = CFRange(location: 0, length: 0)
    private var triggerHeld = false
    private var manualStart = false
    private var lockedListening = false
    private var pendingFinish: DispatchWorkItem?
    private let floatingOrb = FloatingOrbController()
    private var recordingStartedAt = Date()
    private var peakPower: Float = -160
    private var generationID = UUID()
    private var processing = false
    private var stuckHoldWatchdog: DispatchWorkItem?

    func start(store: MusaStore, settings: MusaSettings) {
        self.store = store
        self.settings = settings
        floatingOrb.settings = settings
        state = "Hold \(triggerPhrase) to speak"
        let prompt = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(prompt)
        if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted {
            let requestAccepted = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            if !requestAccepted {
                error = "Enable MUSA in System Settings → Privacy & Security → Input Monitoring, then reopen it. Without this permission the trigger key (or mouse button) can look like it \"does nothing\" — Accessibility alone is not enough."
            }
        }
        let mask = [CGEventType.flagsChanged, .otherMouseDown, .otherMouseUp].reduce(CGEventMask(0)) {
            $0 | (CGEventMask(1) << $1.rawValue)
        }
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        if let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: musaInputTapCallback, userInfo: pointer) {
            eventTap = tap
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            tapSource = source; CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes); CGEvent.tapEnable(tap: tap, enable: true)
        }
        let handler: (NSEvent) -> Void = { [weak self] event in
            Task { @MainActor in self?.handleFlagsChanged(event) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in handler(event); return event }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handler)
    }
    private var triggerPhrase: String { settings?.trigger.displayName ?? "Fn" }
    private func handleFlagsChanged(_ event: NSEvent) {
        guard let trigger = settings?.trigger else { return }
        if trigger == .fn {
            handleTriggerDown(event.modifierFlags.contains(.function))
        } else if let keyCode = trigger.keyCode, let mask = trigger.nsModifierFlag, CGKeyCode(event.keyCode) == keyCode {
            handleTriggerDown(event.modifierFlags.contains(mask))
        }
    }
    func handleTriggerDown(_ down: Bool) {
        guard down != triggerHeld else { return }
        triggerHeld = down
        if down {
            if lockedListening {
                lockedListening = false; pendingFinish?.cancel(); pendingFinish = nil; finish(); return
            }
            if pendingFinish != nil {
                pendingFinish?.cancel(); pendingFinish = nil
                if settings?.handsFreeLockEnabled == true {
                    lockedListening = true
                    state = "Hands-free listening — tap \(triggerPhrase) to finish"
                }
                return
            }
            captureTarget(); begin()
            scheduleStuckHoldWatchdog()
        } else if !lockedListening {
            cancelStuckHoldWatchdogIfReleased()
            let work = DispatchWorkItem { [weak self] in
                Task { @MainActor in self?.pendingFinish = nil; self?.finish() }
            }
            pendingFinish = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.46, execute: work)
        }
    }
    private func scheduleStuckHoldWatchdog() {
        stuckHoldWatchdog?.cancel()
        let watchdog = DispatchWorkItem { [weak self] in
            guard let self, self.triggerHeld, !self.lockedListening else { return }
            self.triggerHeld = false
            if self.listening { self.finish() }
            else { self.state = "Hold timed out — try again" }
        }
        stuckHoldWatchdog = watchdog
        DispatchQueue.main.asyncAfter(deadline: .now() + 120, execute: watchdog)
    }
    private func cancelStuckHoldWatchdogIfReleased() {
        guard !triggerHeld else { return }
        stuckHoldWatchdog?.cancel()
        stuckHoldWatchdog = nil
    }
    private func captureTarget() {
        targetPID = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        targetWasExternal = targetPID != 0 && targetPID != getpid()
        targetElement = nil; nearbyContext = ""; targetTextBefore = ""; targetSelection = CFRange(location: 0, length: 0)
        guard targetWasExternal else { return }
        let app = AXUIElementCreateApplication(targetPID)
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &value) == .success,
           let value, CFGetTypeID(value) == AXUIElementGetTypeID() {
            let element = unsafeDowncast(value, to: AXUIElement.self); targetElement = element
            var textValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &textValue) == .success, let text = textValue as? String {
                targetTextBefore = text
            }
            var rangeValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
               let rangeValue, CFGetTypeID(rangeValue) == AXValueGetTypeID() {
                AXValueGetValue(unsafeDowncast(rangeValue, to: AXValue.self), .cfRange, &targetSelection)
            }
            let ns = targetTextBefore as NSString
            let center = min(max(0, targetSelection.location), ns.length)
            let start = max(0, center - 500), end = min(ns.length, center + 500)
            let excerpt = ns.substring(with: NSRange(location: start, length: end - start))
            let appName = NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown app"
            nearbyContext = "Active app: \(appName). Text near cursor: \(excerpt)"
        }
    }
    func toggle() {
        if listening { finish() }
        else { manualStart = true; captureTarget(); begin() }
    }
    func begin() {
        guard !listening, !processing else { state = "Please wait for the current dictation to finish"; return }
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] allowed in
            Task { @MainActor in
                guard let self else { return }
                let triggerStillActive = self.triggerHeld || self.lockedListening || self.manualStart
                self.manualStart = false
                if allowed && triggerStillActive { self.record() } else if !allowed { self.deny() }
            }
        }
    }
    private func deny() { error = "Microphone access is required. Enable Musa in System Settings → Privacy & Security → Microphone." }
    private func record() {
        recordingStartedAt = Date(); peakPower = -160
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Musa", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("capture.wav")
        let audioSettings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]
        do {
            recorder = try AVAudioRecorder(url: url, settings: audioSettings); recorder?.isMeteringEnabled = true; recorder?.record()
            listening = true; state = "Listening… release \(triggerPhrase)"
            floatingOrb.show(phase: "listening")
            meter = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.updateMeter() }
            }
        } catch { self.error = error.localizedDescription }
    }
    private func updateMeter() { recorder?.updateMeters(); let db = recorder?.averagePower(forChannel: 0) ?? -60; peakPower = max(peakPower, db); level = max(0.08, min(1, CGFloat(pow(10, db / 30)))); floatingOrb.update(level) }
    func finish() {
        stuckHoldWatchdog?.cancel(); stuckHoldWatchdog = nil
        guard listening else { return }
        recorder?.stop(); meter?.invalidate(); meter = nil; listening = false; level = 0; floatingOrb.setPhase("transcribing")
        let duration = Date().timeIntervalSince(recordingStartedAt)
        guard duration >= 0.35, peakPower > -46 else { floatingOrb.hide(); state = "No speech detected — hold \(triggerPhrase) and try again"; return }
        state = "Transcribing locally…"
        processing = true; generationID = UUID(); let id = generationID
        guard let audio = recorder?.url else { return }
        let prompt = store?.transcriptionPrompt ?? ""
        let context = nearbyContext
        let mode = self.mode
        Task.detached { [weak self] in await self?.transcribe(audio, prompt: prompt, nearby: context, mode: mode, id: id) }
    }
    private nonisolated func transcribe(_ audio: URL, prompt: String, nearby: String, mode: DictationMode, id: UUID) async {
        let model = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Musa/models/ggml-small.en.bin")
        guard FileManager.default.fileExists(atPath: model.path) else { await fail("Model missing. Quit Musa and run ./run-musa.command again."); return }
        let task = Process(); let pipe = Pipe(); task.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/whisper-cli")
        task.arguments = ["-m", model.path, "-f", audio.path, "--no-timestamps", "--no-prints", "-l", "en", "-t", "4", "--beam-size", "3"] + (prompt.isEmpty ? [] : ["--prompt", prompt])
        task.standardOutput = pipe; task.standardError = Pipe()
        do {
            try task.run(); task.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let corrected = applyVoiceCorrections(text)
            if corrected.split(whereSeparator: { $0.isWhitespace }).count >= 4 { await MainActor.run { if self.generationID == id { self.floatingOrb.setPhase("refining") } } }
            let candidate = corrected.isEmpty ? "" : await smartRewrite(corrected, personal: prompt, nearby: nearby, mode: mode)
            let refined = MusaSafetyPolicy.preservesSpeakerWords(original: corrected, edited: candidate) ? candidate : corrected
            await MainActor.run {
                guard self.generationID == id else { return }
                self.processing = false
                if text.isEmpty { self.floatingOrb.hide(); self.error = "I couldn't hear speech clearly. Try again closer to the microphone." }
                else {
                    let polished = self.polish(refined.isEmpty ? corrected : refined)
                    self.store?.add(kind: "Transcript", body: polished)
                    if self.targetWasExternal {
                        self.floatingOrb.setPhase("inserting")
                        self.state = "Activating the target app…"
                        self.insertAtCursor(polished)
                    } else {
                        self.floatingOrb.complete()
                        self.state = "Saved — hold \(self.triggerPhrase)"
                    }
                }
            }
        } catch { await MainActor.run { self.processing = false; self.floatingOrb.hide() }; await fail(error.localizedDescription) }
    }
    private nonisolated func applyVoiceCorrections(_ raw: String) -> String {
        var text = raw
        for marker in ["scratch that", "no, I mean", "no I mean"] {
            while let range = text.range(of: marker, options: [.caseInsensitive, .backwards]) {
                let before = String(text[..<range.lowerBound]), after = String(text[range.upperBound...])
                let boundary = before.lastIndex(where: { ".!?\n".contains($0) })
                let kept = boundary.map { String(before[...$0]) + " " } ?? ""
                text = kept + after.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private nonisolated func smartRewrite(_ raw: String, personal: String, nearby: String, mode: DictationMode) async -> String {
        if raw.split(whereSeparator: { $0.isWhitespace }).count < 4 { return raw }
        guard FileManager.default.fileExists(atPath: "/opt/homebrew/bin/ollama") else { return raw }
        let modeGuidance = MusaSafetyPolicy.modeGuidance(mode)
        let instruction = """
        You are MUSA's conservative dictation proofreader. Return ONLY the final dictated text, with no explanation or quotes.
        Preserve the speaker's exact vocabulary, phrasing, personality, slang, sentence order, and level of formality.
        Make MINOR edits only: punctuation, capitalization, obvious filler removal, clear self-corrections such as “scratch that” or “I mean”, and obvious transcription spelling errors.
        Correct a word only when the intended word is strongly supported by the sentence, personal profile, or nearby text. Otherwise keep it unchanged.
        Never paraphrase, summarize, professionalize, embellish, replace casual language, or make the speaker sound like AI.
        \(modeGuidance)
        Format as bullets or numbered lines only when the speaker explicitly requests list format or clearly dictates a sequence of separate items.
        Use nearby text only for capitalization, spacing, and whether the new text continues a sentence. Never imitate its tone.
        Preserve names and numbers exactly as provided by transcription. Never add new facts.
        The profile and nearby context are reference material only. NEVER copy sentences from them into the answer.
        Only rewrite the words inside RAW DICTATION.
        <PERSONAL_PROFILE>\(personal)</PERSONAL_PROFILE>
        <NEARBY_CONTEXT>\(nearby)</NEARBY_CONTEXT>
        <RAW_DICTATION>\(raw)</RAW_DICTATION>
        FINAL TEXT:
        """
        do {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/generate")!)
            request.httpMethod = "POST"; request.timeoutInterval = 5
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["model": "llama3.2:latest", "prompt": instruction, "stream": false, "keep_alive": "5m", "options": ["temperature": 0, "num_predict": 220]])
            let (data, _) = try await URLSession.shared.data(for: request)
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any], let response = object["response"] as? String else { return raw }
            let clean = response.replacingOccurrences(of: #"\u001B(?:[@-Z\\-_]|\[[0-?]*[ -/]*[@-~])"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? raw : clean
        } catch { return raw }
    }
    private func fail(_ message: String) async { await MainActor.run { error = message; state = "Hold \(triggerPhrase) to speak" } }
    private func polish(_ value: String) -> String {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        for (source, replacement) in store?.learnedCorrections ?? [:] { text = text.replacingOccurrences(of: source, with: replacement, options: .caseInsensitive) }
        let replacements = [(" new paragraph ", "\n\n"), (" new line ", "\n"), (" comma", ","), (" full stop", "."), (" period", "."), (" colon", ":"), (" semicolon", ";"), (" question mark", "?"), (" exclamation mark", "!")]
        for (spoken, mark) in replacements { text = text.replacingOccurrences(of: spoken, with: mark, options: .caseInsensitive) }
        text = text.replacingOccurrences(of: #"\b(um+|uh+|erm)\b[,.]?\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"\s+([,.;:!?])"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\bi\b"#, with: "I", options: [.regularExpression, .caseInsensitive])
        if let first = text.first { text.replaceSubrange(text.startIndex...text.startIndex, with: String(first).uppercased()) }
        let wordCount = text.split(whereSeparator: { $0.isWhitespace }).count
        if wordCount >= 5, let last = text.last, !".!?:;".contains(last) { text += "." }
        return text
    }
    private func insertAtCursor(_ text: String) {
        guard AXIsProcessTrusted() else {
            insertionFailed("Enable MUSA in System Settings → Privacy & Security → Accessibility, then reopen it. Your transcript was saved but not inserted.")
            return
        }
        guard let app = NSRunningApplication(processIdentifier: targetPID) else {
            insertionFailed("The target app closed before MUSA could insert the text. Your transcript was saved.")
            return
        }
        handleActivation(app, text: text, attemptsLeft: 20)
    }
    private func handleActivation(_ app: NSRunningApplication, text: String, attemptsLeft: Int) {
        switch MusaSafetyPolicy.insertionDecision(targetExists: !app.isTerminated, targetIsActive: app.isActive, attemptsRemaining: attemptsLeft) {
        case .type:
            typeText(text)
        case .fail:
            insertionFailed("MUSA could not safely reactivate the original app. Your transcript was saved and nothing was typed.")
        case .wait:
            app.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.handleActivation(app, text: text, attemptsLeft: attemptsLeft - 1)
            }
        }
    }
    private func insertionFailed(_ message: String) {
        error = message
        floatingOrb.hide()
        state = "Insertion failed — transcript saved"
    }
    private func typeText(_ text: String) {
        guard targetPID != 0, NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID else {
            insertionFailed("Focus changed before MUSA could type. Your transcript was saved and nothing was inserted.")
            return
        }
        let units = Array(text.utf16)
        let source = CGEventSource(stateID: .combinedSessionState)
        for start in stride(from: 0, to: units.count, by: 24) {
            let end = min(start + 24, units.count)
            let chunk = Array(units[start..<end])
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else { continue }
            chunk.withUnsafeBufferPointer { buffer in
                down.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress!)
                up.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress!)
            }
            down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap)
        }
        floatingOrb.complete()
        state = "Inserted and saved — hold \(triggerPhrase)"
        scheduleCorrectionLearning(inserted: text)
    }
    private func scheduleCorrectionLearning(inserted: String) {
        guard let element = targetElement, !targetTextBefore.isEmpty else { return }
        let before = targetTextBefore as NSString
        let location = min(max(0, targetSelection.location), before.length)
        let length = min(max(0, targetSelection.length), before.length - location)
        let expected = before.replacingCharacters(in: NSRange(location: location, length: length), with: inserted)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self else { return }
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success, let actual = value as? String, actual != expected else { return }
            let expectedChars = Array(expected), actualChars = Array(actual)
            var prefix = 0
            while prefix < min(expectedChars.count, actualChars.count), expectedChars[prefix] == actualChars[prefix] { prefix += 1 }
            var suffix = 0
            while suffix < min(expectedChars.count - prefix, actualChars.count - prefix), expectedChars[expectedChars.count - 1 - suffix] == actualChars[actualChars.count - 1 - suffix] { suffix += 1 }
            let oldEnd = expectedChars.count - suffix, newEnd = actualChars.count - suffix
            guard oldEnd > prefix, newEnd > prefix else { return }
            self.store?.learn(from: String(expectedChars[prefix..<oldEnd]), to: String(actualChars[prefix..<newEnd]))
        }
    }
}

struct Orb: View {
    let active: Bool; let level: CGFloat
    @State private var spin = false
    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: active ? [.white, Color(red: 0.55, green: 0.35, blue: 1), .blue.opacity(0.2)] : [.white, .purple.opacity(0.65), .indigo.opacity(0.2)], center: .topLeading, startRadius: 3, endRadius: 70))
                .shadow(color: .purple.opacity(active ? 0.7 : 0.3), radius: active ? 28 + level * 18 : 14)
            ForEach(0..<3) { i in
                Circle().trim(from: CGFloat(i) * 0.13, to: 0.4 + CGFloat(i) * 0.17).stroke(.white.opacity(0.45), style: StrokeStyle(lineWidth: 2, lineCap: .round)).padding(CGFloat(9 + i * 8)).rotationEffect(.degrees(spin ? Double(360 + i * 90) : Double(i * 90)))
            }
        }.frame(width: 118 + (active ? level * 18 : 0), height: 118 + (active ? level * 18 : 0))
        .animation(.easeOut(duration: 0.08), value: level)
        .onAppear { if active { startSpin() } }
        .onChange(of: active) { _, isActive in spin = false; if isActive { startSpin() } }
    }
    private func startSpin() { withAnimation(.linear(duration: 3).repeatForever(autoreverses: false)) { spin = true } }
}

struct ContentView: View {
    @StateObject private var store = MusaStore(); @StateObject private var voice = VoiceEngine()
    @StateObject private var launchAtLogin = LaunchAtLogin()
    @StateObject private var settings = MusaSettings()
    @StateObject private var menuBar = MenuBarController()
    var selectedIndex: Int? { store.items.firstIndex { $0.id == store.selectedID } }
    private let sections = ["Transcripts", "Vocabulary", "Contexts", "Notes", "Prompts", "Settings"]
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.04, green: 0.035, blue: 0.08), Color(red: 0.015, green: 0.015, blue: 0.03)], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
            Circle().fill(.purple.opacity(0.12)).frame(width: 620).blur(radius: 110).offset(x: 310, y: -320)
            NavigationSplitView {
                sidebar
            } content: {
                library
            } detail: {
                detail
            }
        }
        .onAppear {
            voice.start(store: store, settings: settings)
            menuBar.install(voice: voice)
        }
        .onReceive(NotificationCenter.default.publisher(for: .musaOpenSettings)) { _ in
            store.section = "Settings"; store.selectedID = nil
        }
        .alert("MUSA", isPresented: Binding(get: { voice.error != nil }, set: { if !$0 { voice.error = nil } })) { Button("OK") {} } message: { Text(voice.error ?? "") }
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 10) {
                Image("MusaLogo").resizable().frame(width: 36, height: 36).clipShape(RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 2) {
                    Text("MUSA").font(.system(size: 20, weight: .bold, design: .rounded)).lineLimit(1)
                    Text("YOUR VOICE, YOUR SPACE").font(.system(size: 7, weight: .semibold)).tracking(0.8).foregroundStyle(.purple.opacity(0.92)).lineLimit(1)
                }
                Spacer(minLength: 0)
            }.padding(10).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 15)).overlay(RoundedRectangle(cornerRadius: 15).stroke(.white.opacity(0.09))).padding(.bottom, 14)
            Text("DICTATION MODE").font(.system(size: 9, weight: .bold)).tracking(1.3).foregroundStyle(.tertiary).padding(.horizontal, 10)
            Picker("", selection: $voice.mode) {
                ForEach(DictationMode.allCases) { m in
                    Label(m.rawValue, systemImage: m.icon).tag(m)
                }
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 10).padding(.bottom, 4)
            Text(voice.mode.subtitle).font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.bottom, 16)
            Text("LIBRARY").font(.system(size: 9, weight: .bold)).tracking(1.3).foregroundStyle(.tertiary).padding(.horizontal, 10)
            ForEach(sections, id: \.self) { section in
                Button { store.section = section; store.selectedID = nil } label: {
                    HStack(spacing: 10) { Image(systemName: icon(section)).frame(width: 18); Text(section); Spacer(); if section == "Transcripts" { Text("\(store.filtered.count)").font(.caption2).foregroundStyle(.tertiary) } }
                        .font(.system(size: 13, weight: store.section == section ? .semibold : .regular)).padding(.horizontal, 10).padding(.vertical, 9)
                        .background(store.section == section ? Color.white.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 11))
                }.buttonStyle(.plain)
            }
            Spacer()
            VStack(alignment: .leading, spacing: 10) {
                HStack { Image(systemName: "lock.fill").foregroundStyle(.purple); Text("Private by design").font(.caption.weight(.medium)) }
                Text("Whisper + Llama run locally on this Mac.").font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(12).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.08)))
        }.padding(16).navigationSplitViewColumnWidth(min: 205, ideal: 235)
    }
    private var library: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) { Text(store.section).font(.system(size: 26, weight: .bold, design: .rounded)); Text(sectionSubtitle).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if store.section != "Settings" {
                    Button { store.add(kind: store.kind(for: store.section)) } label: { Label("New", systemImage: "plus").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 13).padding(.vertical, 9).background(.purple.gradient, in: Capsule()) }.buttonStyle(.plain)
                }
            }
            if store.section == "Settings" {
                VStack(spacing: 12) { Image(systemName: "gearshape.fill").font(.system(size: 30)).foregroundStyle(.purple); Text("Trigger, activation, and sound preferences are on the right.").multilineTextAlignment(.center).font(.caption).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.filtered.isEmpty {
                VStack(spacing: 12) { Image(systemName: icon(store.section)).font(.system(size: 30)).foregroundStyle(.purple); Text("Nothing here yet").font(.headline); Text(emptyHint).multilineTextAlignment(.center).font(.caption).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(store.filtered, selection: $store.selectedID) { item in
                    HStack(alignment: .top, spacing: 11) {
                        Image(systemName: icon(store.section)).font(.caption).foregroundStyle(.purple).frame(width: 24, height: 24).background(.purple.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                        VStack(alignment: .leading, spacing: 4) { Text(item.title).font(.system(size: 14, weight: .semibold)); Text(item.body.isEmpty ? "No content yet" : item.body).lineLimit(2).font(.caption).foregroundStyle(.secondary); Text(item.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 10)).foregroundStyle(.tertiary) }
                    }.padding(.vertical, 6).tag(item.id)
                }.scrollContentBackground(.hidden).background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 18)).overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.075)))
            }
        }.padding(22).frame(minWidth: 310)
    }
    @ViewBuilder private var detail: some View {
        if let i = selectedIndex {
            VStack(alignment: .leading, spacing: 17) {
                HStack {
                    Text(store.items[i].kind.uppercased()).font(.system(size: 9, weight: .bold)).tracking(1.1).foregroundStyle(.purple)
                    Spacer()
                    Button { copy(store.items[i].body) } label: { Label("Copy", systemImage: "doc.on.doc").font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 6).background(.white.opacity(0.08), in: Capsule()) }.buttonStyle(.plain).disabled(store.items[i].body.isEmpty)
                    Text(store.items[i].createdAt.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.tertiary)
                }
                TextField("Untitled", text: $store.items[i].title).font(.system(size: 28, weight: .bold, design: .rounded)).textFieldStyle(.plain)
                Divider().overlay(.white.opacity(0.12))
                TextEditor(text: $store.items[i].body).font(.system(size: 16)).scrollContentBackground(.hidden).padding(4)
            }.padding(30).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24)).padding(18)
        } else if store.section == "Settings" {
            SettingsPanel(settings: settings, launchAtLogin: launchAtLogin)
                .padding(30).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24)).padding(18)
        } else {
            dashboard
        }
    }
    private var dashboard: some View {
        VStack {
            Spacer(minLength: 26)
            VStack(spacing: 0) {
                HStack { Label("VOICE SPACE", systemImage: "waveform").font(.system(size: 10, weight: .bold)).tracking(1.1).foregroundStyle(.purple); Spacer(); Text("LOCAL • PRIVATE").font(.system(size: 9, weight: .bold)).tracking(0.8).foregroundStyle(.tertiary) }
                Image("MusaLogo").resizable().frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 20)).shadow(color: .purple.opacity(0.6), radius: 28).padding(.top, 30)
                Text("Speak naturally.").font(.system(size: 35, weight: .bold, design: .rounded)).padding(.top, 18)
                Text("MUSA keeps the words yours.").foregroundStyle(.secondary).padding(.top, 5)
                Button { voice.toggle() } label: { Orb(active: voice.listening, level: voice.level).scaleEffect(1.13).padding(.vertical, 24) }.buttonStyle(.plain).padding(.top, 12)
                Text(voice.state).font(.system(size: 15, weight: .semibold)).padding(.top, 5)
                Text(triggerHint).font(.caption).foregroundStyle(.tertiary).padding(.top, 6)
                HStack(spacing: 8) { capability(voice.mode.icon, "\(voice.mode.rawValue) Mode"); capability("waveform", "Local Whisper"); capability("lock.fill", "Private") }.padding(.top, 27)
            }.padding(26).frame(maxWidth: 530).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28)).overlay(RoundedRectangle(cornerRadius: 28).stroke(LinearGradient(colors: [.white.opacity(0.18), .purple.opacity(0.16), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)))
            Spacer(minLength: 26)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(30)
    }
    private func capability(_ icon: String, _ name: String) -> some View { Label(name, systemImage: icon).font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 11).padding(.vertical, 7).background(.white.opacity(0.06), in: Capsule()) }
    private func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); NSSound(named: NSSound.Name("Tink"))?.play() }
    private var sectionSubtitle: String { ["Transcripts":"Every thought, saved locally.", "Vocabulary":"Names, slang, and spellings MUSA should keep.", "Contexts":"Background that improves understanding.", "Notes":"Your private scratch space.", "Prompts":"Reusable instructions for your voice.", "Settings":"Configure MUSA to your liking."][store.section] ?? "" }
    private var emptyHint: String { store.section == "Vocabulary" ? "Add names, companies, slang, or pronunciations to improve recognition." : "Create your first item to get started." }
    private var triggerHint: String {
        "Hold \(settings.trigger.displayName)" + (settings.handsFreeLockEnabled ? "  •  Double-tap \(settings.trigger.displayName) for hands-free" : "")
    }
    func icon(_ s: String) -> String { ["Transcripts":"waveform", "Vocabulary":"character.book.closed", "Notes":"note.text", "Prompts":"text.bubble", "Contexts":"folder", "Settings":"gearshape.fill"][s] ?? "circle" }
}

@main struct MusaApp: App {
    var body: some Scene {
        WindowGroup { ContentView().frame(minWidth: 900, minHeight: 620).preferredColorScheme(.dark) }
            .windowStyle(.hiddenTitleBar)
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") { NotificationCenter.default.post(name: .musaOpenSettings, object: nil) }
                        .keyboardShortcut(",", modifiers: .command)
                }
            }
    }
}
