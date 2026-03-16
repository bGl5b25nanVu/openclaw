import Foundation
import Testing
@testable import OpenClaw

struct HostedGatewayWebAuthTests {
    @Test func overviewURLBuildsFromHostedOverviewInput() {
        let url = HostedGatewayWebAuth.overviewURL(
            from: "https://example.aiforce.run/af/openclaw/chat?session=agent:main:main&token=abc")

        #expect(url?.absoluteString == "https://example.aiforce.run/af/openclaw/overview?token=abc")
    }

    @Test func overviewURLBuildsFromWebSocketInput() {
        let url = HostedGatewayWebAuth.overviewURL(from: "wss://example.aiforce.run/af/openclaw", tokenOverride: "abc")

        #expect(url?.absoluteString == "https://example.aiforce.run/af/openclaw/overview?token=abc")
    }

    @Test func websocketHeadersUseOverviewURLForCookieFiltering() {
        let now = Date()
        let cookie = HTTPCookie(properties: [
            .domain: "example.aiforce.run",
            .path: "/af/openclaw",
            .name: "session",
            .value: "abc",
            .secure: true,
            .expires: now.addingTimeInterval(3600),
        ])
        let rootCookie = HTTPCookie(properties: [
            .domain: ".example.aiforce.run",
            .path: "/",
            .name: "site",
            .value: "root",
            .secure: true,
            .expires: now.addingTimeInterval(3600),
        ])
        let otherCookie = HTTPCookie(properties: [
            .domain: "other.example.com",
            .path: "/",
            .name: "other",
            .value: "nope",
            .secure: true,
            .expires: now.addingTimeInterval(3600),
        ])

        let headers = HostedGatewayWebAuth.websocketHeaders(
            currentPageURL: URL(string: "https://example.aiforce.run/af/openclaw/overview")!,
            cookies: [cookie, rootCookie, otherCookie].compactMap { $0 })

        #expect(headers["Origin"] == "https://example.aiforce.run")
        #expect(headers["Referer"] == "https://example.aiforce.run/af/openclaw/overview")
        #expect(headers["Cookie"] == "session=abc; site=root")
    }

    @Test func hostOnlyCookieDoesNotLeakToSubdomain() {
        let now = Date()
        let hostOnly = HTTPCookie(properties: [
            .domain: "example.aiforce.run",
            .path: "/",
            .name: "hostOnly",
            .value: "abc",
            .secure: true,
            .expires: now.addingTimeInterval(3600),
        ])
        let scoped = HTTPCookie(properties: [
            .domain: ".example.aiforce.run",
            .path: "/",
            .name: "scoped",
            .value: "root",
            .secure: true,
            .expires: now.addingTimeInterval(3600),
        ])

        let headers = HostedGatewayWebAuth.websocketHeaders(
            currentPageURL: URL(string: "https://sub.example.aiforce.run/af/openclaw/overview")!,
            cookies: [hostOnly, scoped].compactMap { $0 })

        #expect(headers["Cookie"] == "scoped=root")
    }

    @Test func autoRedirectsFromLoggedInFeishuPageToOverview() {
        let shouldRedirect = HostedGatewayWebAuth.shouldAutoRedirectToOverview(
            currentURL: URL(string: "https://team.feishu.cn/drive/home")!,
            targetOverviewURLString: "https://example.aiforce.run/af/openclaw/overview",
            overviewRedirectIssued: false)

        #expect(shouldRedirect)
    }

    @Test func doesNotAutoRedirectFromLoginPageToOverview() {
        let shouldRedirect = HostedGatewayWebAuth.shouldAutoRedirectToOverview(
            currentURL: URL(string: "https://team.feishu.cn/passport/login")!,
            targetOverviewURLString: "https://example.aiforce.run/af/openclaw/overview",
            overviewRedirectIssued: false)

        #expect(!shouldRedirect)
    }
}
