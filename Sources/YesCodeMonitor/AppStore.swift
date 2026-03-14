import AppKit
import Combine
import Foundation
import Security

private let appleInterfaceThemeChangedNotification = Notification.Name("AppleInterfaceThemeChangedNotification")
private let pollIntervalRange: ClosedRange<Double> = 120 ... 3600

struct UsageEnvelope: Decodable {
    let isValid: Bool?
    let message: String?
    let planName: String?
    let subscription: UsageSubscription?
}

struct UsageSubscription: Decodable {
    let dailyLimitUSD: Double?
    let dailyUsageUSD: Double?
    let weeklyLimitUSD: Double?
    let weeklyUsageUSD: Double?
    let monthlyLimitUSD: Double?
    let monthlyUsageUSD: Double?
    let expiresAt: String?

    enum CodingKeys: String, CodingKey {
        case dailyLimitUSD = "daily_limit_usd"
        case dailyUsageUSD = "daily_usage_usd"
        case weeklyLimitUSD = "weekly_limit_usd"
        case weeklyUsageUSD = "weekly_usage_usd"
        case monthlyLimitUSD = "monthly_limit_usd"
        case monthlyUsageUSD = "monthly_usage_usd"
        case expiresAt = "expires_at"
    }

    var hasRequiredFields: Bool {
        monthlyUsageUSD != nil && monthlyLimitUSD != nil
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
    private static let apiKeyAccount = "api_key"
    private static let legacyAuthorizationAccount = "authorization"

    static func loadAPIKey() -> String {
        let currentValue = loadValue(for: apiKeyAccount).normalizedAPIKey
        if !currentValue.isEmpty {
            return currentValue
        }

        let legacyValue = loadValue(for: legacyAuthorizationAccount).normalizedAPIKey
        guard !legacyValue.isEmpty else {
            return ""
        }

        saveAPIKey(legacyValue)
        deleteValue(for: legacyAuthorizationAccount)
        return legacyValue
    }

    static func saveAPIKey(_ value: String) {
        saveValue(value.normalizedAPIKey, for: apiKeyAccount)
        deleteValue(for: legacyAuthorizationAccount)
    }

    static func clearAPIKey() {
        deleteValue(for: apiKeyAccount)
        deleteValue(for: legacyAuthorizationAccount)
    }

    private static func loadValue(for account: String) -> String {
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

    private static func saveValue(_ value: String, for account: String) {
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

    private static func deleteValue(for account: String) {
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

    var normalizedAPIKey: String {
        let value = trimmed
        guard !value.isEmpty else { return "" }

        let parts = value.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard let prefix = parts.first else {
            return value
        }

        if String(prefix).caseInsensitiveCompare("bearer") == .orderedSame {
            return parts.count == 2 ? String(parts[1]).trimmed : ""
        }

        return value
    }
}

@MainActor
final class AppStore: NSObject, ObservableObject {
    @Published var subscription: UsageSubscription?
    @Published var planName = "YesCode"
    @Published var apiKeyDraft = ""
    @Published var pollIntervalSeconds: Double = 300
    @Published var openLoginOnAuthFailure = true
    @Published var showBalanceInMenuBar = false
    @Published var isDarkTheme = false
    @Published var pollWindowStart = Date()
    @Published var pollWindowEnd = Date()
    @Published var isFetching = false
    @Published var errorMessage: String?
    @Published var lastFetchedAt: Date?
    @Published var apiKeyStatus = "请直接填写 API 密钥并保存"

    private let usageAPIURL = URL(string: "http://api.yescode.cloud/v1/usage")!
    private let usagePageURL = URL(string: "https://api.yescode.cloud/usage")!
    private let configStore = ConfigStore()
    private let calendar = Calendar(identifier: .gregorian)
    private var pollTask: Task<Void, Never>?
    private var autoOpenedUsageForFailure = false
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
        if apiKeyDraft.normalizedAPIKey.isEmpty {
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
        guard let limit = subscription?.monthlyLimitUSD,
              let spent = subscription?.monthlyUsageUSD else {
            return nil
        }
        return limit - spent
    }

    var subscriptionName: String {
        let value = planName.trimmed
        return value.isEmpty ? "YesCode" : value
    }

    func bootstrap() async {
        let config = configStore.load()
        pollIntervalSeconds = config.pollIntervalSeconds.clamped(to: pollIntervalRange)
        openLoginOnAuthFailure = config.openLoginOnAuthFailure
        showBalanceInMenuBar = config.showBalanceInMenuBar
        pollWindowStart = dateForMinutes(config.pollWindowStartMinutes)
        pollWindowEnd = dateForMinutes(config.pollWindowEndMinutes)
        apiKeyDraft = KeychainHelper.loadAPIKey()
        apiKeyStatus = apiKeyDraft.isEmpty
            ? "请直接填写 API 密钥并保存"
            : "正在使用已保存的 API 密钥"
        restartPolling()
        if shouldRunAutomaticPolling(at: Date()) {
            await refresh(reason: .startup)
        } else if !apiKeyDraft.isEmpty {
            apiKeyStatus = "当前不在轮询时段内，等待手动刷新或进入轮询时段。"
        }
    }

    func toggleTheme() {
        isDarkTheme.toggle()
        applyThemeAppearance()
    }

    func saveSettings() async {
        let normalizedAPIKey = apiKeyDraft.normalizedAPIKey
        apiKeyDraft = normalizedAPIKey

        if normalizedAPIKey.isEmpty {
            KeychainHelper.clearAPIKey()
            apiKeyStatus = "API 密钥已清空"
        } else {
            KeychainHelper.saveAPIKey(normalizedAPIKey)
            apiKeyStatus = "正在使用已保存的 API 密钥"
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

        let normalizedAPIKey = apiKeyDraft.normalizedAPIKey
        guard !normalizedAPIKey.isEmpty else {
            subscription = nil
            planName = "YesCode"
            errorMessage = "缺少 API 密钥。请先在设置中填写并保存。"
            lastFetchedAt = nil
            apiKeyStatus = "请直接填写 API 密钥并保存"
            maybeOpenUsageForAuthFailure()
            return
        }

        isFetching = true
        defer { isFetching = false }

        do {
            var request = URLRequest(url: usageAPIURL)
            request.setValue("bearer \(normalizedAPIKey)", forHTTPHeaderField: "authorization")
            request.timeoutInterval = 20

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                handleInvalidSubscription(message: "usage 接口返回了无法识别的响应。", reason: reason)
                return
            }

            guard httpResponse.statusCode == 200 else {
                handleInvalidSubscription(
                    message: apiErrorMessage(from: data) ?? "usage 接口请求失败（\(httpResponse.statusCode)）",
                    reason: reason
                )
                return
            }

            let envelope = try JSONDecoder().decode(UsageEnvelope.self, from: data)
            guard envelope.isValid != false else {
                handleInvalidSubscription(
                    message: envelope.message ?? "usage 接口返回错误。",
                    reason: reason
                )
                return
            }

            guard let subscription = envelope.subscription, subscription.hasRequiredFields else {
                handleInvalidSubscription(
                    message: envelope.message ?? "usage 接口没有返回可用的 subscription 数据。",
                    reason: reason
                )
                return
            }

            self.subscription = subscription
            let planName = envelope.planName?.trimmed ?? ""
            self.planName = planName.isEmpty ? "YesCode" : planName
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
        planName = "YesCode"
        lastFetchedAt = nil
        errorMessage = message
        if reason == .poll {
            consecutivePollFailureCount += 1
            if consecutivePollFailureCount > 5 {
                apiKeyDraft = ""
                KeychainHelper.clearAPIKey()
                apiKeyStatus = "轮询连续报错超过 5 次，已自动清空 API 密钥。"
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
        return "$" + value.formatted(.number.grouping(.automatic).precision(.fractionLength(0)))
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
