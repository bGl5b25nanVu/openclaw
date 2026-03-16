import Foundation
import OpenClawKit

struct GatewaySetupPayload: Codable {
    var url: String?
    var host: String?
    var port: Int?
    var tls: Bool?
    var token: String?
    var password: String?
}

enum GatewaySetupCode {
    static func decode(raw: String) -> GatewaySetupPayload? {
        if let payload = decodeFromJSON(raw) {
            return payload
        }
        if let decoded = decodeBase64Payload(raw),
           let payload = decodeFromJSON(decoded)
        {
            return payload
        }
        if let link = HostedGatewayURLResolver.resolve(raw: raw) {
            return GatewaySetupPayload(
                url: link.websocketURL?.absoluteString,
                host: link.host,
                port: link.port,
                tls: link.tls,
                token: link.token,
                password: link.password)
        }
        return nil
    }

    private static func decodeFromJSON(_ json: String) -> GatewaySetupPayload? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(GatewaySetupPayload.self, from: data)
    }

    private static func decodeBase64Payload(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = trimmed
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let padding = normalized.count % 4
        let padded = padding == 0 ? normalized : normalized + String(repeating: "=", count: 4 - padding)
        guard let data = Data(base64Encoded: padded) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

enum HostedGatewayURLResolver {
    static func resolve(raw: String, tokenOverride: String? = nil, passwordOverride: String? = nil) -> GatewayConnectDeepLink? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let link = GatewayConnectDeepLink.fromHostedGatewayURL(
            trimmed,
            tokenOverride: tokenOverride,
            passwordOverride: passwordOverride)
        {
            return link
        }
        if let url = URL(string: trimmed),
           let route = DeepLinkParser.parse(url),
           case let .gateway(link) = route
        {
            return link
        }
        return nil
    }

    static func isHostedGatewayInput(_ raw: String) -> Bool {
        self.resolve(raw: raw) != nil
    }

    static func suggestedLoginURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let host = components.host?.lowercased()
        else {
            return nil
        }
        let team = host.split(separator: "-").first.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !team.isEmpty else { return nil }
        return URL(string: "https://\(team).feishu.cn")
    }
}

