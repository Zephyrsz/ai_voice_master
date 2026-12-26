import Foundation
import Security

enum VoiceError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        if case let .message(text) = self { return text }
        return nil
    }
}

struct Socket {
    let task: URLSessionWebSocketTask

    init(host: String, path: String, token: String) throws {
        guard let url = URL(string: host + path), url.scheme == "wss", url.host != nil else {
            throw VoiceError.message("请输入有效的 WSS 网关地址。")
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        task = GatewayTrust.session.webSocketTask(with: request)
        task.resume()
    }

    func send(_ json: [String: Any]) async throws {
        let data = try JSONSerialization.data(withJSONObject: json)
        try await task.send(.string(String(decoding: data, as: UTF8.self)))
    }

    func close() { task.cancel(with: .goingAway, reason: nil) }

    static func decode(_ frame: URLSessionWebSocketTask.Message) throws -> [String: Any] {
        guard case let .string(text) = frame,
              let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else {
            throw VoiceError.message("服务器返回了无效的消息。")
        }
        if json["type"] as? String == "error" || json["error"] != nil {
            throw VoiceError.message("服务无法完成当前请求。")
        }
        return json
    }
}

final class GatewayTrust: NSObject, URLSessionDelegate {
    static let session = URLSession(configuration: .ephemeral, delegate: GatewayTrust(), delegateQueue: nil)

    func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.host == "8.219.245.79",
              challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let url = Bundle.main.url(forResource: "wuying", withExtension: "der"),
              let bytes = try? Data(contentsOf: url),
              let anchor = SecCertificateCreateWithData(nil, bytes as CFData) else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        guard SecTrustSetAnchorCertificates(trust, [anchor] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

