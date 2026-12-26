import AriKit
import AVFoundation
import Speech
import SwiftUI
import Translation

/// Two people, one phone: it listens to one, says it in the other's language, then listens to the other.
/// Everything happens on the phone with Apple's own languages, so it also works without Ari's server. Nothing is kept.
@available(iOS 18.0, *)
@MainActor
final class Interpreter: ObservableObject {
    enum Side { case me, them
        var other: Side { self == .me ? .them : .me }
    }

    struct Line: Identifiable {
        let id = UUID()
        let side: Side
        let said: String
        let translated: String
    }

    struct Trouble: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static let mine = "en"

    @Published private(set) var lines: [Line] = []
    @Published private(set) var listening: Side?
    @Published private(set) var heard = ""
    @Published private(set) var doing = ""
    @Published var problem: String?
    @Published private(set) var languages: [String] = []   // the ones this phone can both hear and translate
    var theirs = "es"

    private struct Job { let text: String; let answer: CheckedContinuation<String, Error> }
    private var jobs: [Side: AsyncStream<Job>.Continuation] = [:]
    @Published private(set) var isOn = false
    private var turn: Task<Void, Never>?
    private var round = 0
    private let engine = AVAudioEngine()
    private let voice = Speaker()

    func findLanguages() async {
        let hears = Set(SFSpeechRecognizer.supportedLocales().compactMap { $0.language.languageCode })
        let known = await LanguageAvailability().supportedLanguages.filter { $0.languageCode.map { $0.identifier != Self.mine && hears.contains($0) } ?? false }
        languages = Set(known.map(\.minimalIdentifier)).sorted { Self.name($0) < Self.name($1) }
    }

    static func name(_ language: String) -> String { Locale.current.localizedString(forIdentifier: language) ?? language }

    private func language(_ side: Side) -> String { side == .me ? Self.mine : theirs }

    /// Runs for as long as the screen keeps this language: the session may only be used in here.
    func translate(for side: Side, with session: TranslationSession) async {
        let (stream, more) = AsyncStream.makeStream(of: Job.self)
        jobs[side]?.finish()
        jobs[side] = more
        for await job in stream {
            do { job.answer.resume(returning: try await session.translate(job.text).targetText) } catch { job.answer.resume(throwing: error) }
        }
    }

    private func translated(_ text: String, from side: Side) async throws -> String {
        try await withCheckedThrowingContinuation { answer in
            guard let jobs = jobs[side], case .enqueued = jobs.yield(Job(text: text, answer: answer)) else {
                return answer.resume(throwing: Trouble("The language isn't ready yet. Try again in a moment."))
            }
        }
    }

    /// Tap whoever is talking. After that it goes back and forth by itself, until nobody says anything.
    func start(_ side: Side) {
        let before = turn
        before?.cancel()
        voice.stop()
        round += 1
        let mine = round
        (problem, isOn) = (nil, true)
        turn = Task {
            await before?.value   // the microphone is free again
            do {
                try await prepare()
                var side = side
                while !Task.isCancelled {
                    let said = try await hear(side)
                    guard !said.isEmpty, !Task.isCancelled else { break }
                    doing = "Translating…"
                    let other = try await translated(said, from: side)
                    lines.append(Line(side: side, said: said, translated: other))
                    guard !Task.isCancelled else { break }
                    doing = "Speaking \(Self.name(language(side.other)))"
                    await voice.say(other, in: language(side.other))
                    side = side.other
                }
            } catch is CancellationError {
            } catch {
                problem = error.localizedDescription
            }
            (doing, heard, listening) = ("", "", nil)
            if mine == round {   // otherwise the next one is waiting to start
                isOn = false
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }

    func stop() {
        turn?.cancel()   // it tidies up itself
        voice.stop()
    }

    private func prepare() async throws {
        guard await AVAudioApplication.requestRecordPermission(), await Self.mayListen() else {
            throw Trouble("Translating needs the microphone and speech recognition. Turn them on in Settings, under Apps, Ari.")
        }
        let sound = AVAudioSession.sharedInstance()
        try sound.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try sound.setActive(true)
    }

    private nonisolated static func mayListen() async -> Bool {
        await withCheckedContinuation { answer in SFSpeechRecognizer.requestAuthorization { answer.resume(returning: $0 == .authorized) } }
    }

    /// The region people usually mean: es is Spain, pt is Brazil.
    private static func ears(for language: String) -> SFSpeechRecognizer? {
        let wanted = Locale.Language(identifier: Locale.Language(identifier: language).maximalIdentifier)
        let able = SFSpeechRecognizer.supportedLocales().filter { $0.language.languageCode == wanted.languageCode }.sorted { $0.identifier < $1.identifier }
        return (able.first { $0.region == wanted.region } ?? able.first).flatMap(SFSpeechRecognizer.init(locale:))
    }

    /// One person's turn. It ends after a pause of 1.3 seconds, or after 12 when nothing is said.
    private func hear(_ side: Side) async throws -> String {
        guard let ears = Self.ears(for: language(side)), ears.isAvailable else { throw Trouble("This phone can't listen to \(Self.name(language(side))) right now.") }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = ears.supportsOnDeviceRecognition
        request.addsPunctuation = true
        (listening, heard, doing) = (side, "", "Listening for \(Self.name(language(side)))")
        let words = Self.recognize(request, with: ears)
        try Self.record(from: engine, into: request)
        defer {
            words.task.cancel()
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            listening = nil
        }
        let began = Date()
        var changed = began, ending = false
        while !Task.isCancelled {
            try await Task.sleep(for: .milliseconds(80))
            let now = words.latest
            if now.text != heard { (heard, changed) = (now.text, Date()) }
            if now.done, heard.isEmpty, Date().timeIntervalSince(began) < 2 { throw Trouble("Listening didn't start. Turn on Dictation in Settings, under General, Keyboard, and try again.") }
            if now.done { break }
            let quiet = Date().timeIntervalSince(changed)
            if ending, quiet > 1.5 { break }   // the last words don't always come with a "final"
            if !ending, heard.isEmpty ? quiet > 12 : quiet > 1.3 || Date().timeIntervalSince(began) > 50 {   // Apple allows a minute
                if heard.isEmpty { break }
                request.endAudio()
                (ending, changed) = (true, Date())
            }
        }
        return heard.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// These two call back on other threads, so they stay clear of this class.
    private nonisolated static func record(from engine: AVAudioEngine, into request: SFSpeechAudioBufferRecognitionRequest) throws {
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: input.outputFormat(forBus: 0)) { buffer, _ in request.append(buffer) }
        engine.prepare()
        try engine.start()
    }

    private nonisolated static func recognize(_ request: SFSpeechAudioBufferRecognitionRequest, with ears: SFSpeechRecognizer) -> Words {
        let words = Words()
        words.task = ears.recognitionTask(with: request) { result, error in
            words.set(result?.bestTranscription.formattedString, done: result?.isFinal == true || error != nil)
        }
        return words
    }
}

private final class Words: @unchecked Sendable {
    private let lock = NSLock()
    private var now = (text: "", done: false)
    var task: SFSpeechRecognitionTask!

    var latest: (text: String, done: Bool) { lock.withLock { now } }

    func set(_ text: String?, done: Bool) {
        lock.withLock {
            if let text, !text.isEmpty { now.text = text }   // the last one is sometimes empty
            now.done = now.done || done
        }
    }
}

/// Apple's best voice for a language that's on this phone.
@MainActor
private final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var finished: CheckedContinuation<Void, Never>?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func say(_ text: String, in language: String) async {
        let code = Locale.Language(identifier: language).languageCode?.identifier ?? language
        let words = AVSpeechUtterance(string: text)
        let usual = AVSpeechSynthesisVoice(language: language)
        let best = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(code) && $0.quality != .default }.max { $0.quality.rawValue < $1.quality.rawValue }
        words.voice = best ?? usual ?? AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix(code) }
        guard words.voice != nil else { return }   // it's on the screen
        await withCheckedContinuation { done in
            finished = done
            synthesizer.speak(words)
        }
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        end()
    }

    private func end() {
        finished?.resume()
        finished = nil
    }

    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didFinish _: AVSpeechUtterance) { Task { @MainActor in end() } }
}

@available(iOS 18.0, *)
struct TranslateView: View {
    @StateObject private var interpreter = Interpreter()
    @AppStorage("translateTo") private var theirs = "es"
    @State private var toThem: TranslationSession.Configuration?
    @State private var toMe: TranslationSession.Configuration?
    @State private var missing = false   // you said no to the download, or it failed

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if interpreter.lines.isEmpty, !interpreter.isOn {
                            Text("Tap whoever talks first. Ari says it in the other language, then listens to the other person. It stops when nobody talks.").foregroundStyle(Color.dim)
                        }
                        ForEach(interpreter.lines) { line in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(line.said).font(.subheadline).foregroundStyle(Color.dim)
                                Text(line.translated).font(.title3).foregroundStyle(line.side == .me ? Color.gold : Color.primary)
                            }
                            .textSelection(.enabled)
                            .accessibilityElement(children: .combine)
                            .id(line.id)
                        }
                        if !interpreter.heard.isEmpty { Text(interpreter.heard).foregroundStyle(Color.dim).id("heard") }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
                .onChange(of: interpreter.lines.count) { if let last = interpreter.lines.last { scroll.scrollTo(last.id, anchor: .bottom) } }
                .onChange(of: interpreter.heard) { scroll.scrollTo("heard", anchor: .bottom) }
                .safeAreaInset(edge: .top, spacing: 0) {
                    SectionBar(title: "Translate", talks: false) {
                        Menu {
                            Picker("Their language", selection: $theirs) { ForEach(interpreter.languages, id: \.self) { Text(Interpreter.name($0)).tag($0) } }
                        } label: {
                            Label(Interpreter.name(theirs), systemImage: "globe")
                        }
                        .menuStyle(.button)
                        .disabled(interpreter.isOn)
                        .accessibilityLabel("Their language: \(Interpreter.name(theirs))")
                    }
                }
            }
            if let problem = interpreter.problem { Text(problem).font(.footnote).foregroundStyle(Color.warning).padding(.horizontal).padding(.bottom, 8) }
            if !interpreter.doing.isEmpty { Text(interpreter.doing).font(.footnote).foregroundStyle(Color.dim).padding(.bottom, 8) }
            HStack(spacing: 8) {
                side(.me, Interpreter.name(Interpreter.mine))
                side(.them, Interpreter.name(theirs))
            }
            .padding([.horizontal, .bottom])
            if interpreter.isOn { Button("Stop") { interpreter.stop() }.buttonStyle(.ledger(.danger, wide: true)).padding([.horizontal, .bottom]) }
        }
        .background(Color.ground)
        // One at a time: the first asks to download the languages, and then the second already has them.
        .background { Color.clear.translationTask(toThem) { session in await run(.me, session) } }
        .background { Color.clear.translationTask(toMe) { session in await run(.them, session) } }
        .task { await interpreter.findLanguages() }
        .onChange(of: theirs, initial: true) { _, language in
            interpreter.theirs = language
            (missing, interpreter.problem) = (false, nil)
            toMe = nil
            toThem = .init(source: Locale.Language(identifier: Interpreter.mine), target: Locale.Language(identifier: language))
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            interpreter.stop()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in interpreter.stop() }
    }

    private func run(_ side: Interpreter.Side, _ session: TranslationSession) async {
        do {
            try await session.prepareTranslation()
        } catch {
            if !Task.isCancelled { (missing, interpreter.problem) = (true, "\(Interpreter.name(theirs)) isn't on this phone yet. Tap a language to download it.") }
            return
        }
        if side == .me { toMe = .init(source: Locale.Language(identifier: theirs), target: Locale.Language(identifier: Interpreter.mine)) }
        await interpreter.translate(for: side, with: session)
    }

    private func side(_ side: Interpreter.Side, _ name: String) -> some View {
        Button {
            if missing {
                (missing, interpreter.problem) = (false, nil)
                toThem?.invalidate()   // asks again
            } else {
                interpreter.start(side)
            }
        } label: { Label(name, systemImage: interpreter.listening == side ? "waveform" : "mic").frame(minHeight: 44) }
            .buttonStyle(.ledger(interpreter.listening == side ? .main : .plain, wide: true))
            .lineLimit(1)
            .accessibilityHint("Listens to \(name) and says it in the other language")
    }
}
