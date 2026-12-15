#if os(Linux)
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// On Apple platforms these delegate methods are optional. Linux Foundation
// declares them as requirements, so provide the same do-nothing defaults.
extension URLSessionWebSocketDelegate {
    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {}
    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {}
}

/// Linux Foundation sends WebSocket open and close events only to the session's
/// delegate, not to `task.delegate`. Each channel's session uses a relay that
/// forwards those events to the channel's handshake delegate. Like that
/// delegate, the relay refuses redirects.
final class ChannelRelay: RedirectBlocker, URLSessionWebSocketDelegate, @unchecked Sendable {
    var target: URLSessionWebSocketDelegate?

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        target?.urlSession(session, webSocketTask: webSocketTask, didOpenWithProtocol: `protocol`)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        target?.urlSession(session, webSocketTask: webSocketTask, didCloseWith: closeCode, reason: reason)
    }
}
#endif

#if os(Linux)
/// Tests trust their own certificate for the loopback channel server.
enum ChannelTLS {
    /// A PEM file of certificates that replaces the system's trusted authorities.
    nonisolated(unsafe) static var trustedCertificateFile: String?
}
#endif
