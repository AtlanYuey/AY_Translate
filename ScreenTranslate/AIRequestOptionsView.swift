import SwiftUI

struct AIRequestOptionsView: View {
    @Binding var options: AIRequestOptions
    @EnvironmentObject private var settings: AppSettings
    private var preview: String {
        do {
            let data = try JSONSerialization.data(withJSONObject: options.parameters(), options: [.prettyPrinted, .sortedKeys])
            return String(decoding: data, as: UTF8.self)
        } catch { return settings.text(error.localizedDescription) }
    }
    var body: some View {
        Form {
            Section {
                Picker("Parameter Preset", selection: $options.preset) {
                    ForEach(AIParameterPreset.allCases) { Text(LocalizedStringKey($0.name)).tag($0) }
                }
            } footer: {
                Text("Automatic asks known providers for little or no reasoning, which is fastest and does not make translations worse. Choose another preset only if your model supports it; stronger reasoning takes longer and costs more.")
            }
            Section {
                TextField("JSON object", text: $options.bodyJSON, axis: .vertical)
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(6...16).keyboardType(.default)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("service.parameters-json")
            } header: { Text("Custom Body Parameters") } footer: {
                Text("Custom values override the preset. For example: {\"temperature\":0.2,\"max_completion_tokens\":4096}. Do not put credentials here. Test Translation uses these same parameters.")
            }
            Section("Effective Parameters") {
                Text(verbatim: preview).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
            }
        }.navigationTitle("Request Parameters").navigationBarTitleDisplayMode(.inline)
    }
}
