import SwiftUI

/// A saved service can be reused by either engine without re-entering its key.
struct AIServicesView: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var adding = false
    @State private var editing: SavedAIService?
    @State private var deleting: SavedAIService?
    @State private var error: String?

    var body: some View {
        List {
            Section {
                if settings.serviceCatalog.services.isEmpty {
                    ContentUnavailableView("No AI Services", systemImage: "server.rack", description: Text("Save your providers here, then switch between them with one tap."))
                        .listRowBackground(Color.clear)
                }
                ForEach(settings.serviceCatalog.services) { service in
                    Button { editing = service } label: { ServiceRow(service: service) }
                        .foregroundStyle(.primary)
                        .swipeActions {
                            Button("Delete", role: .destructive) { deleting = service }
                        }
                }
            } header: { Text("Saved Services") } footer: {
                Text("Each service keeps its own name, model and secure key. OCR and translation can use different services.")
            }
            Section {
                Button { adding = true } label: { Label("Add AI Service", systemImage: "plus.circle.fill") }
            }
            if let message = settings.serviceMigrationError {
                Section { Text(settings.text(message)).font(.footnote).foregroundStyle(.orange) }
            }
        }
        .navigationTitle("AI Services")
        .sheet(isPresented: $adding) {
            NavigationStack { ServicePresetPicker() }
        }
        .sheet(item: $editing) { service in
            NavigationStack { AIServiceEditor(service: service) }
        }
        .confirmationDialog("Delete this service and its API key?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let service = deleting else { return }
                do { try settings.removeService(service.id) } catch { self.error = error.localizedDescription }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        }
        .alert("Could Not Save", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) { error = nil }
        } message: { Text(settings.text(error ?? "")) }
    }
}

/// Every built-in provider by region, searchable in any of its names.
struct ServicePresetPicker: View {
    /// Called with the new service after it was saved.
    var didSave: (SavedAIService) -> Void = { _ in }
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private func presets(in group: AIProviderPreset.Group) -> [AIProviderPreset] {
        AIProviderPreset.allCases.filter { $0.group == group && $0.matches(query, localizedName: settings.text($0.name)) }
    }

    var body: some View {
        List {
            ForEach(AIProviderPreset.Group.allCases, id: \.self) { group in
                let presets = presets(in: group)
                if !presets.isEmpty {
                    Section {
                        ForEach(presets) { preset in
                            NavigationLink {
                                AIServiceEditor(service: SavedAIService(name: settings.text(preset.name), preset: preset)) { didSave($0); dismiss() }
                            } label: {
                                HStack(spacing: 14) {
                                    ProviderIcon(preset: preset).frame(width: 28, height: 28)
                                    Text(LocalizedStringKey(preset.name))
                                }.padding(.vertical, 3)
                            }
                        }
                    } header: { Text(LocalizedStringKey(group.title)) } footer: {
                        if group == .custom { Text("Any service with an OpenAI-compatible HTTPS address, including self-hosted ones.") }
                    }
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search providers"))
        .autocorrectionDisabled()
        .navigationTitle("Choose Provider")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }
}

/// The provider's models, newest first, with price and image support where
/// the public list knows them.
private struct ModelPicker: View {
    let models: [String]
    let configuration: AIServiceConfiguration
    @Binding var selection: String
    @ObservedObject private var store = ModelCatalogStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private struct Row: Identifiable {
        let id: String
        let info: AIModelInfo?
    }

    private var rows: [Row] {
        models.map { Row(id: $0, info: store.catalog.info(for: configuration, model: $0)) }
            // Image, speech and embedding models cannot answer here.
            .filter { $0.info?.writesText != false && (query.isEmpty || $0.id.localizedCaseInsensitiveContains(query)) }
            .sorted { a, b in
                let first = a.info?.released ?? "", second = b.info?.released ?? ""
                return first == second ? a.id.localizedStandardCompare(b.id) == .orderedAscending : first > second
            }
    }

    var body: some View {
        List(rows) { row in
            Button { selection = row.id; dismiss() } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: row.id).foregroundStyle(.primary)
                        if let price = row.info?.price {
                            Text(verbatim: "$" + price.input.formatted() + " / $" + price.output.formatted()).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if row.info?.readsImages == true { Image(systemName: "photo").foregroundStyle(.secondary).accessibilityLabel("Supports Image Input") }
                    if row.id == selection { Image(systemName: "checkmark").foregroundStyle(.blue) }
                }
            }.foregroundStyle(.primary)
        }
        .overlay { if rows.isEmpty { ContentUnavailableView.search(text: query) } }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search models"))
        .autocorrectionDisabled()
        .safeAreaInset(edge: .bottom) {
            Text("Input / output price per 1M tokens. The photo mark means the model can read images.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .padding(.horizontal, 20).padding(.vertical, 8).frame(maxWidth: .infinity).background(.bar)
        }
        .navigationTitle("Model").navigationBarTitleDisplayMode(.inline)
        .task { await store.refresh() }
    }
}

struct ServiceRow: View {
    let service: SavedAIService
    var body: some View {
        HStack(spacing: 13) {
            ProviderIcon(preset: service.preset).frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(service.name).font(.body.weight(.medium))
                Text(service.configuration.model).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }.padding(.vertical, 3)
    }
}

struct AIServiceEditor: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State var service: SavedAIService
    var didSave: ((SavedAIService) -> Void)?
    @ObservedObject private var modelStore = ModelCatalogStore.shared
    @State private var key = ""
    @State private var loadedKey = ""
    @State private var loadedEndpoint: URL?
    @State private var initialized = false
    @State private var models: [String] = []
    @State private var discovering = false
    @State private var discoveryError: String?
    @State private var discoveryRevision = 0
    @State private var probeID = "en"
    @State private var probeResult: String?
    @State private var testing = false
    @State private var testTask: Task<Void, Never>?
    @State private var imageProbeResult: String?
    @State private var testingImage = false
    @State private var imageTestTask: Task<Void, Never>?
    @State private var error: String?
    @State private var consent: CloudConsentRequest?
    @State private var priceNote: String?

    private var priceIdentity: String {
        [service.configuration.baseURL, service.configuration.model, service.billingCurrency, initialized && service.usesAutomaticPrice ? "1" : "0"].joined(separator: "\n")
    }
    /// A price typed in by hand is the user's own: stop updating it.
    private func priceBinding(_ field: WritableKeyPath<SavedAIService, Double?>) -> Binding<Double?> {
        Binding(get: { service[keyPath: field] }, set: { value in
            guard value != service[keyPath: field] else { return }
            service[keyPath: field] = value
            service.automaticPrice = false
        })
    }
    private var discoveryIdentity: String { service.configuration.baseURL + "\n" + key + "\n" + String(discoveryRevision) }
    private var probes: [TranslationProbe] { TranslationProbe.samples(excluding: settings.target.rawValue) }
    private var probe: TranslationProbe { probes.first { $0.id == probeID } ?? probes[0] }

    /// The form and its loading tasks. Kept apart from the change handlers
    /// below: one long modifier chain is more than the type checker manages.
    private var form: some View {
        Form {
            Section("Service Details") {
                TextField("Service Name", text: $service.name)
                    .keyboardType(.default).textInputAutocapitalization(.never).autocorrectionDisabled()
                LabeledContent("Provider") { HStack { ProviderIcon(preset: service.preset).frame(width: 24, height: 24); Text(LocalizedStringKey(service.preset.name)) } }
                if let international = service.preset.internationalURL, [service.preset.baseURL, international].contains(service.configuration.baseURL) {
                    Picker("Platform", selection: $service.configuration.baseURL) {
                        Text("China").tag(service.preset.baseURL)
                        Text("International").tag(international)
                    }
                }
                TextField("Base URL", text: $service.configuration.baseURL, axis: .vertical)
                    .keyboardType(.default).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("service.url")
                TextField("API Key (optional for keyless services)", text: $key, axis: .vertical)
                    .keyboardType(.default).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .privacySensitive().accessibilityIdentifier("service.key")
            }
            Section {
                TextField("Model Name", text: $service.configuration.model)
                    .keyboardType(.default).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("service.custom-model")
                if !models.isEmpty {
                    NavigationLink {
                        ModelPicker(models: models, configuration: service.configuration, selection: $service.configuration.model)
                    } label: {
                        LabeledContent("Choose from List", value: String(models.count))
                    }.accessibilityIdentifier("service.models")
                }
                Button { discoveryRevision += 1 } label: {
                    HStack { Label("Fetch Available Models", systemImage: "arrow.clockwise"); Spacer(); if discovering { ProgressView() } }
                }.disabled(discovering)
                if let discoveryError { Text(settings.text(discoveryError)).font(.footnote).foregroundStyle(.secondary) }
                Toggle("Supports Image Input", isOn: $service.supportsVision)
            } header: { Text("Model") } footer: {
                Text("Pasting a key fetches the provider’s model list. You can also type a model ID. Image input is set automatically for known models; change it if the provider says otherwise.")
            }
            Section {
                NavigationLink {
                    AIRequestOptionsView(options: Binding(
                        get: { service.configuration.requestOptions ?? AIRequestOptions() },
                        set: { service.configuration.requestOptions = $0 }))
                } label: {
                    LabeledContent("Request Parameters", value: settings.text((service.configuration.requestOptions?.preset ?? .modelDefault).name))
                }
            }
            Section {
                Picker("Test Phrase", selection: Binding(get: { probe.id }, set: { probeID = $0 })) {
                    ForEach(probes) { Text(verbatim: $0.languageName).tag($0.id) }
                }
                Text(verbatim: probe.text).textSelection(.enabled)
                LabeledContent("Target Language", value: settings.target.nativeName)
                if let probeResult { Text(verbatim: probeResult).textSelection(.enabled).accessibilityIdentifier("service.test-result") }
                Button(action: testTranslation) {
                    HStack { Label("Test Translation", systemImage: "play.fill"); Spacer(); if testing { ProgressView() } }
                }.disabled(testing).accessibilityIdentifier("service.test")
            } header: { Text("Test Translation") } footer: {
                Text("Test sends only the selected sample to this endpoint with the current key and model. Provider fees may apply. Saving alone sends no translation request.")
            }
            if service.supportsVision {
                Section {
                    Text(verbatim: "Hello, world!\nこんにちは\n你好")
                        .font(.title3.weight(.semibold))
                    if let imageProbeResult { Text(verbatim: imageProbeResult).textSelection(.enabled).accessibilityIdentifier("service.image-test-result") }
                    Button(action: testImageRecognition) {
                        HStack { Label("Test Image Recognition", systemImage: "text.viewfinder"); Spacer(); if testingImage { ProgressView() } }
                    }.disabled(testingImage).accessibilityIdentifier("service.image-test")
                } header: { Text("Test Image Recognition") } footer: {
                    Text("Sends only a built-in sample image to this service. Shows the AI transcription or the specific error, without falling back to Apple Vision. Provider fees may apply.")
                }
            }
            costSection
            Section {
                Text("The key stays visible for checking pasted text. It is saved only in this device’s Keychain, separately for each service.")
                Text("Changing the endpoint clears a previously saved key. Paste a replacement for the new destination.")
            } header: { Text("Device Keychain") }
        }
        .navigationTitle("Edit AI Service")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { key = ""; loadedKey = ""; dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
        }
        .task {
            guard !initialized else { return }
            do {
                loadedKey = try settings.readAPIKey(forService: service.id)
                key = loadedKey
                loadedEndpoint = try? service.configuration.endpoint()
                initialized = true
            } catch { self.error = error.localizedDescription }
        }
        .task(id: discoveryIdentity) {
            discovering = false
            guard initialized, !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || discoveryRevision > 0 else { return }
            let identity = discoveryIdentity
            do {
                try await Task.sleep(for: .milliseconds(700))
                discovering = true
                discoveryError = nil
                let available = try await OpenAIClient().models(configuration: service.configuration, apiKey: key)
                guard !Task.isCancelled, identity == discoveryIdentity else { return }
                models = available
                service.configuration.model = service.configuration.requestModelID
                if service.configuration.model.isEmpty, available.count == 1 { service.configuration.model = available[0] }
                await modelStore.refresh()
            } catch is CancellationError { }
            catch { if identity == discoveryIdentity { discoveryError = error.localizedDescription } }
            if identity == discoveryIdentity { discovering = false }
        }
    }

    var body: some View {
        form
        .task(id: priceIdentity) {
            // Kept current by itself unless a price was typed in: from the
            // provider if it publishes prices, else from the public list.
            guard initialized, service.usesAutomaticPrice, !service.configuration.model.isEmpty else { priceNote = nil; return }
            do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            var price: AIPrice?
            if service.preset == .openRouter || AIModelCatalog.providerKey(for: service.configuration) == nil {
                price = await OpenAIClient().price(configuration: service.configuration, apiKey: key)
            } else {
                await modelStore.refresh()
                price = modelStore.catalog.price(for: service)
            }
            guard !Task.isCancelled, service.usesAutomaticPrice else { return }
            if let price {
                service.inputPrice = price.input; service.outputPrice = price.output; service.automaticPrice = true
                priceNote = service.billingCurrency == "CNY" ? "Converted from the US dollar price at today’s rate. Updated automatically." : "Updated automatically."
            } else {
                priceNote = "No published price was found for this model. Enter it from the provider’s pricing page."
            }
        }
        .onChange(of: service.configuration.baseURL) { _, _ in
            models = []; discoveryError = nil; discovering = false
            forgetAutomaticPrice()
            // Do not send a saved credential automatically to an edited host/path.
            if (try? service.configuration.endpoint()) != loadedEndpoint, key == loadedKey { key = "" }
            cancelTest()
        }
        .onChange(of: key) { _, _ in cancelTest() }
        .onChange(of: service.configuration.model) { _, _ in
            if initialized, let info = modelStore.catalog.info(for: service.configuration) { service.supportsVision = info.readsImages }
            forgetAutomaticPrice()
            cancelTest()
        }
        .onChange(of: service.billingCurrency) { _, _ in forgetAutomaticPrice() }
        .onChange(of: service.configuration.requestOptions) { _, _ in cancelTest() }
        .onChange(of: probeID) { _, _ in cancelTest() }
        .onChange(of: settings.target) { _, _ in cancelTest() }
        // Form pickers can push another page. Keep unsaved pasted credentials
        // while choosing a model; explicit Save/Cancel ends the editing session.
        .onDisappear { cancelTest() }
        .alert("Could Not Save", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) { error = nil }
        } message: { Text(settings.text(error ?? "")) }
        .cloudConsentAlert($consent, settings: settings)
    }

    /// Price, this month's use and an optional spending limit.
    @ViewBuilder private var costSection: some View {
        let entry = settings.usageLedger.entry(for: service.id)
        let symbol = service.currencySymbol
        Section {
            if service.preset.billsInYuanOrDollars {
                Picker("Billing Currency", selection: Binding(get: { service.billingCurrency }, set: { service.currency = $0 })) {
                    Text(verbatim: "¥ CNY").tag("CNY")
                    Text(verbatim: "$ USD").tag("USD")
                }
            }
            Toggle("Automatic Price", isOn: Binding(get: { service.usesAutomaticPrice }, set: { service.automaticPrice = $0 }))
            LabeledContent("Input price / 1M tokens") {
                TextField("0", value: priceBinding(\.inputPrice), format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
            }
            LabeledContent("Output price / 1M tokens") {
                TextField("0", value: priceBinding(\.outputPrice), format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
            }
            if let priceNote { Text(LocalizedStringKey(priceNote)).font(.footnote).foregroundStyle(.secondary) }
            LabeledContent("This month") { usageFigures(entry.monthUsage, cost: entry.monthCost, symbol: symbol) }
            LabeledContent("Total") { usageFigures(entry.totalUsage, cost: entry.totalCost, symbol: symbol) }
            Toggle("Monthly Spending Limit", isOn: Binding(get: { service.spendLimit != nil }, set: { service.spendLimit = $0 ? (service.spendLimit ?? 1) : nil }))
            if service.spendLimit != nil {
                LabeledContent(LocalizedStringKey("Limit")) {
                    HStack(spacing: 4) {
                        Text(verbatim: symbol)
                        TextField("1", value: $service.spendLimit, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                }
            }
            if !entry.totalUsage.isEmpty {
                Button("Reset Usage Figures", role: .destructive) { settings.resetUsage(forService: service.id) }
            }
        } header: { Text("Cost") } footer: {
            Text("Tokens are counted from what the provider reports for each request, and costed at the price in effect at that moment. When this month’s spending reaches the limit, this service is skipped: the next one in the order takes over, then the on-device engine. A limit needs a price.")
        }
    }

    /// Input and output tokens on their own lines, the amount below them.
    private func usageFigures(_ usage: AIUsage, cost: Double, symbol: String) -> some View {
        let language = settings.interfaceLanguage
        let input: String = AppLocalization.formatted("Input %@ tokens", usage.input.formatted(), language: language)
        let output: String = AppLocalization.formatted("Output %@ tokens", usage.output.formatted(), language: language)
        let amount: String = symbol + cost.formatted(.number.precision(.fractionLength(0...4)))
        return VStack(alignment: .trailing, spacing: 2) {
            Text(verbatim: input)
            Text(verbatim: output)
            if service.price != nil || cost > 0 { Text(verbatim: amount).foregroundStyle(.primary) }
        }.font(.callout.monospacedDigit())
    }

    /// An automatic price belongs to one model in one currency.
    private func forgetAutomaticPrice() {
        guard initialized, service.usesAutomaticPrice else { return }
        service.inputPrice = nil; service.outputPrice = nil
    }

    private func cancelTest() {
        testTask?.cancel(); testTask = nil; testing = false; probeResult = nil
        imageTestTask?.cancel(); imageTestTask = nil; testingImage = false; imageProbeResult = nil
    }

    private func testImageRecognition() {
        cancelTest()
        let configuration = service.configuration, apiKey = key
        testingImage = true
        imageTestTask = Task {
            do {
                let data = try ImageRecognitionProbe.jpeg()
                let result = try await OpenAIClient().recognize(imageData: data, anchors: [], configuration: configuration, apiKey: apiKey)
                guard !Task.isCancelled else { return }
                imageProbeResult = result.blocks.map(\.original).joined(separator: "\n")
            } catch {
                guard !Task.isCancelled else { return }
                imageProbeResult = settings.text(error.localizedDescription)
            }
            testingImage = false
        }
    }

    private func testTranslation() {
        cancelTest()
        let sample = probe, configuration = service.configuration, apiKey = key, target = settings.target
        let block = RecognizedBlock(id: UUID(), original: sample.text, translation: sample.text, boundingBox: .zero, confidence: 1, placement: .textOnly)
        testing = true
        testTask = Task {
            do {
                let result = try await OpenAIClient().translate([block], source: sample.languageName, target: target.name,
                    configuration: configuration, apiKey: apiKey)
                guard !Task.isCancelled else { return }
                probeResult = result[block.id]
            } catch {
                guard !Task.isCancelled else { return }
                probeResult = settings.text(error.localizedDescription)
            }
            testing = false
        }
    }

    private func save() {
        // A service already approved for recognition or translation that now
        // points somewhere else (endpoint or model) is approved again here,
        // while it is being edited, instead of interrupting the next translation.
        let previous = settings.serviceCatalog.services.first { $0.id == service.id }
        let approved = AIProfile.allCases.filter { profile in previous.map { settings.hasConsent(for: profile, service: $0) } ?? false }
        if let profile = approved.first, previous?.consentID != service.consentID, (try? service.validate()) != nil {
            consent = CloudConsentRequest(profile: profile, service: service) {
                for other in approved where other != profile { settings.grantConsent(for: other, service: service) }
                commit()
            }
        } else { commit() }
    }

    private func commit() {
        do {
            service.name = service.name.trimmingCharacters(in: .whitespacesAndNewlines)
            try settings.saveService(service, keyReplacement: key == loadedKey ? nil : key)
            key = ""; loadedKey = ""
            didSave?(service)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

/// Shown where a service is chosen: this is the moment to decide whether
/// screenshots or text may leave the device, not the middle of a translation.
struct CloudConsentRequest: Identifiable {
    let id = UUID()
    let profile: AIProfile
    let service: SavedAIService
    let proceed: () -> Void
}

extension View {
    func cloudConsentAlert(_ request: Binding<CloudConsentRequest?>, settings: AppSettings) -> some View {
        alert("Send data to this AI service?", isPresented: Binding(get: { request.wrappedValue != nil }, set: { if !$0 { request.wrappedValue = nil } }), presenting: request.wrappedValue) { pending in
            Button("Allow") {
                settings.grantConsent(for: pending.profile, service: pending.service)
                pending.proceed()
            }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            let host = (try? pending.service.configuration.endpoint().host) ?? pending.service.name
            Text(verbatim: pending.service.name + " · " + host + "\n"
                + settings.text(pending.profile == .ocr ? "Screenshots you translate are sent to this service for recognition." : "Recognized text is sent to this service for translation.")
                + " " + settings.text("Your provider may charge for requests and apply its own retention policy. You can revoke this in Privacy settings."))
        }
    }
}

/// The order AI services are tried in for one job. The first is used; a later
/// one takes over when an earlier one fails or reaches its spending limit;
/// the on-device engine is always the last resort (and the only one when the
/// order is empty). Rows are dragged to reorder and swiped to remove; adding
/// happens in the same list, where the new service will appear.
struct EngineSelectionView: View {
    @EnvironmentObject private var settings: AppSettings
    let profile: AIProfile
    @State private var error: String?
    @State private var consent: CloudConsentRequest?
    @State private var editing: SavedAIService?
    @State private var creating = false
    @State private var created: SavedAIService?

    private var chain: [SavedAIService] { settings.chain(for: profile) }
    private var unused: [SavedAIService] {
        let used = Set(chain.map(\.id))
        return settings.serviceCatalog.services.filter { !used.contains($0.id) && (profile != .ocr || $0.supportsVision) }
    }

    var body: some View {
        List {
            orderSection
            if profile == .ocr { assistSection } else { appleSection }
            Section {
                NavigationLink { AIServicesView() } label: { Label("Manage AI Services", systemImage: "server.rack") }
            } footer: {
                Text(LocalizedStringKey(profile == .ocr ? "Only services with image input enabled are offered for OCR." : "Keys, prices and spending limits are set per service."))
            }
        }
        .modifier(ServiceReordering(move: moveServices))
        .navigationTitle(LocalizedStringKey(profile == .ocr ? "OCR Engine" : "Translation Engine"))
        .sheet(item: $editing) { service in
            NavigationStack { AIServiceEditor(service: service) }
        }
        // The new service joins the order once the sheet is gone: its
        // permission question cannot appear on top of a closing sheet.
        .sheet(isPresented: $creating, onDismiss: addCreated) {
            NavigationStack { ServicePresetPicker { created = $0 } }
        }
        .alert("Could Not Save", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) { error = nil }
        } message: { Text(settings.text(error ?? "")) }
        .cloudConsentAlert($consent, settings: settings)
    }

    private var orderSection: some View {
        Section {
            orderedRows
            addMenu
            HStack(spacing: 10) {
                number(chain.count + 1)
                Label(LocalizedStringKey(profile == .ocr ? "Apple Vision · Free" : "Apple Translation · Free"), systemImage: "apple.logo")
                Spacer()
                Text(LocalizedStringKey(chain.isEmpty ? "In use" : "Last resort")).font(.caption).foregroundStyle(.secondary)
            }
        } header: { Text("Order of Use") } footer: {
            Text("Touch and hold a service, then drag it to change the order. Swipe left to remove it. The first one is used; when it fails or reaches its spending limit the next one takes over, and you are told. The on-device engine is free and always last.")
        }
    }

    /// iOS 27 reorders by identity, so a change arriving from iCloud during the
    /// drag cannot move the wrong service. iOS 26 reports row numbers instead.
    @ViewBuilder private var orderedRows: some View {
        let rows = ForEach(chain) { service in
            row(service, at: chain.firstIndex { $0.id == service.id } ?? 0)
        }
        #if compiler(>=6.4)
        if #available(iOS 27.0, *), !reorderTrialUsesOnMove { rows.reorderable() } else { rows.onMove(perform: moveRows) }
        #else
        rows.onMove(perform: moveRows)
        #endif
    }

    private func moveRows(_ offsets: IndexSet, to destination: Int) {
        var ids = chain.map(\.id)
        ids.move(fromOffsets: offsets, toOffset: destination)
        setChain(ids)
    }

    /// `target` is the service the moved ones were dropped in front of; none
    /// means the end of the order.
    private func moveServices(_ moved: [UUID], before target: UUID?) {
        if let target, moved.contains(target) { return }
        var ids = chain.map(\.id).filter { !moved.contains($0) }
        let index = target.flatMap { id in ids.firstIndex(of: id) } ?? ids.endIndex
        ids.insert(contentsOf: moved, at: index)
        setChain(ids)
    }

    private func number(_ value: Int) -> some View {
        Text(verbatim: String(value)).font(.footnote.monospacedDigit().weight(.semibold)).foregroundStyle(.secondary).frame(width: 16)
    }

    private func row(_ service: SavedAIService, at index: Int) -> some View {
        HStack(spacing: 10) {
            number(index + 1)
            ServiceRow(service: service)
            Spacer()
            if settings.isOverLimit(service) { Text("Limit reached").font(.caption).foregroundStyle(.orange) }
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .onTapGesture { editing = service }
        .swipeActions {
            Button("Remove", role: .destructive) { setChain(chain.map(\.id).filter { $0 != service.id }) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("order." + service.name)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: Text("Move Up")) { move(index, by: -1) }
        .accessibilityAction(named: Text("Move Down")) { move(index, by: 1) }
    }

    /// Saved services not yet in this order, or a new one.
    private var addMenu: some View {
        Menu {
            ForEach(unused) { service in
                Button { add(service) } label: { Text(verbatim: service.name); Text(verbatim: service.configuration.model) }
            }
            if !unused.isEmpty { Divider() }
            Button("New AI Service…", systemImage: "plus") { creating = true }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "plus.circle.fill").foregroundStyle(.green).frame(width: 16)
                Text("Add AI Service")
                Spacer()
            }.contentShape(Rectangle())
        }.accessibilityIdentifier("order.add")
    }

    private var appleSection: some View {
        Section {
            Toggle("Translate with Apple Intelligence", isOn: $settings.appleIntelligenceTranslation)
        } header: { Text("Apple Translation") } footer: {
            Text("More fluent on-device translations, but slower. Devices without Apple Intelligence keep using the standard models, which also take over if it declines a text.")
        }
    }

    /// Whether the services above read every screenshot, or only the ones the
    /// device could not read reliably — and whether to ask first.
    private var assistSection: some View {
        Section {
            Toggle("AI Assistance (only when needed)", isOn: $settings.aiAssistEnabled)
            if settings.aiAssistEnabled {
                Toggle("Ask before using AI", isOn: $settings.aiAssistAsks)
            }
        } footer: {
            Text(LocalizedStringKey(chain.isEmpty
                ? "Add an AI service to the order above to use this."
                : "On: Apple Vision reads first, and the services above are used only when its reading looks unreliable (handwriting, stylised lettering, unread speech bubbles). Off: the services above read every screenshot."))
        }.disabled(chain.isEmpty)
    }

    private func addCreated() {
        guard let service = created else { return }
        created = nil
        if profile == .ocr && !service.supportsVision { error = "This service is configured for text only. Select a vision-capable model for OCR." }
        else { add(service) }
    }

    private func add(_ service: SavedAIService) {
        let ids = chain.map(\.id) + [service.id]
        if settings.hasConsent(for: profile, service: service) { setChain(ids) }
        else { consent = CloudConsentRequest(profile: profile, service: service) { setChain(ids) } }
    }

    private func move(_ index: Int, by offset: Int) {
        var ids = chain.map(\.id)
        guard ids.indices.contains(index), ids.indices.contains(index + offset) else { return }
        ids.swapAt(index, index + offset)
        setChain(ids)
    }

    private func setChain(_ ids: [UUID]) {
        do { try settings.setChain(ids, for: profile) }
        catch { self.error = error.localizedDescription }
    }
}

private let reorderTrialUsesOnMove = ProcessInfo.processInfo.arguments.contains("--ui-test-on-move")

private struct ServiceReordering: ViewModifier {
    let move: ([UUID], UUID?) -> Void

    func body(content: Content) -> some View {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *), !reorderTrialUsesOnMove {
            content.reorderContainer(for: SavedAIService.self) { change in
                switch change.destination.position {
                case .before(let id): move(change.sources, id)
                case .end: move(change.sources, nil)
                }
            }
        } else { content }
        #else
        content
        #endif
    }
}

struct ProviderIcon: View {
    let preset: AIProviderPreset
    var body: some View {
        Group {
            if preset == .other {
                Image(systemName: "slider.horizontal.3").resizable().scaledToFit().foregroundStyle(.blue).padding(5)
            } else {
                Image("provider-" + preset.rawValue).renderingMode(.original).resizable().scaledToFit().padding(3)
            }
        }.background(.white, in: RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
    }
}
