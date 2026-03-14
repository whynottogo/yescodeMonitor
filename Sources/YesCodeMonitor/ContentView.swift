import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: AppStore

    private var theme: MonitorTheme {
        MonitorTheme(isDark: store.isDarkTheme)
    }

    var body: some View {
        ZStack {
            backgroundLayer

            ScrollView {
                VStack(spacing: 14) {
                    heroCard
                    metricGrid
                    settingsCard
                }
                .padding(16)
            }
        }
        .frame(minHeight: 560)
        .animation(.easeInOut(duration: 0.22), value: store.isDarkTheme)
    }

    private var backgroundLayer: some View {
        LinearGradient(
            colors: theme.canvasGradient,
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay(
            RadialGradient(
                colors: [theme.auraPrimary, Color.clear],
                center: .topLeading,
                startRadius: 30,
                endRadius: 360
            )
        )
        .overlay(
            RadialGradient(
                colors: [theme.auraSecondary, Color.clear],
                center: .bottomTrailing,
                startRadius: 20,
                endRadius: 280
            )
        )
        .ignoresSafeArea()
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Button {
                    store.toggleTheme()
                } label: {
                    Label(store.themeButtonTitle, systemImage: store.themeButtonSymbol)
                }
                .buttonStyle(.borderedProminent)
                .tint(theme.themeButtonTint)

                Button(store.showBalanceInMenuBar ? "隐藏余额" : "显示余额") {
                    store.toggleBalanceInMenuBar()
                }
                .buttonStyle(.bordered)

                Spacer(minLength: 8)

                Button("刷新") {
                    Task { await store.refreshNow() }
                }
                .buttonStyle(.borderedProminent)
                .tint(theme.refreshButtonTint)
            }
            .controlSize(.small)

            VStack(alignment: .leading, spacing: 6) {
                Text("YesCode 流量监控")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .textCase(.uppercase)
                    .foregroundStyle(theme.secondaryText)

                Text(formatCurrency(store.remainingBalance))
                    .font(.system(size: 42, weight: .bold, design: .rounded))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [theme.highlightStart, theme.highlightEnd],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )

                Text(store.subscriptionName)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(theme.secondaryText)
            }

            HStack(spacing: 12) {
                InfoChip(title: "更新时间", value: displayUpdatedTime, theme: theme)
                InfoChip(title: "到期时间", value: displayExpiryTime, theme: theme)
            }

            statusRow
        }
        .padding(18)
        .background(cardBackground(accent: true))
    }

    private var displayUpdatedTime: String {
        if let date = parseDate(store.subscription?.updatedAt) {
            return formatDate(date)
        }
        if let date = store.lastFetchedAt {
            return formatDate(date)
        }
        return "--"
    }

    private var displayExpiryTime: String {
        guard let date = parseDate(store.subscription?.expiresAt) else {
            return "--"
        }
        return formatDate(date)
    }

    private var statusRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            if store.isFetching {
                Text("刷新中...")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(theme.secondaryText)
            }

            if let errorMessage = store.errorMessage {
                Text(errorMessage)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(theme.warningText)
            }
        }
    }

    private var metricGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            MetricCard(title: "本日消费", value: formatCurrency(store.subscription?.dailyUsageUSD), theme: theme)
            MetricCard(title: "本周消费", value: formatCurrency(store.subscription?.weeklyUsageUSD), theme: theme)
            MetricCard(title: "本月消费", value: formatCurrency(store.subscription?.monthlyUsageUSD), theme: theme)
            MetricCard(title: "月额度", value: formatCurrency(store.subscription?.group?.monthlyLimitUSD), accent: true, theme: theme)
        }
    }

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("设置")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .textCase(.uppercase)
                        .foregroundStyle(theme.secondaryText)
                    Text("浏览器扩展自动回填，也支持手动填写")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(theme.secondaryText)
                }

                HStack(spacing: 8) {
                    actionButton("扩展") { store.openExtensionFolder() }
                    actionButton("浏览器") { store.openUsageInBrowser() }
                    actionButton("退出") { store.quitApp() }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("授权令牌")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(theme.primaryText)

                TextEditor(text: $store.authorizationDraft)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .frame(height: 84)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(theme.editorBackground)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(theme.editorBorder, lineWidth: 1)
                    )

                Text("先安装一次 Chromium 扩展，再点击“浏览器”去打开 usage 页面。扩展会把 active 请求头里的 authorization 自动回传到本软件。")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(theme.secondaryText)
                Text(store.captureStatus)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(theme.captureText)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("刷新间隔")
                        .foregroundStyle(theme.primaryText)
                    Spacer()
                    Text("\(Int(store.pollIntervalSeconds))秒")
                        .foregroundStyle(theme.secondaryText)
                }

                Slider(value: $store.pollIntervalSeconds, in: 120 ... 3600, step: 30)
                    .tint(theme.sliderTint)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("开始时间")
                            .foregroundStyle(theme.secondaryText)
                        DatePicker(
                            "",
                            selection: $store.pollWindowStart,
                            displayedComponents: .hourAndMinute
                        )
                        .labelsHidden()
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("结束时间")
                            .foregroundStyle(theme.secondaryText)
                        DatePicker(
                            "",
                            selection: $store.pollWindowEnd,
                            displayedComponents: .hourAndMinute
                        )
                        .labelsHidden()
                    }
                }

                Text("只有在时间段内才会自动刷新，也可以手动点击最上面的刷新按钮")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(theme.secondaryText)
            }
            .font(.system(size: 12, weight: .medium, design: .rounded))

            Toggle("鉴权失败时自动打开浏览器", isOn: $store.openLoginOnAuthFailure)
                .toggleStyle(.switch)
                .tint(theme.sliderTint)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(theme.primaryText)

            Text("按钮说明：“扩展”会打开浏览器扩展目录；“浏览器”会用默认浏览器打开 `api.yescode.cloud/usage`。")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(theme.secondaryText)

            Button("保存设置") {
                Task { await store.saveSettings() }
            }
            .buttonStyle(.borderedProminent)
            .tint(theme.saveButtonTint)
        }
        .padding(18)
        .background(cardBackground())
    }

    private func cardBackground(accent: Bool = false) -> some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(theme.cardGradient(accent: accent))
            .shadow(color: theme.cardShadow, radius: 18, x: 0, y: 10)
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(theme.cardBorder, lineWidth: 1)
            )
    }

    private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.bordered)
            .controlSize(.small)
            .frame(maxWidth: .infinity)
    }

    private func formatCurrency(_ value: Double?) -> String {
        guard let value else { return "--" }
        return "$" + value.formatted(.number.grouping(.automatic).precision(.fractionLength(2)))
    }

    private func parseDate(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        if let date = fractionalDateFormatter.date(from: value) {
            return date
        }
        return plainDateFormatter.date(from: value)
    }

    private func formatDate(_ date: Date) -> String {
        date.formatted(
            .dateTime
                .locale(Locale(identifier: "zh_CN"))
                .month(.twoDigits)
                .day(.twoDigits)
                .hour(.twoDigits(amPM: .omitted))
                .minute(.twoDigits)
        )
    }

    private var fractionalDateFormatter: ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }

    private var plainDateFormatter: ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }
}

struct MetricCard: View {
    let title: String
    let value: String
    var accent = false
    let theme: MonitorTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .textCase(.uppercase)
                .foregroundStyle(theme.secondaryText)
            Text(value)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(
                    accent
                    ? AnyShapeStyle(LinearGradient(colors: [theme.highlightStart, theme.highlightEnd], startPoint: .leading, endPoint: .trailing))
                    : AnyShapeStyle(theme.primaryText)
                )
        }
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(accent ? theme.metricAccentBackground : theme.metricBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(theme.metricBorder, lineWidth: 1)
                )
        )
    }
}

struct InfoChip: View {
    let title: String
    let value: String
    let theme: MonitorTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .textCase(.uppercase)
                .foregroundStyle(theme.secondaryText)
            Text(value)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(theme.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(theme.detailBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(theme.detailBorder, lineWidth: 1)
                )
        )
    }
}

struct MonitorTheme {
    let isDark: Bool

    var canvasGradient: [Color] {
        isDark
            ? [
                Color(red: 0.06, green: 0.08, blue: 0.12),
                Color(red: 0.09, green: 0.13, blue: 0.18),
                Color(red: 0.10, green: 0.17, blue: 0.22)
            ]
            : [
                Color(red: 0.99, green: 0.97, blue: 0.93),
                Color(red: 0.92, green: 0.96, blue: 0.99)
            ]
    }

    var auraPrimary: Color {
        isDark
            ? Color(red: 0.18, green: 0.62, blue: 0.63).opacity(0.20)
            : Color(red: 0.99, green: 0.79, blue: 0.48).opacity(0.22)
    }

    var auraSecondary: Color {
        isDark
            ? Color(red: 0.22, green: 0.42, blue: 0.88).opacity(0.16)
            : Color(red: 0.35, green: 0.67, blue: 0.83).opacity(0.16)
    }

    var primaryText: Color {
        isDark ? Color(red: 0.94, green: 0.95, blue: 0.98) : Color(red: 0.14, green: 0.18, blue: 0.25)
    }

    var secondaryText: Color {
        isDark ? Color(red: 0.63, green: 0.70, blue: 0.80) : Color(red: 0.39, green: 0.43, blue: 0.50)
    }

    var warningText: Color {
        isDark ? Color(red: 1.00, green: 0.70, blue: 0.38) : Color(red: 0.80, green: 0.38, blue: 0.16)
    }

    var captureText: Color {
        isDark ? Color(red: 0.50, green: 0.89, blue: 0.86) : Color(red: 0.06, green: 0.47, blue: 0.55)
    }

    var highlightStart: Color {
        isDark ? Color(red: 0.99, green: 0.76, blue: 0.42) : Color(red: 0.93, green: 0.52, blue: 0.18)
    }

    var highlightEnd: Color {
        isDark ? Color(red: 0.44, green: 0.86, blue: 0.88) : Color(red: 0.18, green: 0.56, blue: 0.78)
    }

    var themeButtonTint: Color {
        isDark ? Color(red: 0.32, green: 0.40, blue: 0.96) : Color(red: 0.22, green: 0.30, blue: 0.86)
    }

    var refreshButtonTint: Color {
        isDark ? Color(red: 0.11, green: 0.69, blue: 0.65) : Color(red: 0.08, green: 0.62, blue: 0.57)
    }

    var saveButtonTint: Color {
        isDark ? Color(red: 0.18, green: 0.74, blue: 0.88) : Color(red: 0.12, green: 0.60, blue: 0.78)
    }

    var sliderTint: Color {
        isDark ? Color(red: 0.20, green: 0.81, blue: 0.79) : Color(red: 0.10, green: 0.64, blue: 0.63)
    }

    var editorBackground: Color {
        isDark ? Color(red: 0.08, green: 0.12, blue: 0.16).opacity(0.96) : Color.white.opacity(0.78)
    }

    var editorBorder: Color {
        isDark ? Color(red: 0.21, green: 0.29, blue: 0.36) : Color(red: 0.82, green: 0.84, blue: 0.88)
    }

    var metricBackground: Color {
        isDark ? Color(red: 0.08, green: 0.13, blue: 0.17).opacity(0.84) : Color.white.opacity(0.80)
    }

    var metricAccentBackground: Color {
        isDark ? Color(red: 0.17, green: 0.16, blue: 0.10).opacity(0.86) : Color(red: 1.00, green: 0.95, blue: 0.87)
    }

    var metricBorder: Color {
        isDark ? Color(red: 0.18, green: 0.28, blue: 0.34) : Color(red: 0.82, green: 0.86, blue: 0.91)
    }

    var detailBackground: Color {
        isDark ? Color(red: 0.08, green: 0.13, blue: 0.18).opacity(0.76) : Color.white.opacity(0.72)
    }

    var detailBorder: Color {
        isDark ? Color(red: 0.20, green: 0.28, blue: 0.35) : Color(red: 0.83, green: 0.86, blue: 0.91)
    }

    var cardBorder: Color {
        isDark ? Color(red: 0.20, green: 0.30, blue: 0.37) : Color(red: 0.81, green: 0.85, blue: 0.90)
    }

    var cardShadow: Color {
        isDark ? Color.black.opacity(0.28) : Color.black.opacity(0.08)
    }

    func cardGradient(accent: Bool = false) -> LinearGradient {
        let colors: [Color]
        if isDark {
            if accent {
                colors = [Color(red: 0.18, green: 0.13, blue: 0.09), Color(red: 0.09, green: 0.21, blue: 0.26)]
            } else {
                colors = [Color(red: 0.09, green: 0.13, blue: 0.18), Color(red: 0.11, green: 0.17, blue: 0.24)]
            }
        } else if accent {
            colors = [Color(red: 1.00, green: 0.94, blue: 0.86), Color(red: 0.90, green: 0.96, blue: 1.00)]
        } else {
            colors = [Color.white.opacity(0.90), Color(red: 0.95, green: 0.97, blue: 1.00)]
        }

        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
