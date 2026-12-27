import Combine
import Foundation

/// The public model list on this device: loaded from its small cached copy
/// and renewed at most twice a day, in the app only. The Share extension
/// reads prices from the saved services and never downloads the list.
@MainActor
final class ModelCatalogStore: ObservableObject {
    static let shared = ModelCatalogStore()
    @Published private(set) var catalog: AIModelCatalog
    private var refreshing: Task<Void, Never>?
    private let fileURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("model-catalog.json")

    private init() {
        catalog = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode(AIModelCatalog.self, from: $0) } ?? AIModelCatalog()
    }

    /// Returns when the list is current, or cannot be reached (then the
    /// cached copy stays in use). Concurrent callers share one download.
    func refresh() async {
        guard !ProcessingMemory.isExtension, Date().timeIntervalSince(catalog.fetchedAt) > 12 * 3600 else { return }
        if let refreshing { return await refreshing.value }
        let current = catalog
        let task = Task {
            if let renewed = await Self.download(replacing: current) {
                catalog = renewed
                try? JSONEncoder().encode(renewed).write(to: fileURL, options: .atomic)
            }
            refreshing = nil
        }
        refreshing = task
        await task.value
    }

    private nonisolated static func download(replacing old: AIModelCatalog) async -> AIModelCatalog? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: AIModelCatalog.source)
        if let etag = old.etag, !old.providers.isEmpty { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        guard let (data, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse else { return nil }
        var renewed = old
        if http.statusCode == 200, data.count <= 40_000_000, let providers = try? AIModelCatalog.providers(inModelsDev: data) {
            renewed.providers = providers
            renewed.etag = http.value(forHTTPHeaderField: "Etag")
        } else if http.statusCode != 304 { return nil }
        if let (rates, _) = try? await session.data(from: AIModelCatalog.exchangeRateSource), let rate = AIModelCatalog.yuanPerDollar(inRates: rates) {
            renewed.yuanPerDollar = rate
        }
        renewed.fetchedAt = Date()
        return renewed
    }
}
