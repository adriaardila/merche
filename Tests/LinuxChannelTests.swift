#if os(Linux)
import CSoup
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import Merche

/// The live channel against a local WebSocket server over TLS, with the transport the
/// app really uses. Ubuntu 24.04's libcurl has no WebSocket support, so this fails there
/// when the channel depends on Foundation's URLSessionWebSocketTask.
final class LinuxChannelTests: XCTestCase {
    private var folder: URL!
    private var server: LoopbackChannelServer!
    private var log: RequestLog!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "merche-canal-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (certificate, key) = try LoopbackChannelServer.makeCertificate(in: folder)
        ChannelTLS.trustedCertificateFile = certificate.path
        let fixture = try XCTUnwrap(Bundle.fixtures.url(forResource: "telemetry", withExtension: "pb"))
        server = try LoopbackChannelServer(certificate: certificate, key: key, frame: Data(contentsOf: fixture))
    }

    override func tearDown() {
        server?.stop()
        ChannelTLS.trustedCertificateFile = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private func service(path: String) throws -> MercedesService {
        let connection = try Connection(base: "https://127.0.0.1:\(server.port)", consumption: "",
                                        events: "wss://127.0.0.1:\(server.port)\(path)", token: "prueba", country: "ES")
        log = RequestLog()
        return MercedesService(connection, session: URLSession(configuration: .ephemeral), log: log)
    }

    /// Waits up to 15 seconds for `condition`, letting the main actor run meanwhile.
    @MainActor
    private func wait(_ what: String, _ condition: () -> Bool) async {
        let deadline = Date.now.addingTimeInterval(15)
        while !condition() && Date.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(condition(), "Timed out waiting for \(what)")
    }

    /// The channel opens with the session's headers, decodes the server's binary frame
    /// and sends what the controls submit.
    @MainActor
    func testChannelReceivesAndSendsBinaryFrames() async throws {
        let service = try service(path: "/canal")
        defer { service.close() }
        var events: [StatusEvent] = []
        var submit: VehicleControls.Submission?
        var failure: Error?
        let listening = Task { @MainActor in
            do {
                try await service.listen(channel: { submit = $0 }, pendingItems: { Data() }, result: { _ in },
                                         receive: { events.append($0) })
            } catch {
                failure = error
            }
        }
        await wait("two telemetry events") { events.count == 2 || failure != nil }
        XCTAssertNil(failure)
        XCTAssertEqual(Set(events.map(\.branch)), [.typed, .vep])
        await wait("the channel to accept commands") { submit != nil || failure != nil }
        try await submit?(Data("orden".utf8))
        let server = server!
        await wait("the server to receive the command") { server.received.contains(Data("orden".utf8)) }
        XCTAssertEqual(server.authorizations, ["prueba"])

        listening.cancel()
        _ = await listening.value
        XCTAssertNil(submit, "Closing the channel withdraws the command sender")
        XCTAssertEqual(log.calls.first?.status, tr("Canal cerrado"))
    }

    /// A rejected handshake reports its HTTP status, which drives the token refresh.
    @MainActor
    func testRejectedHandshakeReportsItsStatus() async throws {
        let service = try service(path: "/rechazo")
        defer { service.close() }
        do {
            try await service.listen(channel: { _ in }, pendingItems: { Data() }, result: { _ in }, receive: { _ in })
            XCTFail("The handshake should fail")
        } catch AppError.http(let status) {
            XCTAssertEqual(status, 401)
        }
    }
}

/// A WebSocket server on 127.0.0.1 over TLS, built with libsoup. On `/canal` it records the
/// Authorization header, sends `frame` and records what the client sends. `/rechazo` answers 401.
final class LoopbackChannelServer: @unchecked Sendable {
    private final class Recorder: @unchecked Sendable {
        let frame: Data
        let state = OSAllocatedUnfairLock(initialState: (authorizations: [String](), received: [Data]()))
        var connections: [OpaquePointer] = [] // Used only on the GLib thread.
        init(frame: Data) { self.frame = frame }
    }

    let port: Int
    private let recorder: Recorder
    private let server: UnsafeMutableRawPointer

    var authorizations: [String] { recorder.state.withLock { $0.authorizations } }
    var received: [Data] { recorder.state.withLock { $0.received } }

    /// A self-signed certificate for 127.0.0.1, made with the openssl command.
    static func makeCertificate(in folder: URL) throws -> (certificate: URL, key: URL) {
        let certificate = folder.appending(path: "servidor.pem"), key = folder.appending(path: "clave.pem")
        let openssl = Process()
        openssl.executableURL = URL(filePath: "/usr/bin/env")
        openssl.arguments = ["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                             "-subj", "/CN=127.0.0.1", "-addext", "subjectAltName=IP:127.0.0.1",
                             "-keyout", key.path, "-out", certificate.path]
        openssl.standardOutput = FileHandle.nullDevice
        openssl.standardError = FileHandle.nullDevice
        try openssl.run()
        openssl.waitUntilExit()
        guard openssl.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
        return (certificate, key)
    }

    init(certificate: URL, key: URL, frame: Data) throws {
        let recorder = Recorder(frame: frame)
        self.recorder = recorder
        let context = Unmanaged.passUnretained(recorder).toOpaque()
        let result: Result<(UnsafeMutableRawPointer, Int), Error> = GLibThread.shared.sync {
            var error: UnsafeMutablePointer<GError>?
            guard let tls = g_tls_certificate_new_from_files(certificate.path, key.path, &error) else {
                return .failure(URLError(.secureConnectionFailed, userInfo: [NSLocalizedDescriptionKey: takeErrorMessage(error) ?? "TLS"]))
            }
            let server = UnsafeMutableRawPointer(g_object_new_with_properties(soup_server_get_type(), 0, nil, nil)!)
            let soup = server.assumingMemoryBound(to: SoupServer.self)
            soup_server_set_tls_certificate(soup, tls)
            g_object_unref(UnsafeMutableRawPointer(tls))
            soup_server_add_websocket_handler(soup, "/canal", nil, nil, { _, message, _, connection, data in
                let recorder = Unmanaged<Recorder>.fromOpaque(data!).takeUnretainedValue()
                let headers = soup_server_message_get_request_headers(message)
                let authorization = soup_message_headers_get_one(headers, "Authorization").map { String(cString: $0) } ?? ""
                recorder.state.withLock { $0.authorizations.append(authorization) }
                g_object_ref(UnsafeMutableRawPointer(connection))
                recorder.connections.append(connection!)
                onWebSocketMessage(connection) { _, data in recorder.state.withLock { $0.received.append(data) } }
                recorder.frame.withUnsafeBytes { bytes in
                    soup_websocket_connection_send_binary(connection, bytes.baseAddress, gsize(bytes.count))
                }
            }, context, nil)
            soup_server_add_handler(soup, "/rechazo", { _, message, _, _, _ in
                soup_server_message_set_status(message, 401, nil)
            }, nil, nil)
            let flags = SoupServerListenOptions(rawValue: SOUP_SERVER_LISTEN_HTTPS.rawValue | SOUP_SERVER_LISTEN_IPV4_ONLY.rawValue)
            guard soup_server_listen_local(soup, 0, flags, &error) != 0 else {
                g_object_unref(server)
                return .failure(URLError(.cannotConnectToHost, userInfo: [NSLocalizedDescriptionKey: takeErrorMessage(error) ?? "listen"]))
            }
            let uris = soup_server_get_uris(soup)
            let port = uris.map { Int(g_uri_get_port(OpaquePointer($0.pointee.data))) } ?? 0
            g_slist_free_full(uris) { g_uri_unref(OpaquePointer($0)) }
            return .success((server, port))
        }
        (server, port) = try result.get()
    }

    func stop() {
        let server = server, recorder = recorder
        GLibThread.shared.sync {
            for connection in recorder.connections { g_object_unref(UnsafeMutableRawPointer(connection)) }
            recorder.connections = []
            soup_server_disconnect(server.assumingMemoryBound(to: SoupServer.self))
            g_object_unref(server)
        }
    }
}
#endif
