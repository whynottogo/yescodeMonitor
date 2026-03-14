import AppKit
import Combine
import Foundation
import Security

private let appleInterfaceThemeChangedNotification = Notification.Name("AppleInterfaceThemeChangedNotification")
private let pollIntervalRange: ClosedRange<Double> = 120 ... 3600

struct ActiveSubscriptionsEnvelope: Decodable {
    let code: Int?
    let message: String?
    let data: [ActiveSubscription]?
}

struct SubscriptionGroup: Decodable {
    let name: String?
    let monthlyLimitUSD: Double?

    enum CodingKeys: String, CodingKey {
        case name
        case monthlyLimitUSD = "monthly_limit_usd"
    }
}

struct ActiveSubscription: Decodable {
    let startsAt: String?
    let expiresAt: String?
    let dailyUsageUSD: Double?
    let weeklyUsageUSD: Double?
    let monthlyUsageUSD: Double?
    let updatedAt: String?
    let group: SubscriptionGroup?

    enum CodingKeys: String, CodingKey {
        case startsAt = "starts_at"
        case expiresAt = "expires_at"
        case dailyUsageUSD = "daily_usage_usd"
        case weeklyUsageUSD = "weekly_usage_usd"
        case monthlyUsageUSD = "monthly_usage_usd"
        case updatedAt = "updated_at"
        case group
    }

    var hasRequiredFields: Bool {
        monthlyUsageUSD != nil && group?.monthlyLimitUSD != nil
    }
}

struct AppConfig: Codable {
    var pollIntervalSeconds: Double = 300
    var openLoginOnAuthFailure: Bool = true
    var showBalanceInMenuBar: Bool = false
    var pollWindowStartMinutes: Int = 0
    var pollWindowEndMinutes: Int = 1439
}

enum RefreshReason {
    case startup
    case manual
    case poll
}

struct ConfigStore {
    private let fileManager = FileManager.default
    private let directoryName = "YesCodeMonitor"
    private let fileName = "config.json"

    func load() -> AppConfig {
        do {
            let data = try Data(contentsOf: configURL())
            return try JSONDecoder().decode(AppConfig.self, from: data)
        } catch {
            return AppConfig()
        }
    }

    func save(_ config: AppConfig) {
        do {
            let url = try configURL()
            try fileManager.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: nil
            )
            let data = try JSONEncoder.pretty.encode(config)
            try data.write(to: url, options: .atomic)
        } catch {
            NSLog("Failed to save config: \(error.localizedDescription)")
        }
    }

    private func configURL() throws -> URL {
        let base = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return base
            .appendingPathComponent(directoryName, isDirectory: true)
            .appendingPathComponent(fileName, isDirectory: false)
    }
}

enum KeychainHelper {
    private static let service = "cloud.yescode.monitor"
    private static let account = "authorization"

    static func loadAuthorization() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return ""
        }
        return value
    }

    static func saveAuthorization(_ value: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data
        ]

        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            SecItemAdd(insert as CFDictionary, nil)
        }
    }

    static func clearAuthorization() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

extension JSONEncoder {
    static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@MainActor
final class AppStore: NSObject, ObservableObject {
    @Published var subscription: ActiveSubscription?
    @Published var authorizationDraft = ""
    @Published var pollIntervalSeconds: Double = 300
    @Published var openLoginOnAuthFailure = true
    @Published var showBalanceInMenuBar = false
    @Published var isDarkTheme = false
    @Published var pollWindowStart = Date()
    @Published var pollWindowEnd = Date()
    @Published var isFetching = false
    @Published var errorMessage: String?
    @Published var lastFetchedAt: Date?
    @Published var authSourceLabel = "未设置"
    @Published var captureStatus = "等待捕获 authorization 请求头"

    private let activeURL = URL(string: "https://api.yescode.cloud/api/v1/subscriptions/active?timezone=Asia%2FShanghai")!
    private let usagePageURL = URL(string: "https://api.yescode.cloud/usage")!
    private let browserCaptureServerPort: UInt16 = 43828
    private let configStore = ConfigStore()
    private let calendar = Calendar(identifier: .gregorian)
    private var pollTask: Task<Void, Never>?
    private var autoOpenedUsageForFailure = false
    private var browserCaptureServer: BrowserCaptureServer?
    private var consecutivePollFailureCount = 0

    override init() {
        super.init()
        isDarkTheme = systemPrefersDarkTheme()
        applyThemeAppearance()
        observeSystemAppearance()
        Task { await bootstrap() }
    }

    deinit {
        pollTask?.cancel()
        DistributedNotificationCenter.default().removeObserver(self)
    }

    var menuBarBalanceText: String {
        shortCurrencyText(remainingBalance)
    }

    var menuBarSymbol: String {
        if subscription != nil {
            return "chart.line.uptrend.xyaxis"
        }
        if authorizationDraft.trimmed.isEmpty {
            return "key.horizontal"
        }
        return "waveform.path.ecg"
    }

    var themeButtonTitle: String {
        isDarkTheme ? "深色" : "浅色"
    }

    var themeButtonSymbol: String {
        isDarkTheme ? "moon.stars.fill" : "sun.max.fill"
    }

    var remainingBalance: Double? {
        guard let limit = subscription?.group?.monthlyLimitUSD,
              let spent = subscription?.monthlyUsageUSD else {
            return nil
        }
        return limit - spent
    }

    var subscriptionName: String {
        subscription?.group?.name ?? "YesCode"
    }

    func bootstrap() async {
        let config = configStore.load()
        pollIntervalSeconds = config.pollIntervalSeconds.clamped(to: pollIntervalRange)
        openLoginOnAuthFailure = config.openLoginOnAuthFailure
        showBalanceInMenuBar = config.showBalanceInMenuBar
        pollWindowStart = dateForMinutes(config.pollWindowStartMinutes)
        pollWindowEnd = dateForMinutes(config.pollWindowEndMinutes)
        authorizationDraft = KeychainHelper.loadAuthorization()
        authSourceLabel = authorizationDraft.trimmed.isEmpty ? "未设置" : "已保存"
        captureStatus = authorizationDraft.trimmed.isEmpty
            ? "浏览器扩展桥接启动中..."
            : "正在使用已保存的 authorization"
        startBrowserCaptureServer()
        restartPolling()
        if shouldRunAutomaticPolling(at: Date()) {
            await refresh(reason: .startup)
        } else {
            captureStatus = "当前不在轮询时段内，等待手动刷新或进入轮询时段。"
        }
    }

    func toggleTheme() {
        isDarkTheme.toggle()
        applyThemeAppearance()
    }

    func saveSettings() async {
        let trimmedToken = authorizationDraft.trimmed
        authorizationDraft = trimmedToken

        if trimmedToken.isEmpty {
            KeychainHelper.clearAuthorization()
            authSourceLabel = "已清空"
            captureStatus = "authorization 已清空"
        } else {
            KeychainHelper.saveAuthorization(trimmedToken)
            authSourceLabel = "手动填写"
            captureStatus = "正在使用手动填写的 authorization"
        }

        pollIntervalSeconds = pollIntervalSeconds.clamped(to: pollIntervalRange)
        saveConfig()
        autoOpenedUsageForFailure = false
        consecutivePollFailureCount = 0
        restartPolling()
        await refresh(reason: .manual)
    }

    func refreshNow() async {
        autoOpenedUsageForFailure = false
        await refresh(reason: .manual)
    }

    func toggleBalanceInMenuBar() {
        showBalanceInMenuBar.toggle()
        saveConfig()
    }

    func quitApp() {
        NSApplication.shared.terminate(nil)
    }

    func openUsageInBrowser() {
        NSWorkspace.shared.open(usagePageURL)
    }

    func openExtensionFolder() {
        if let extensionURL = Bundle.main.resourceURL?.appendingPathComponent("browser-extension", isDirectory: true),
           FileManager.default.fileExists(atPath: extensionURL.path) {
            NSWorkspace.shared.open(extensionURL)
            return
        }

        let fallbackURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("browser-extension", isDirectory: true)
        NSWorkspace.shared.open(fallbackURL)
    }

    private func saveConfig() {
        configStore.save(
            AppConfig(
                pollIntervalSeconds: pollIntervalSeconds,
                openLoginOnAuthFailure: openLoginOnAuthFailure,
                showBalanceInMenuBar: showBalanceInMenuBar,
                pollWindowStartMinutes: minutesSinceMidnight(for: pollWindowStart),
                pollWindowEndMinutes: minutesSinceMidnight(for: pollWindowEnd)
            )
        )
    }

    private func startBrowserCaptureServer() {
        guard browserCaptureServer == nil else { return }
        browserCaptureServer = BrowserCaptureServer(
            port: browserCaptureServerPort,
            onAuthorizationCaptured: { [weak self] payload in
                guard let self else { return }
                guard self.matchesCaptureRequest(payload.requestURL, expected: self.activeURL) else { return }
                let trimmedToken = payload.authorization.trimmed
                guard !trimmedToken.isEmpty else { return }
                self.authorizationDraft = trimmedToken
                KeychainHelper.saveAuthorization(trimmedToken)
                self.authSourceLabel = "浏览器扩展"
                self.captureStatus = "已从浏览器扩展捕获 authorization"
                self.autoOpenedUsageForFailure = false
                Task {
                    await self.refresh(reason: .manual)
                }
            },
            onStatusChanged: { [weak self] status in
                self?.captureStatus = status
            }
        )
        browserCaptureServer?.start()
    }

    private func matchesCaptureRequest(_ requestURL: String?, expected: URL) -> Bool {
        guard let requestURL,
              let capturedURL = URL(string: requestURL) else {
            return false
        }
        return capturedURL.scheme == expected.scheme
            && capturedURL.host == expected.host
            && capturedURL.path == expected.path
    }

    private func restartPolling() {
        pollTask?.cancel()
        let interval = pollIntervalSeconds.clamped(to: pollIntervalRange)
        pollTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(interval))
                } catch {
                    break
                }
                if self.shouldRunAutomaticPolling(at: Date()) {
                    await self.refresh(reason: .poll)
                }
            }
        }
    }

    private func refresh(reason: RefreshReason) async {
        guard !isFetching else { return }

        let trimmedToken = authorizationDraft.trimmed
        guard !trimmedToken.isEmpty else {
            subscription = nil
            errorMessage = "缺少 authorization。请先在 usage 页面登录并捕获，或手动粘贴 Bearer token。"
            lastFetchedAt = nil
            if authSourceLabel != "浏览器扩展" {
                captureStatus = "还没有 authorization。请先安装扩展，然后点击“浏览器”打开 usage 页面。"
            }
            maybeOpenUsageForAuthFailure()
            return
        }

        isFetching = true
        defer { isFetching = false }

        do {
            var request = URLRequest(url: activeURL)
            request.setValue(trimmedToken, forHTTPHeaderField: "authorization")
            request.timeoutInterval = 20

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                handleInvalidSubscription(message: "active 接口返回了无法识别的响应。", reason: reason)
                return
            }

            guard httpResponse.statusCode == 200 else {
                handleInvalidSubscription(
                    message: apiErrorMessage(from: data) ?? "active 接口请求失败（\(httpResponse.statusCode)）",
                    reason: reason
                )
                return
            }

            let envelope = try JSONDecoder().decode(ActiveSubscriptionsEnvelope.self, from: data)
            guard envelope.code == nil || envelope.code == 0 else {
                handleInvalidSubscription(
                    message: envelope.message ?? "active 接口返回错误。",
                    reason: reason
                )
                return
            }

            guard let subscription = envelope.data?.first, subscription.hasRequiredFields else {
                handleInvalidSubscription(
                    message: envelope.message ?? "active 接口没有返回可用订阅数据。",
                    reason: reason
                )
                return
            }

            self.subscription = subscription
            self.errorMessage = nil
            self.lastFetchedAt = Date()
            self.autoOpenedUsageForFailure = false
            self.consecutivePollFailureCount = 0
        } catch {
            handleInvalidSubscription(message: error.localizedDescription, reason: reason)
        }
    }

    private func handleInvalidSubscription(message: String, reason: RefreshReason) {
        subscription = nil
        lastFetchedAt = nil
        errorMessage = message
        if reason != .poll {
            authSourceLabel = authorizationDraft.trimmed.isEmpty ? "未设置" : authSourceLabel
        }
        if reason == .poll {
            consecutivePollFailureCount += 1
            if consecutivePollFailureCount > 5 {
                authorizationDraft = ""
                KeychainHelper.clearAuthorization()
                authSourceLabel = "已清空"
                captureStatus = "轮询连续报错超过 5 次，已自动清空 authorization。"
                consecutivePollFailureCount = 0
            }
        }
        maybeOpenUsageForAuthFailure()
    }

    private func maybeOpenUsageForAuthFailure() {
        guard openLoginOnAuthFailure, !autoOpenedUsageForFailure else { return }
        autoOpenedUsageForFailure = true
        openUsageInBrowser()
    }

    private func observeSystemAppearance() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleSystemAppearanceChanged(_:)),
            name: appleInterfaceThemeChangedNotification,
            object: nil
        )
    }

    private func applyThemeAppearance() {
        NSApp.appearance = NSAppearance(named: isDarkTheme ? .darkAqua : .aqua)
    }

    private func systemPrefersDarkTheme() -> Bool {
        UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    }

    @objc
    private func handleSystemAppearanceChanged(_ notification: Notification) {
        isDarkTheme = systemPrefersDarkTheme()
        applyThemeAppearance()
    }

    private func shortCurrencyText(_ value: Double?) -> String {
        guard let value else { return "$--" }
        return "$" + value.formatted(.number.grouping(.automatic).precision(.fractionLength(0 ... 1)))
    }

    private func apiErrorMessage(from data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let message = object["message"] as? String, !message.trimmed.isEmpty {
                return message
            }
            if let error = object["error"] as? String, !error.trimmed.isEmpty {
                return error
            }
        }
        let text = String(data: data, encoding: .utf8)?.trimmed ?? ""
        return text.isEmpty ? nil : text
    }

    private func minutesSinceMidnight(for date: Date) -> Int {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }

    private func dateForMinutes(_ minutes: Int) -> Date {
        var components = calendar.dateComponents([.year, .month, .day], from: Date())
        components.hour = max(0, min(23, minutes / 60))
        components.minute = max(0, min(59, minutes % 60))
        components.second = 0
        return calendar.date(from: components) ?? Date()
    }

    private func shouldRunAutomaticPolling(at date: Date) -> Bool {
        let nowMinutes = minutesSinceMidnight(for: date)
        let start = minutesSinceMidnight(for: pollWindowStart)
        let end = minutesSinceMidnight(for: pollWindowEnd)

        if start == end {
            return true
        }
        if start < end {
            return nowMinutes >= start && nowMinutes <= end
        }
        return nowMinutes >= start || nowMinutes <= end
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
