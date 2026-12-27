// Modified for AY Translate by AtlanYuey (2026). See NOTICE.
//
//  ScreenTranslateApp.swift
//  ScreenTranslate
//
//  Created by Bahaa on 15/02/1448 AH.
//

import SwiftUI

@main
struct ScreenTranslateApp: App {
    @StateObject private var settings: AppSettings
    @StateObject private var history: HistoryStore
    @StateObject private var appState: AppState

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-test-reset") {
            let preferences = SharedAppContainer.preferences
            preferences.set("en", forKey: "interfaceLanguage")
            preferences.set("automatic", forKey: "defaultSourceLanguage")
            preferences.set("en", forKey: "defaultTargetLanguage")
            preferences.set(false, forKey: "saveTranslationHistory")
            // The Share extension draws with the font inside the app around it.
            let share = ProcessInfo.processInfo.arguments.contains("--ui-test-share")
            preferences.set(share ? "atlanyuey:rounded" : "system", forKey: "overlayFont")
            preferences.set(share, forKey: "showsUnchangedText")
            preferences.set("appleVision", forKey: "ocrEngine")
            preferences.set("apple", forKey: "translationEngine")
            // Isolate UI-test defaults from a previous shared-Keychain snapshot.
            try? KeychainStore().save("", for: .sharedPreferences)
            try? KeychainStore().save("", for: .chatGPT)
            UserDefaults.standard.removeObject(forKey: "chatgpt.welcomed")
            preferences.removeObject(forKey: "preferences.bridge.bootstrapped")
            preferences.removeObject(forKey: "ai.services.v1")
            if ProcessInfo.processInfo.arguments.contains("--ui-test-services") {
                var catalog = AIServiceCatalog()
                let services = ["Alpha", "Bravo", "Charlie"].map {
                    SavedAIService(name: $0, configuration: .init(baseURL: "https://example.invalid/v1", model: $0.lowercased()))
                }
                for service in services { try? catalog.upsert(service) }
                try? catalog.setChain(services.map(\.id), for: .translation)
                preferences.set(try? JSONEncoder().encode(catalog), forKey: "ai.services.v1")
                preferences.set("ai", forKey: "translationEngine")
            }
            preferences.synchronize()
            UserDefaults.standard.set(true, forKey: "hasCompletedOnboarding")
        }
        #endif
        let settings = AppSettings.shared
        let history = HistoryStore.shared
        _settings = StateObject(wrappedValue: settings)
        _history = StateObject(wrappedValue: history)
        _appState = StateObject(wrappedValue: AppState(settings: settings, history: history))
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--ui-test-share") { ShareExtensionTestHost() }
            else { mainContent }
            #else
            mainContent
            #endif
        }
    }

    private var mainContent: some View {
            ContentView()
                .environmentObject(settings)
                .environmentObject(history)
                .environmentObject(appState)
                .environment(\.locale, settings.interfaceLocale)
                .environment(\.layoutDirection, settings.interfaceLayoutDirection)
    }
}
