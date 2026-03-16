import Foundation

struct HostedGatewayLoginSelection: Sendable, Equatable {
    let currentURLString: String
    let websocketHeaders: [String: String]
}

enum HostedGatewayWebAuth {
    static func overviewURL(
        from raw: String,
        tokenOverride: String? = nil,
        passwordOverride: String? = nil) -> URL?
    {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty
        else {
            return nil
        }

        let resolvedToken = normalizedAuthValue(tokenOverride)
            ?? normalizedAuthValue(components.queryItems?.first(where: { $0.name.lowercased() == "token" })?.value)
        let resolvedPassword = normalizedAuthValue(passwordOverride)
            ?? normalizedAuthValue(components.queryItems?.first(where: { $0.name.lowercased() == "password" })?.value)
        let authItems = [
            resolvedToken.map { URLQueryItem(name: "token", value: $0) },
            resolvedPassword.map { URLQueryItem(name: "password", value: $0) },
        ].compactMap { $0 }

        switch scheme {
        case "https", "http":
            var overview = components
            overview.scheme = scheme
            overview.path = "/af/openclaw/overview"
            overview.fragment = nil
            overview.queryItems = authItems.isEmpty ? nil : authItems
            return overview.url
        case "wss", "ws":
            var overview = URLComponents()
            overview.scheme = scheme == "wss" ? "https" : "http"
            overview.host = host
            overview.port = components.port
            overview.path = "/af/openclaw/overview"
            overview.queryItems = authItems.isEmpty ? nil : authItems
            return overview.url
        default:
            return nil
        }
    }

    private static func normalizedAuthValue(_ raw: String?) -> String? {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    static func websocketHeaders(currentPageURL: URL, cookies: [HTTPCookie]) -> [String: String] {
        var headers: [String: String] = [
            "Origin": originString(for: currentPageURL),
            "Referer": currentPageURL.absoluteString,
        ]

        if let cookieHeader = cookieHeader(for: cookies, currentPageURL: currentPageURL) {
            headers["Cookie"] = cookieHeader
        }

        return headers
    }

    static func shouldAutoRedirectToOverview(
        currentURL: URL,
        targetOverviewURLString: String?,
        overviewRedirectIssued: Bool) -> Bool
    {
        guard !overviewRedirectIssued else { return false }
        guard let targetOverviewURLString,
              let targetOverviewURL = URL(string: targetOverviewURLString)
        else {
            return false
        }
        if isHostedOverviewURL(currentURL) { return false }
        if isAuthFlowURL(currentURL) { return false }
        guard isFeishuOrMiaodaURL(currentURL) else { return false }
        return currentURL.absoluteString != targetOverviewURL.absoluteString
    }

    static func isHostedOverviewURL(_ url: URL) -> Bool {
        let lower = url.absoluteString.lowercased()
        return lower.contains("/af/openclaw/overview") || lower.contains("/af/openclaw/chat")
    }

    static func isAuthFlowURL(_ url: URL) -> Bool {
        let lower = url.absoluteString.lowercased()
        return lower.contains("miaoda") || lower.contains("/sso") || lower.contains("passport") || lower.contains("login")
    }

    static func isFeishuOrMiaodaURL(_ url: URL) -> Bool {
        let lower = url.absoluteString.lowercased()
        let host = (url.host ?? "").lowercased()
        return host.contains("feishu.cn") || host.contains("larksuite.com") || lower.contains("miaoda")
    }

    static func cookieHeader(for cookies: [HTTPCookie], currentPageURL: URL) -> String? {
        let matched = cookies.filter { cookie in
            matches(cookie: cookie, requestURL: currentPageURL)
        }
        guard !matched.isEmpty else { return nil }
        return matched
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: "; ")
    }

    private static func originString(for url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme,
              let host = components.host
        else {
            return url.absoluteString
        }

        components.path = ""
        components.query = nil
        components.fragment = nil

        let defaultPort = (scheme.lowercased() == "https") ? 443 : 80
        if components.port == defaultPort {
            components.port = nil
        }

        return components.url?.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            ?? "\(scheme)://\(host)"
    }

    private static func matches(cookie: HTTPCookie, requestURL: URL) -> Bool {
        guard let host = requestURL.host?.lowercased(), !host.isEmpty else { return false }

        if let expiresDate = cookie.expiresDate, expiresDate <= Date() {
            return false
        }

        if cookie.isSecure && requestURL.scheme?.lowercased() != "https" {
            return false
        }

        guard domainMatches(cookieDomain: cookie.domain, host: host) else { return false }
        return pathMatches(cookiePath: cookie.path, requestPath: normalizedRequestPath(requestURL))
    }

    private static func normalizedRequestPath(_ url: URL) -> String {
        let path = url.path.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? "/" : path
    }

    private static func domainMatches(cookieDomain: String, host: String) -> Bool {
        let raw = cookieDomain
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let allowsSubdomains = raw.hasPrefix(".")
        let normalized = raw.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !normalized.isEmpty else { return false }
        if host == normalized { return true }
        return allowsSubdomains && host.hasSuffix("." + normalized)
    }

    private static func pathMatches(cookiePath: String, requestPath: String) -> Bool {
        let normalizedCookiePath = cookiePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = normalizedCookiePath.isEmpty ? "/" : normalizedCookiePath
        if path == "/" { return true }
        if requestPath == path { return true }
        let prefix = path.hasSuffix("/") ? String(path.dropLast()) : path
        return requestPath.hasPrefix(prefix + "/")
    }
}
