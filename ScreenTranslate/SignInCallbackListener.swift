#if !SCREEN_TRANSLATE_SHARE_EXTENSION
import Foundation
import Network
import SafariServices
import SwiftUI
import UIKit

/// Receives the browser's one request back from the sign-in page. OpenAI's
/// flow for open-source apps returns to http://127.0.0.1, which never leaves
/// the device; the listener exists only while the page is open.
@MainActor
final class SignInCallbackListener {
    private var listener: NWListener?
    private var port = NWEndpoint.Port.any
    private var started: CheckedContinuation<UInt16, Error>?
    private var waiting: CheckedContinuation<ChatGPTSignIn.Callback, Error>?
    private var accept: (String) -> Result<ChatGPTSignIn.Callback, Error>? = { _ in nil }
    private var background = UIBackgroundTaskIdentifier.invalid

    func start() async throws -> UInt16 {
        // Lets someone switch to another app for a one-time code.
        background = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.endBackgroundTask() } }
        return try await withCheckedThrowingContinuation { started = $0; open() }
    }

    /// Waits for the request `accept` recognises; others are turned away.
    func callback(accept: @escaping (String) -> Result<ChatGPTSignIn.Callback, Error>?) async throws -> ChatGPTSignIn.Callback {
        self.accept = accept
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled { continuation.resume(throwing: CancellationError()) } else { waiting = continuation }
            }
        } onCancel: { Task { @MainActor in self.finish(.failure(CancellationError())) } }
    }

    func stop() {
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        finish(.failure(CancellationError()))
        endBackgroundTask()
    }

    private func endBackgroundTask() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    private func finish(_ result: Result<ChatGPTSignIn.Callback, Error>) {
        waiting?.resume(with: result)
        waiting = nil
    }

    private func open() {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
        do {
            let listener = try NWListener(using: parameters)
            self.listener = listener
            listener.stateUpdateHandler = { [weak self] state in MainActor.assumeIsolated { self?.changed(to: state) } }
            listener.newConnectionHandler = { [weak self] connection in MainActor.assumeIsolated { self?.serve(connection) } }
            listener.start(queue: .main)
        } catch { started?.resume(throwing: error); started = nil }
    }

    private func changed(to state: NWListener.State) {
        switch state {
        case .ready:
            if let port = listener?.port { self.port = port; started?.resume(returning: port.rawValue); started = nil }
        case .failed(let error):
            listener?.cancel()
            if let started { started.resume(throwing: error); self.started = nil; return }
            // iOS closes the sockets of an app that was suspended for long.
            // The page still returns to the same address: listen there again.
            Task { try? await Task.sleep(for: .milliseconds(200)); if listener != nil { open() } }
        default: break
        }
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: .main)
        read(connection, received: Data())
    }

    private func read(_ connection: NWConnection, received: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                let received = received + (data ?? Data())
                guard let self, error == nil, received.count <= 65_536 else { connection.cancel(); return }
                if received.range(of: Data("\r\n\r\n".utf8)) != nil { self.answer(connection, request: received) }
                else if isComplete { connection.cancel() }
                else { self.read(connection, received: received) }
            }
        }
    }

    private func answer(_ connection: NWConnection, request: Data) {
        let line = String(decoding: request.prefix { $0 != 0x0D }, as: UTF8.self).split(separator: " ")
        let result = line.count == 3 && line[0] == "GET" ? accept(String(line[1])) : nil
        let page = result == nil ? "" : "<!doctype html><meta charset=utf-8><meta name=viewport content=\"width=device-width\"><body style=\"font:-apple-system-title2;text-align:center;padding-top:30vh\">AY Translate</body>"
        let head = "HTTP/1.1 " + (result == nil ? "404 Not Found" : "200 OK") + "\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        connection.send(content: Data((head + page).utf8), isComplete: true, completion: .contentProcessed { [weak self] _ in
            MainActor.assumeIsolated {
                connection.cancel()
                if let result { self?.finish(result) }
            }
        })
    }
}

/// The system's own browser inside the app: the app stays in front, so it can
/// receive the callback, and cannot see what is typed into the page.
struct SignInPage: UIViewControllerRepresentable {
    struct Address: Identifiable { let url: URL; var id: URL { url } }
    let address: Address
    let close: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(close: close) }
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: address.url)
        controller.dismissButtonStyle = .cancel
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}

    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let close: () -> Void
        init(close: @escaping () -> Void) { self.close = close }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) { close() }
    }
}
#endif
