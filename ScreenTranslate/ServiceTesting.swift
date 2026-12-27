import Combine
import SwiftUI

/// Tries a service with sample text or a sample image before it is saved.
@MainActor
final class ServiceTester: ObservableObject {
    @Published var probeID = "en" { didSet { cancel() } }
    @Published private(set) var translation: String?
    @Published private(set) var transcription: String?
    @Published private(set) var translating = false
    @Published private(set) var recognizing = false
    private var task: Task<Void, Never>?

    /// Also called when the endpoint, model or key changes: an old answer
    /// says nothing about the new settings.
    func cancel() {
        task?.cancel(); task = nil
        translating = false; recognizing = false
        translation = nil; transcription = nil
    }

    func translate(_ probe: TranslationProbe, configuration: AIServiceConfiguration, settings: AppSettings, key: @escaping () async throws -> String) {
        cancel()
        let target = settings.target
        let block = RecognizedBlock(id: UUID(), original: probe.text, translation: probe.text, boundingBox: .zero, confidence: 1, placement: .textOnly)
        translating = true
        run(settings) {
            let result = try await OpenAIClient().translate([block], source: probe.languageName, target: target.name, configuration: configuration, apiKey: try await key())
            return result[block.id] ?? ""
        } show: { self.translation = $0 }
    }

    func recognize(configuration: AIServiceConfiguration, settings: AppSettings, key: @escaping () async throws -> String) {
        cancel()
        recognizing = true
        run(settings) {
            let result = try await OpenAIClient().recognize(imageData: try ImageRecognitionProbe.jpeg(), anchors: [], configuration: configuration, apiKey: try await key())
            return result.blocks.map(\.original).joined(separator: "\n")
        } show: { self.transcription = $0 }
    }

    private func run(_ settings: AppSettings, _ work: @escaping () async throws -> String, show: @escaping (String) -> Void) {
        task = Task {
            let text: String
            do { text = try await work() } catch { text = settings.text(error.localizedDescription) }
            guard !Task.isCancelled else { return }
            show(text)
            translating = false; recognizing = false
        }
    }
}

struct ServiceTestSections: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var tester: ServiceTester
    let configuration: AIServiceConfiguration
    let supportsVision: Bool
    let key: () async throws -> String

    private var probes: [TranslationProbe] { TranslationProbe.samples(excluding: settings.target.rawValue) }
    private var probe: TranslationProbe { probes.first { $0.id == tester.probeID } ?? probes[0] }

    var body: some View {
        Section {
            Picker("Test Phrase", selection: Binding(get: { probe.id }, set: { tester.probeID = $0 })) {
                ForEach(probes) { Text(verbatim: $0.languageName).tag($0.id) }
            }
            Text(verbatim: probe.text).textSelection(.enabled)
            LabeledContent("Target Language", value: settings.target.nativeName)
            if let text = tester.translation { Text(verbatim: text).textSelection(.enabled).accessibilityIdentifier("service.test-result") }
            Button { tester.translate(probe, configuration: configuration, settings: settings, key: key) } label: {
                HStack { Label("Test Translation", systemImage: "play.fill"); Spacer(); if tester.translating { ProgressView() } }
            }.disabled(tester.translating).accessibilityIdentifier("service.test")
        } header: { Text("Test Translation") } footer: {
            Text("Test sends only the selected sample to this endpoint with the current key and model. Provider fees may apply. Saving alone sends no translation request.")
        }
        if supportsVision {
            Section {
                Text(verbatim: "Hello, world!\nこんにちは\n你好").font(.title3.weight(.semibold))
                if let text = tester.transcription { Text(verbatim: text).textSelection(.enabled).accessibilityIdentifier("service.image-test-result") }
                Button { tester.recognize(configuration: configuration, settings: settings, key: key) } label: {
                    HStack { Label("Test Image Recognition", systemImage: "text.viewfinder"); Spacer(); if tester.recognizing { ProgressView() } }
                }.disabled(tester.recognizing).accessibilityIdentifier("service.image-test")
            } header: { Text("Test Image Recognition") } footer: {
                Text("Sends only a built-in sample image to this service. Shows the AI transcription or the specific error, without falling back to Apple Vision. Provider fees may apply.")
            }
        }
    }
}

/// Input and output tokens on their own lines, any amount below them.
struct UsageFigures: View {
    @EnvironmentObject private var settings: AppSettings
    let usage: AIUsage
    var amount: String? = nil

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(verbatim: AppLocalization.formatted("Input %@ tokens", usage.input.formatted(), language: settings.interfaceLanguage))
            Text(verbatim: AppLocalization.formatted("Output %@ tokens", usage.output.formatted(), language: settings.interfaceLanguage))
            if let amount { Text(verbatim: amount).foregroundStyle(.primary) }
        }.font(.callout.monospacedDigit())
    }
}
