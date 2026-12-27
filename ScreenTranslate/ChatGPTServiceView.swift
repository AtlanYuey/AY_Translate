import SwiftUI

/// The editor that fits a service: ChatGPT signs in, everything else has an
/// address and a key.
struct ServiceEditor: View {
    let service: SavedAIService
    var didSave: ((SavedAIService) -> Void)? = nil

    var body: some View {
        if service.preset == .chatGPT { ChatGPTServiceEditor(service: service, didSave: didSave) }
        else { AIServiceEditor(service: service, didSave: didSave) }
    }
}

/// Shown on a service that cannot answer until the user signs in, such as
/// one that arrived from another device through iCloud.
struct ChatGPTSignInHint: View {
    @ObservedObject var session: ChatGPTSession
    var body: some View {
        if !session.isSignedIn { Text("Not signed in").font(.caption).foregroundStyle(.orange) }
    }
}

private struct ChatGPTServiceEditor: View {
    @EnvironmentObject private var settings: AppSettings
    let service: SavedAIService
    let didSave: ((SavedAIService) -> Void)?
    var body: some View { ChatGPTServiceForm(service: service, didSave: didSave, session: settings.chatGPT) }
}

private struct ChatGPTServiceForm: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State var service: SavedAIService
    let didSave: ((SavedAIService) -> Void)?
    @ObservedObject var session: ChatGPTSession
    @ObservedObject private var catalog = ModelCatalogStore.shared
    @StateObject private var tester = ServiceTester()
    @State private var models: [ChatGPTPlan.Model] = []
    @State private var modelsNote: String?
    @State private var loading = false
    @State private var error: String?
    @State private var consent: CloudConsentRequest?
    @State private var signingOut = false
    #if !SCREEN_TRANSLATE_SHARE_EXTENSION
    @State private var page: SignInPage.Address?
    @State private var signingIn: Task<Void, Never>?
    @State private var finishing = false
    @State private var message: Message?

    /// Shown once the browser has closed: an alert cannot appear before.
    private enum Message { case welcome, problem(String) }
    @State private var waitingMessage: Message?
    @State private var pageIsOpen = false
    #endif

    private var form: some View {
        Form {
            Section {
                if let email = session.account.session?.registration.email { signedIn(email) } else { signedOut }
            } header: { Text("ChatGPT Account") } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Uses what your ChatGPT plan includes, without an API key. Go, Plus, Pro and Business plans can be used. Requests count towards the same limits as Codex and other connected apps. OpenAI offers this as a preview and may change it.")
                    Text("The sign-in stays in this device’s Keychain and is never synced. Sign in separately on each device.")
                }
            }
            if session.isSignedIn {
                modelSection
                ServiceTestSections(tester: tester, configuration: service.configuration, supportsVision: service.supportsVision, key: { [session] in try await session.accessToken() })
                usageSection
            }
        }
        .navigationTitle("ChatGPT")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(service.configuration.model.isEmpty) }
        }
        .task(id: session.isSignedIn) { await loadModels() }
        .onChange(of: service.configuration.model) { _, _ in
            tester.cancel()
            if let info = catalog.catalog.info(for: service.configuration) { service.supportsVision = info.readsImages }
        }
        .onChange(of: settings.target) { _, _ in tester.cancel() }
        .alert("Could Not Save", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) { error = nil }
        } message: { Text(settings.text(error ?? "")) }
        .cloudConsentAlert($consent, settings: settings)
    }

    #if SCREEN_TRANSLATE_SHARE_EXTENSION
    var body: some View { form.onDisappear { tester.cancel() } }
    private var signedOut: some View { Text("Open AY Translate to sign in to ChatGPT.") }
    #else
    var body: some View {
        form
            .onDisappear { tester.cancel(); if !pageIsOpen { signingIn?.cancel() } }
            .sheet(item: $page, onDismiss: pageClosed) { address in
                SignInPage(address: address) { page = nil }.ignoresSafeArea()
            }
            .alert(messageTitle, isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } }), presenting: message) { message in
                switch message {
                case .welcome: Button("Got it", role: .cancel) {}
                case .problem: Button("OK", role: .cancel) {}
                }
            } message: { message in
                switch message {
                case .welcome: Text("AI requests to this service are answered by your ChatGPT plan. You can check them, and set a limit for this app, in ChatGPT’s usage settings.")
                case .problem(let text): Text(settings.text(text))
                }
            }
    }

    private var messageTitle: LocalizedStringKey {
        if case .problem = message { "ChatGPT" } else { "You’re using your ChatGPT plan" }
    }

    @ViewBuilder private var signedOut: some View {
        ForEach(session.account.registrations) { registration in
            Button { signIn(as: registration) } label: {
                Text(verbatim: AppLocalization.formatted("Continue as %@", registration.email, language: settings.interfaceLanguage)).lineLimit(1)
            }.disabled(signingIn != nil)
        }
        Button { signIn(as: nil) } label: {
            HStack(spacing: 10) {
                if finishing { ProgressView().tint(Color(.systemBackground)) }
                else { Image(AIProviderPreset.chatGPT.iconName).renderingMode(.template).resizable().scaledToFit().frame(width: 22, height: 22) }
                Text("Continue with ChatGPT").font(.body.weight(.semibold))
            }
            .foregroundStyle(Color(.systemBackground))
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .background(Color.primary, in: Capsule())
        }
        .buttonStyle(.plain).disabled(signingIn != nil).accessibilityIdentifier("chatgpt.sign-in")
        .listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
    }

    private func signIn(as registration: ChatGPTAccount.Registration?) {
        guard signingIn == nil else { return }
        signingIn = Task {
            let listener = SignInCallbackListener()
            defer { listener.stop(); signingIn = nil; finishing = false }
            do {
                let attempt = try session.newAttempt(port: try await listener.start(), as: registration)
                pageIsOpen = true
                #if DEBUG
                page = SignInPage.Address(url: ChatGPTFixture.shared == nil ? attempt.authorizationURL : ChatGPTFixture.answer(to: attempt))
                #else
                page = SignInPage.Address(url: attempt.authorizationURL)
                #endif
                let callback = try await listener.callback(accept: attempt.callback)
                finishing = true
                page = nil
                try await session.complete(attempt, with: callback)
                if !UserDefaults.standard.bool(forKey: "chatgpt.welcomed") {
                    UserDefaults.standard.set(true, forKey: "chatgpt.welcomed")
                    show(.welcome)
                }
            } catch {
                page = nil
                if !(error is CancellationError) { show(.problem(error is LocalizedError ? error.localizedDescription : ChatGPTSignInError.failed.localizedDescription)) }
            }
        }
    }

    private func pageClosed() {
        #if DEBUG
        ChatGPTFixture.pageClosed()
        #endif
        pageIsOpen = false
        // Closed by hand: nothing will arrive any more.
        if !finishing { signingIn?.cancel() }
        if let next = waitingMessage { waitingMessage = nil; message = next }
    }

    private func show(_ next: Message) { if pageIsOpen { waitingMessage = next } else { message = next } }
    #endif

    @ViewBuilder private func signedIn(_ email: String) -> some View {
        LabeledContent { Text(verbatim: email).lineLimit(1).privacySensitive() } label: {
            HStack(spacing: 10) { ProviderIcon(preset: .chatGPT).frame(width: 28, height: 28); Text("Using ChatGPT plan") }
        }.accessibilityIdentifier("chatgpt.account")
        Link(destination: ChatGPTPlan.usagePage) { Label("Manage Usage", systemImage: "gauge.with.dots.needle.50percent") }
        Button(role: .destructive) {
            signingOut = true
            tester.cancel()
            Task {
                let confirmed = await session.signOut()
                signingOut = false
                #if !SCREEN_TRANSLATE_SHARE_EXTENSION
                if !confirmed { show(.problem("Signed out on this device, but ChatGPT could not be reached to end the session. You can also disconnect the app in ChatGPT’s settings.")) }
                #endif
            }
        } label: { Text("Sign Out") }.disabled(signingOut)
    }

    private var modelSection: some View {
        Section {
            TextField("Service Name", text: $service.name).textInputAutocapitalization(.never).autocorrectionDisabled()
            if models.isEmpty {
                HStack { Text(verbatim: service.configuration.model); Spacer(); if loading { ProgressView() } }
            } else {
                Picker("Model", selection: $service.configuration.model) {
                    ForEach(models) { Text(verbatim: $0.name).tag($0.id) }
                    if !models.contains(where: { $0.id == service.configuration.model }) {
                        Text(verbatim: service.configuration.model).tag(service.configuration.model)
                    }
                }.accessibilityIdentifier("chatgpt.model")
            }
            if let modelsNote {
                Text(settings.text(modelsNote)).font(.footnote).foregroundStyle(.secondary)
                Button { Task { await loadModels() } } label: { Label("Fetch Available Models", systemImage: "arrow.clockwise") }.disabled(loading)
            }
            Toggle("Supports Image Input", isOn: $service.supportsVision)
        } header: { Text("Model") }
    }

    private var usageSection: some View {
        let entry = settings.usageLedger.entry(for: service.id)
        return Section {
            LabeledContent("This month") { UsageFigures(usage: entry.monthUsage) }
            LabeledContent("Total") { UsageFigures(usage: entry.totalUsage) }
            if !entry.totalUsage.isEmpty {
                Button("Reset Usage Figures", role: .destructive) { settings.resetUsage(forService: service.id) }
            }
        } header: { Text("Usage") }
    }

    private func loadModels() async {
        guard session.isSignedIn else { models = []; modelsNote = nil; return }
        loading = true
        defer { loading = false }
        do {
            models = try await session.models()
            modelsNote = nil
            let isNew = service.configuration.model.isEmpty
            if isNew { service.configuration.model = models[0].id }
            loading = false
            await catalog.refresh()
            if isNew, let info = catalog.catalog.info(for: service.configuration) { service.supportsVision = info.readsImages }
        } catch is CancellationError {} catch { modelsNote = error.localizedDescription }
    }

    private func save() {
        if let request = settings.consentRequest(beforeSaving: service, then: commit) { consent = request } else { commit() }
    }

    private func commit() {
        do {
            service.name = service.name.trimmingCharacters(in: .whitespacesAndNewlines)
            try settings.saveService(service, keyReplacement: nil)
            didSave?(service)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
