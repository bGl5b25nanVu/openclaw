import Foundation
import Network

public enum DeepLinkRoute: Sendable, Equatable {
    case agent(AgentDeepLink)
    case gateway(GatewayConnectDeepLink)
}

public struct GatewayConnectDeepLink: Codable, Sendable, Equatable {
    public let host: String
    public let port: Int
    public let tls: Bool
    public let token: String?
    public let password: String?
    public let urlString: String?

    public init(
        host: String,
        port: Int,
        tls: Bool,
        token: String?,
        password: String?,
        urlString: String? = nil)
    {
        self.host = host
        self.port = port
        self.tls = tls
        self.token = token
        self.password = password
        self.urlString = urlString?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    fileprivate static func isLoopbackHost(_ raw: String) -> Bool {
        var host = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host.hasSuffix(".") {
            host.removeLast()
        }
        if let zoneIndex = host.firstIndex(of: "%") {
            host = String(host[..<zoneIndex])
        }
        if host.isEmpty {
            return false
        }
        if host == "localhost" || host == "0.0.0.0" || host == "::" {
            return true
        }

        if let ipv4 = IPv4Address(host) {
            return ipv4.rawValue.first == 127
        }
        if let ipv6 = IPv6Address(host) {
            let bytes = Array(ipv6.rawValue)
            let isV6Loopback = bytes[0..<15].allSatisfy { $0 == 0 } && bytes[15] == 1
            if isV6Loopback {
                return true
            }
            let isMappedV4 = bytes[0..<10].allSatisfy { $0 == 0 } && bytes[10] == 0xFF && bytes[11] == 0xFF
            return isMappedV4 && bytes[12] == 127
        }

        return false
    }

    public var websocketURL: URL? {
        if let urlString = self.urlString,
           let url = URL(string: urlString)
        {
            return url
        }
        let scheme = self.tls ? "wss" : "ws"
        return URL(string: "\(scheme)://\(self.host):\(self.port)")
    }

    /// Parse a hosted OpenClaw overview/chat URL and convert it into the direct WebSocket
    /// endpoint used by native clients (`/ws`, same host, token copied into the query string).
    public static func fromHostedGatewayURL(
        _ raw: String,
        tokenOverride: String? = nil,
        passwordOverride: String? = nil) -> GatewayConnectDeepLink?
    {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let parsed = URLComponents(string: trimmed),
              let scheme = parsed.scheme?.lowercased(),
              let hostname = parsed.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !hostname.isEmpty
        else {
            return nil
        }

        let overrideToken = tokenOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        let overridePassword = passwordOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = (overrideToken?.isEmpty == false)
            ? overrideToken
            : parsed.queryItems?.first(where: { $0.name == "token" })?.value
        let password = (overridePassword?.isEmpty == false)
            ? overridePassword
            : parsed.queryItems?.first(where: { $0.name == "password" })?.value

        switch scheme {
        case "https", "http":
            let lowerPath = parsed.path.lowercased()
            guard lowerPath.contains("/af/openclaw/overview") || lowerPath.contains("/af/openclaw/chat") else {
                return nil
            }
            var ws = URLComponents()
            ws.scheme = scheme == "https" ? "wss" : "ws"
            ws.host = hostname
            ws.port = parsed.port ?? (scheme == "https" ? 443 : 80)
            ws.path = "/ws"
            if let token, !token.isEmpty {
                ws.queryItems = [URLQueryItem(name: "token", value: token)]
            }
            guard let websocketURL = ws.url else { return nil }
            let tls = ws.scheme == "wss"
            if !tls, !Self.isLoopbackHost(hostname) {
                return nil
            }
            return GatewayConnectDeepLink(
                host: hostname,
                port: ws.port ?? (tls ? 443 : 80),
                tls: tls,
                token: token,
                password: password,
                urlString: websocketURL.absoluteString)
        case "wss", "ws":
            let tls = scheme == "wss"
            if !tls, !Self.isLoopbackHost(hostname) {
                return nil
            }
            var websocket = parsed
            websocket.port = parsed.port ?? (tls ? 443 : 18789)
            var items = parsed.queryItems ?? []
            if let token, !token.isEmpty {
                items.removeAll { $0.name == "token" }
                items.append(URLQueryItem(name: "token", value: token))
            }
            websocket.queryItems = items.isEmpty ? nil : items
            guard let websocketURL = websocket.url else { return nil }
            return GatewayConnectDeepLink(
                host: hostname,
                port: websocket.port ?? (tls ? 443 : 18789),
                tls: tls,
                token: token,
                password: password,
                urlString: websocketURL.absoluteString)
        default:
            return nil
        }
    }

    /// Parse a device-pair setup code (base64url-encoded JSON: `{url, token?, password?}`).
    public static func fromSetupCode(_ code: String) -> GatewayConnectDeepLink? {
        guard let data = Self.decodeBase64Url(code) else { return nil }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        guard let urlString = json["url"] as? String,
              let parsed = URLComponents(string: urlString),
              let hostname = parsed.host, !hostname.isEmpty
        else { return nil }

        let scheme = (parsed.scheme ?? "ws").lowercased()
        guard scheme == "ws" || scheme == "wss" else { return nil }
        let tls = scheme == "wss"
        if !tls, !Self.isLoopbackHost(hostname) {
            return nil
        }
        let port = parsed.port ?? (tls ? 443 : 18789)
        let token = json["token"] as? String
        let password = json["password"] as? String
        return GatewayConnectDeepLink(
            host: hostname,
            port: port,
            tls: tls,
            token: token,
            password: password,
            urlString: parsed.url?.absoluteString)
    }

    private static func decodeBase64Url(_ input: String) -> Data? {
        var base64 = input
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64.append(contentsOf: String(repeating: "=", count: 4 - remainder))
        }
        return Data(base64Encoded: base64)
    }
}

public struct AgentDeepLink: Codable, Sendable, Equatable {
    public let message: String
    public let sessionKey: String?
    public let thinking: String?
    public let deliver: Bool
    public let to: String?
    public let channel: String?
    public let timeoutSeconds: Int?
    public let key: String?

    public init(
        message: String,
        sessionKey: String?,
        thinking: String?,
        deliver: Bool,
        to: String?,
        channel: String?,
        timeoutSeconds: Int?,
        key: String?)
    {
        self.message = message
        self.sessionKey = sessionKey
        self.thinking = thinking
        self.deliver = deliver
        self.to = to
        self.channel = channel
        self.timeoutSeconds = timeoutSeconds
        self.key = key
    }
}

public enum DeepLinkParser {
    public static func parse(_ url: URL) -> DeepLinkRoute? {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "openclaw"
        else {
            return nil
        }
        guard let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }

        let query = (comps.queryItems ?? []).reduce(into: [String: String]()) { dict, item in
            guard let value = item.value else { return }
            dict[item.name] = value
        }

        switch host {
        case "agent":
            guard let message = query["message"],
                  !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                return nil
            }
            let deliver = (query["deliver"] as NSString?)?.boolValue ?? false
            let timeoutSeconds = query["timeoutSeconds"].flatMap { Int($0) }.flatMap { $0 >= 0 ? $0 : nil }
            return .agent(
                .init(
                    message: message,
                    sessionKey: query["sessionKey"],
                    thinking: query["thinking"],
                    deliver: deliver,
                    to: query["to"],
                    channel: query["channel"],
                    timeoutSeconds: timeoutSeconds,
                    key: query["key"]))

        case "gateway":
            guard let hostParam = query["host"],
                  !hostParam.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                return nil
            }
            let port = query["port"].flatMap { Int($0) } ?? 18789
            let tls = (query["tls"] as NSString?)?.boolValue ?? false
            if !tls, !GatewayConnectDeepLink.isLoopbackHost(hostParam) {
                return nil
            }
            return .gateway(
                .init(
                    host: hostParam,
                    port: port,
                    tls: tls,
                    token: query["token"],
                    password: query["password"]))

        default:
            return nil
        }
    }
}
