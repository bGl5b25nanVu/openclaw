import Foundation
import OpenClawKit
import SwiftUI
import WebKit

struct GatewayOnboardingView: View {
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Connect to your gateway to get started.")
                        .foregroundStyle(.secondary)
                }

                Section {
                    NavigationLink("Auto detect") {
                        AutoDetectStep()
                    }
                    NavigationLink("Manual entry") {
                        ManualEntryStep()
                    }
                }
            }
            .navigationTitle("Connect Gateway")
        }
        .gatewayTrustPromptAlert()
    }
}

private struct AutoDetectStep: View {
    @Environment(NodeAppModel.self) private var appModel: NodeAppModel
    @Environment(GatewayConnectionController.self) private var gatewayController: GatewayConnectionController
    @AppStorage("gateway.preferredStableID") private var preferredGatewayStableID: String = ""
    @AppStorage("gateway.lastDiscoveredStableID") private var lastDiscoveredGatewayStableID: String = ""

    @State private var connectingGatewayID: String?
    @State private var connectStatusText: String?

    var body: some View {
        Form {
            Section {
                Text("We’ll scan for gateways on your network and connect automatically when we find one.")
                    .foregroundStyle(.secondary)
            }

            Section("Connection status") {
                ConnectionStatusBox(
                    statusLines: self.connectionStatusLines(),
                    secondaryLine: self.connectStatusText)
            }

            Section {
                Button("Retry") {
                    self.resetConnectionState()
                    self.triggerAutoConnect()
                }
                .disabled(self.connectingGatewayID != nil)
            }
        }
        .navigationTitle("Auto detect")
        .onAppear { self.triggerAutoConnect() }
        .onChange(of: self.gatewayController.gateways) { _, _ in
            self.triggerAutoConnect()
        }
    }

    private func triggerAutoConnect() {
        guard self.appModel.gatewayServerName == nil else { return }
        guard self.connectingGatewayID == nil else { return }
        guard let candidate = self.autoCandidate() else { return }

        self.connectingGatewayID = candidate.id
        Task {
            defer { self.connectingGatewayID = nil }
            await self.gatewayController.connect(candidate)
        }
    }

    private func autoCandidate() -> GatewayDiscoveryModel.DiscoveredGateway? {
        let preferred = self.preferredGatewayStableID.trimmingCharacters(in: .whitespacesAndNewlines)
        let lastDiscovered = self.lastDiscoveredGatewayStableID.trimmingCharacters(in: .whitespacesAndNewlines)

        if !preferred.isEmpty,
           let match = self.gatewayController.gateways.first(where: { $0.stableID == preferred })
        {
            return match
        }
        if !lastDiscovered.isEmpty,
           let match = self.gatewayController.gateways.first(where: { $0.stableID == lastDiscovered })
        {
            return match
        }
        if self.gatewayController.gateways.count == 1 {
            return self.gatewayController.gateways.first
        }
        return nil
    }

    private func connectionStatusLines() -> [String] {
        ConnectionStatusBox.defaultLines(appModel: self.appModel, gatewayController: self.gatewayController)
    }

    private func resetConnectionState() {
        self.appModel.disconnectGateway()
        self.connectStatusText = nil
        self.connectingGatewayID = nil
    }
}

private struct ManualEntryStep: View {
    @Environment(NodeAppModel.self) private var appModel: NodeAppModel
    @Environment(GatewayConnectionController.self) private var gatewayController: GatewayConnectionController

    @State private var setupCode: String = ""
    @State private var setupStatusText: String?
    @State private var manualHost: String = ""
    @State private var manualPortText: String = ""
    @State private var manualUseTLS: Bool = true
    @State private var manualToken: String = ""
    @State private var manualPassword: String = ""
    @State private var showHostedGatewayLogin: Bool = false

    @State private var connectingGatewayID: String?
    @State private var connectStatusText: String?

    var body: some View {
        Form {
            Section("Setup code") {
                Text("Use /pair in your bot to get a setup code, or paste a hosted OpenClaw URL from Feishu/妙搭.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                TextField("Paste setup code or hosted OpenClaw URL", text: self.$setupCode)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Button("Apply setup code") {
                    self.applySetupCode()
                }
                .disabled(self.setupCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if let setupStatusText, !setupStatusText.isEmpty {
                    Text(setupStatusText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                TextField("Host or hosted gateway URL", text: self.$manualHost)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                TextField("Port", text: self.$manualPortText)
                    .keyboardType(.numberPad)

                Toggle("Use TLS", isOn: self.$manualUseTLS)

                Button {
                    self.showHostedGatewayLogin = true
                } label: {
                    Label("Open Feishu Login", systemImage: "lock.shield")
                }

                TextField("Gateway token", text: self.$manualToken)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                SecureField("Gateway password", text: self.$manualPassword)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            Section("Connection status") {
                ConnectionStatusBox(
                    statusLines: self.connectionStatusLines(),
                    secondaryLine: self.connectStatusText)
            }

            Section {
                Button {
                    Task { await self.connectManual() }
                } label: {
                    if self.connectingGatewayID == "manual" {
                        HStack(spacing: 8) {
                            ProgressView()
                                .progressViewStyle(.circular)
                            Text("Connecting…")
                        }
                    } else {
                        Text("Connect")
                    }
                }
                .disabled(self.connectingGatewayID != nil)

                Button("Retry") {
                    self.resetConnectionState()
                    self.resetManualForm()
                }
                .disabled(self.connectingGatewayID != nil)
            }
        }
        .navigationTitle("Manual entry")
        .sheet(isPresented: self.$showHostedGatewayLogin) {
            HostedGatewayLoginSheet(
                initialURLString: self.hostedGatewayLoginSeedURL,
                targetOverviewURLString: HostedGatewayWebAuth.overviewURL(
                    from: self.manualHost,
                    tokenOverride: self.manualToken,
                    passwordOverride: self.manualPassword)?.absoluteString,
                onUseCurrentURL: { selection in
                    self.manualHost = selection.currentURLString
                    self.showHostedGatewayLogin = false
                    Task { await self.connectManual(requestHeaders: selection.websocketHeaders) }
                })
        }
    }

    private var hostedGatewayLoginSeedURL: String {
        let manual = self.manualHost.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manual.isEmpty {
            return HostedGatewayURLResolver.suggestedLoginURL(from: manual)?.absoluteString ?? manual
        }
        return "https://www.feishu.cn"
    }

    private func resolvedHostedGatewayLink() -> GatewayConnectDeepLink? {
        HostedGatewayURLResolver.resolve(
            raw: self.manualHost,
            tokenOverride: self.manualToken,
            passwordOverride: self.manualPassword)
    }

    private func connectManual(requestHeaders: [String: String] = [:]) async {
        let host = self.manualHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else {
            self.connectStatusText = "Failed: host required"
            return
        }

        if self.resolvedHostedGatewayLink() == nil,
           let port = self.manualPortValue(), !(1...65535).contains(port)
        {
            self.connectStatusText = "Failed: invalid port"
            return
        }

        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "gateway.manual.enabled")
        defaults.set(host, forKey: "gateway.manual.host")
        defaults.set(self.manualPortValue() ?? 0, forKey: "gateway.manual.port")
        defaults.set(self.manualUseTLS, forKey: "gateway.manual.tls")

        let hosted = self.resolvedHostedGatewayLink()

        if let instanceId = defaults.string(forKey: "node.instanceId")?.trimmingCharacters(in: .whitespacesAndNewlines),
           !instanceId.isEmpty
        {
            let resolvedToken = hosted?.token ?? self.manualToken.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedPassword = hosted?.password ?? self.manualPassword.trimmingCharacters(in: .whitespacesAndNewlines)
            if !resolvedToken.isEmpty {
                GatewaySettingsStore.saveGatewayToken(resolvedToken, instanceId: instanceId)
            }
            GatewaySettingsStore.saveGatewayPassword(resolvedPassword, instanceId: instanceId)
        }

        self.connectingGatewayID = "manual"
        defer { self.connectingGatewayID = nil }
        if let hosted,
           let websocketURL = hosted.websocketURL
        {
            GatewaySettingsStore.saveManualGatewayURL(websocketURL.absoluteString)
            await self.gatewayController.connectManualURL(
                websocketURL,
                stableID: "manual-url|\(websocketURL.absoluteString.lowercased())",
                requestHeaders: requestHeaders)
            return
        }
        GatewaySettingsStore.saveManualGatewayURL(nil)
        await self.gatewayController.connectManual(
            host: host,
            port: self.manualPortValue() ?? 0,
            useTLS: self.manualUseTLS)
    }

    private func manualPortValue() -> Int? {
        if self.resolvedHostedGatewayLink() != nil { return nil }
        let trimmed = self.manualPortText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return Int(trimmed.filter { $0.isNumber })
    }

    private func connectionStatusLines() -> [String] {
        ConnectionStatusBox.defaultLines(appModel: self.appModel, gatewayController: self.gatewayController)
    }

    private func resetConnectionState() {
        self.appModel.disconnectGateway()
        self.connectStatusText = nil
        self.connectingGatewayID = nil
    }

    private func resetManualForm() {
        self.setupCode = ""
        self.setupStatusText = nil
        self.manualHost = ""
        self.manualPortText = ""
        self.manualUseTLS = true
        self.manualToken = ""
        self.manualPassword = ""
    }

    private func applySetupCode() {
        let raw = self.setupCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            self.setupStatusText = "Paste a setup code or hosted OpenClaw URL to continue."
            return
        }

        guard let payload = GatewaySetupCode.decode(raw: raw) else {
            self.setupStatusText = "Setup code not recognized."
            return
        }

        if let urlString = payload.url, let url = URL(string: urlString) {
            self.applyURL(url)
        } else if let host = payload.host, !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.manualHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
            if let port = payload.port {
                self.manualPortText = String(port)
            } else {
                self.manualPortText = ""
            }
            if let tls = payload.tls {
                self.manualUseTLS = tls
            }
        } else if let url = URL(string: raw), url.scheme != nil {
            self.applyURL(url)
        } else {
            self.setupStatusText = "Setup code missing URL or host."
            return
        }

        if let token = payload.token, !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.manualToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let password = payload.password, !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.manualPassword = password.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        self.setupStatusText = "Setup code applied."
    }

    private func applyURL(_ url: URL) {
        let lowerPath = url.path.lowercased()
        if lowerPath == "/ws" || lowerPath.contains("/af/openclaw/") {
            self.manualHost = url.absoluteString
            self.manualPortText = ""
            let scheme = (url.scheme ?? "").lowercased()
            self.manualUseTLS = scheme == "wss" || scheme == "https"
            return
        }
        guard let host = url.host, !host.isEmpty else { return }
        self.manualHost = host
        if let port = url.port {
            self.manualPortText = String(port)
        } else {
            self.manualPortText = ""
        }
        let scheme = (url.scheme ?? "").lowercased()
        if scheme == "wss" || scheme == "https" {
            self.manualUseTLS = true
        } else if scheme == "ws" || scheme == "http" {
            self.manualUseTLS = false
        }
    }

    // (GatewaySetupCode) decode raw setup codes.
}

private struct ConnectionStatusBox: View {
    let statusLines: [String]
    let secondaryLine: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(self.statusLines, id: \.self) { line in
                Text(line)
                    .font(.system(size: 12, weight: .regular, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if let secondaryLine, !secondaryLine.isEmpty {
                Text(secondaryLine)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    static func defaultLines(
        appModel: NodeAppModel,
        gatewayController: GatewayConnectionController
    ) -> [String] {
        var lines: [String] = [
            "gateway: \(appModel.gatewayStatusText)",
            "discovery: \(gatewayController.discoveryStatusText)",
        ]
        lines.append("server: \(appModel.gatewayServerName ?? "—")")
        lines.append("address: \(appModel.gatewayRemoteAddress ?? "—")")
        return lines
    }
}

struct HostedGatewayLoginSheet: View {
    let initialURLString: String
    let targetOverviewURLString: String?
    let onUseCurrentURL: (HostedGatewayLoginSelection) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selection = HostedGatewayLoginSelection(currentURLString: "", websocketHeaders: [:])
    @State private var statusText: String = "Open Feishu login, then the sheet will jump to the hosted OpenClaw overview page."

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HostedGatewayLoginWebView(
                    initialURLString: self.initialURLString,
                    targetOverviewURLString: self.targetOverviewURLString,
                    onNavigation: { selection in
                        self.selection = selection
                        let lower = selection.currentURLString.lowercased()
                        if lower.contains("/af/openclaw/overview") || lower.contains("/af/openclaw/chat") {
                            self.statusText = "Hosted OpenClaw page detected. Tap Use Current Page to connect natively."
                        } else if lower.contains("feishu.cn") || lower.contains("miaoda") {
                            self.statusText = "Feishu login/session page active. After login, OpenClaw overview will open automatically."
                        } else if !selection.currentURLString.isEmpty {
                            self.statusText = selection.currentURLString
                        }
                    })
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                Text(self.statusText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    let urlString = self.selection.currentURLString.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !urlString.isEmpty else { return }
                    self.onUseCurrentURL(self.selection)
                } label: {
                    Label("Use Current Page", systemImage: "link")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(self.selection.currentURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding()
            .navigationTitle("Feishu Login")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { self.dismiss() }
                }
            }
        }
    }
}

private struct HostedGatewayLoginWebView: UIViewRepresentable {
    let initialURLString: String
    let targetOverviewURLString: String?
    let onNavigation: (HostedGatewayLoginSelection) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(targetOverviewURLString: self.targetOverviewURLString, onNavigation: self.onNavigation)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        if let url = URL(string: self.initialURLString.trimmingCharacters(in: .whitespacesAndNewlines)),
           !self.initialURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context _: Context) {
        if webView.url == nil,
           let url = URL(string: self.initialURLString.trimmingCharacters(in: .whitespacesAndNewlines)),
           !self.initialURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            webView.load(URLRequest(url: url))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let targetOverviewURLString: String?
        private let onNavigation: (HostedGatewayLoginSelection) -> Void
        private var overviewRedirectIssued = false

        init(
            targetOverviewURLString: String?,
            onNavigation: @escaping (HostedGatewayLoginSelection) -> Void)
        {
            self.targetOverviewURLString = targetOverviewURLString
            self.onNavigation = onNavigation
        }

        func webView(_ webView: WKWebView, didFinish _: WKNavigation?) {
            self.handleNavigationState(for: webView.url, webView: webView)
            self.emitSelection(from: webView, fallbackURL: webView.url)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void)
        {
            self.handleNavigationState(for: navigationAction.request.url ?? webView.url, webView: webView)
            self.emitSelection(from: webView, fallbackURL: navigationAction.request.url ?? webView.url)
            decisionHandler(.allow)
        }

        private func emitSelection(from webView: WKWebView, fallbackURL: URL?) {
            guard let fallbackURL else {
                self.onNavigation(.init(currentURLString: "", websocketHeaders: [:]))
                return
            }
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [onNavigation] cookies in
                let headers = HostedGatewayWebAuth.websocketHeaders(currentPageURL: fallbackURL, cookies: cookies)
                onNavigation(.init(currentURLString: fallbackURL.absoluteString, websocketHeaders: headers))
            }
        }

        private func handleNavigationState(for url: URL?, webView: WKWebView) {
            guard let url else { return }
            guard HostedGatewayWebAuth.shouldAutoRedirectToOverview(
                currentURL: url,
                targetOverviewURLString: self.targetOverviewURLString,
                overviewRedirectIssued: self.overviewRedirectIssued),
                let target = self.targetOverviewURLString,
                let overviewURL = URL(string: target)
            else {
                return
            }

            self.overviewRedirectIssued = true
            webView.load(URLRequest(url: overviewURL))
        }
    }
}
