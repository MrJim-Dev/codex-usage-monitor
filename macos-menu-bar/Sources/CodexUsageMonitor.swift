import AppKit
import Foundation

private let endpoint = URL(string: "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits")!

struct AuthTokens {
    let accessToken: String
    let accountId: String?
}

struct ResetCredit {
    let title: String
    let granted: String?
    let expires: String?
    let detail: String?
}

struct UsageWindow {
    let label: String
    let usedPercent: Double
    let windowMinutes: Int?
    let resetsAt: String?
}

struct RateLimitSnapshot {
    let limitId: String?
    let planType: String?
    let primary: UsageWindow?
    let secondary: UsageWindow?
    let reachedType: String?
    let updatedAt: Date?
}

enum AppError: LocalizedError {
    case authFileMissing(String)
    case invalidAuthFile(String)
    case missingAccessToken(String)
    case badResponse
    case httpFailure(Int, String)

    var errorDescription: String? {
        switch self {
        case .authFileMissing(let path):
            return "Auth file not found: \(path)"
        case .invalidAuthFile(let path):
            return "Auth file is not valid JSON: \(path)"
        case .missingAccessToken(let path):
            return "Missing tokens.access_token in \(path)"
        case .badResponse:
            return "The server returned a response this app could not read."
        case .httpFailure(let code, let body):
            if body.isEmpty {
                return "Request failed with HTTP \(code)."
            }
            return "Request failed with HTTP \(code): \(body)"
        }
    }
}

final class CodexUsageMonitorApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()

    private var isLoading = false
    private var isUsageLoading = false
    private var availableResets: Int?
    private var credits: [ResetCredit] = []
    private var usageSnapshot: RateLimitSnapshot?
    private var lastUpdated: Date?
    private var lastCreditRefreshStarted: Date?
    private var lastUsageRefreshStarted: Date?
    private var creditError: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureStatusItem()
        rebuildMenu()
        refresh(force: true)
    }

    func menuWillOpen(_ menu: NSMenu) {
        rebuildMenu()
        refresh(force: false)
    }

    private func configureStatusItem() {
        if let button = statusItem.button {
            if let image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath.circle", accessibilityDescription: "Codex usage monitor") {
                image.isTemplate = true
                button.image = image
            } else {
                button.title = "Codex"
            }
        }

        menu.delegate = self
        statusItem.menu = menu
    }

    @objc private func refreshMenuClicked() {
        refresh(force: true)
    }

    @objc private func quitClicked() {
        NSApp.terminate(nil)
    }

    private func refresh(force: Bool) {
        refreshUsageSnapshot(force: force)
        refreshCredits(force: force)
    }

    private func refreshCredits(force: Bool) {
        guard !isLoading else {
            return
        }
        if !force, let lastCreditRefreshStarted, Date().timeIntervalSince(lastCreditRefreshStarted) < 60 {
            return
        }

        isLoading = true
        lastCreditRefreshStarted = Date()
        if force {
            creditError = nil
        }
        rebuildMenu()

        do {
            let auth = try loadAuth()
            fetchCredits(auth: auth) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self else {
                        return
                    }
                    self.isLoading = false

                    switch result {
                    case .success(let response):
                        self.availableResets = response.available
                        self.credits = response.credits
                        self.lastUpdated = Date()
                        self.creditError = nil
                    case .failure(let error):
                        self.availableResets = nil
                        self.credits = []
                        self.creditError = error.localizedDescription
                    }

                    self.rebuildMenu()
                }
            }
        } catch {
            isLoading = false
            availableResets = nil
            credits = []
            creditError = error.localizedDescription
            rebuildMenu()
        }
    }

    private func refreshUsageSnapshot(force: Bool) {
        guard !isUsageLoading else {
            return
        }
        if !force, let lastUsageRefreshStarted, Date().timeIntervalSince(lastUsageRefreshStarted) < 300 {
            return
        }

        isUsageLoading = true
        lastUsageRefreshStarted = Date()
        rebuildMenu()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let snapshot = self?.loadLatestRateLimitSnapshot()
            DispatchQueue.main.async {
                guard let self else {
                    return
                }
                self.usageSnapshot = snapshot
                self.isUsageLoading = false
                self.rebuildMenu()
            }
        }
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        updateStatusButton()
        addHeaderRow()

        addSectionTitle("Banked Resets")
        if let creditError, availableResets == nil, credits.isEmpty {
            addCompactRow(
                title: "Unable to load",
                detail: isLoading ? "Retrying..." : "Refresh",
                subtitle: shortError(creditError),
                iconName: "exclamationmark.triangle.fill",
                accent: .systemOrange
            )
        } else {
            let count = availableResets ?? credits.count
            addCompactRow(
                title: "\(count) available",
                detail: isLoading ? "Updating" : "Ready",
                subtitle: credits.isEmpty ? "Credit details load when the API returns them." : nil,
                iconName: "bolt.circle.fill",
                accent: count > 0 ? .systemGreen : .secondaryLabelColor,
                height: credits.isEmpty ? 44 : 38
            )

            for (index, credit) in credits.prefix(3).enumerated() {
                addCredit(credit, index: index + 1)
            }

            if credits.count > 3 {
                addCompactRow(
                    title: "\(credits.count - 3) more",
                    detail: nil,
                    subtitle: "Additional banked reset credits hidden for clarity.",
                    iconName: "ellipsis.circle",
                    accent: .secondaryLabelColor
                )
            }
        }

        menu.addItem(.separator())
        addUsageSection()

        if lastUpdated != nil || usageSnapshot?.updatedAt != nil {
            menu.addItem(.separator())
            if let lastUpdated {
                addTinyRow("Credits \(displayDateString(lastUpdated))")
            }
            if let updatedAt = usageSnapshot?.updatedAt {
                addTinyRow("Usage \(displayDateString(updatedAt))")
            }
        }

        menu.addItem(.separator())
        let refreshItem = NSMenuItem(title: "Refresh", action: #selector(refreshMenuClicked), keyEquivalent: "r")
        refreshItem.target = self
        refreshItem.isEnabled = !isLoading
        menu.addItem(refreshItem)

        let quitItem = NSMenuItem(title: "Quit", action: #selector(quitClicked), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func addCredit(_ credit: ResetCredit, index: Int) {
        var dateParts: [String] = []
        if let expires = credit.expires {
            dateParts.append("Expires \(expires)")
        }
        if let granted = credit.granted {
            dateParts.append("Granted \(granted)")
        }
        addCompactRow(
            title: "Reset credit \(index)",
            detail: nil,
            subtitle: dateParts.isEmpty ? "No date details" : dateParts.joined(separator: " • "),
            iconName: "calendar.badge.clock",
            accent: .systemBlue,
            height: 44
        )
    }

    private func addUsageSection() {
        addSectionTitle("Usage")

        if isUsageLoading {
            addTinyRow("Updating usage in background...")
        }

        guard let snapshot = usageSnapshot else {
            addCompactRow(
                title: "Waiting for usage",
                detail: nil,
                subtitle: "Open Codex, then refresh.",
                iconName: "clock",
                accent: .secondaryLabelColor
            )
            return
        }

        if let reachedType = snapshot.reachedType, reachedType != "null" {
            addCompactRow(
                title: "Limit reached",
                detail: reachedType,
                subtitle: nil,
                iconName: "exclamationmark.octagon.fill",
                accent: .systemRed
            )
        }

        for window in [snapshot.primary, snapshot.secondary].compactMap({ $0 }) {
            addUsageWindow(window)
        }
    }

    private func addUsageWindow(_ window: UsageWindow) {
        let remaining = max(0, 100 - window.usedPercent)
        let subtitle = window.resetsAt.map { "Resets \($0)" } ?? window.windowMinutes.map { "Window \(durationText(minutes: $0))" }
        addProgressRow(
            title: window.label,
            detail: "\(percentText(remaining)) left",
            subtitle: subtitle,
            remainingPercent: remaining,
            iconName: window.windowMinutes == 10_080 ? "calendar" : "timer",
            accent: colorForRemaining(remaining)
        )
    }

    private func updateStatusButton() {
        guard let button = statusItem.button else {
            return
        }

        if let image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath.circle", accessibilityDescription: "Codex usage monitor") {
            image.isTemplate = true
            button.image = image
        }

        if let availableResets {
            button.title = " \(availableResets)"
        } else {
            button.title = ""
        }
    }

    private func addHeaderRow() {
        var parts: [String] = []
        if let availableResets {
            parts.append("\(availableResets) resets")
        } else if isLoading {
            parts.append("Loading resets")
        }

        if let primary = usageSnapshot?.primary {
            parts.append("5h \(percentText(max(0, 100 - primary.usedPercent))) left")
        }
        if let secondary = usageSnapshot?.secondary {
            parts.append("Weekly \(percentText(max(0, 100 - secondary.usedPercent))) left")
        }
        if parts.isEmpty {
            parts.append("Usage snapshot pending")
        }

        addCompactRow(
            title: "Codex Limits",
            detail: isLoading || isUsageLoading ? "Updating" : nil,
            subtitle: parts.joined(separator: " | "),
            iconName: "sparkles",
            accent: .systemCyan,
            height: 48
        )
        menu.addItem(.separator())
    }

    private func addSectionTitle(_ title: String) {
        let item = NSMenuItem()
        let label = label(title.uppercased(), font: .systemFont(ofSize: 10, weight: .bold), color: .tertiaryLabelColor)
        label.frame = NSRect(x: 18, y: 2, width: 310, height: 16)

        let view = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 20))
        view.addSubview(label)
        item.view = view
        menu.addItem(item)
    }

    private func addCompactRow(
        title: String,
        detail: String?,
        subtitle: String?,
        iconName: String,
        accent: NSColor,
        height: CGFloat = 44
    ) {
        let item = NSMenuItem()
        item.view = rowView(
            title: title,
            detail: detail,
            subtitle: subtitle,
            iconName: iconName,
            accent: accent,
            height: height,
            progress: nil
        )
        menu.addItem(item)
    }

    private func addProgressRow(
        title: String,
        detail: String,
        subtitle: String?,
        remainingPercent: Double,
        iconName: String,
        accent: NSColor
    ) {
        let item = NSMenuItem()
        item.view = rowView(
            title: title,
            detail: detail,
            subtitle: subtitle,
            iconName: iconName,
            accent: accent,
            height: 56,
            progress: remainingPercent
        )
        menu.addItem(item)
    }

    private func addTinyRow(_ text: String) {
        let item = NSMenuItem()
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 20))
        let textLabel = label(text, font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
        textLabel.frame = NSRect(x: 18, y: 2, width: 324, height: 16)
        view.addSubview(textLabel)
        item.view = view
        menu.addItem(item)
    }

    private func rowView(
        title: String,
        detail: String?,
        subtitle: String?,
        iconName: String,
        accent: NSColor,
        height: CGFloat,
        progress: Double?
    ) -> NSView {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: height))
        let hasProgress = progress != nil
        let titleY: CGFloat
        let subtitleY: CGFloat
        let iconY: CGFloat
        let progressY: CGFloat

        if hasProgress {
            titleY = 34
            subtitleY = 19
            iconY = 28
            progressY = 8
        } else if subtitle != nil {
            titleY = height - 21
            subtitleY = 8
            iconY = height - 27
            progressY = 0
        } else {
            titleY = (height - 17) / 2
            subtitleY = 0
            iconY = (height - 17) / 2
            progressY = 0
        }

        let iconView = NSImageView(frame: NSRect(x: 18, y: iconY, width: 17, height: 17))
        if let image = NSImage(systemSymbolName: iconName, accessibilityDescription: title) {
            image.isTemplate = true
            iconView.image = image
            iconView.contentTintColor = accent
        }
        view.addSubview(iconView)

        let titleLabel = label(title, font: .systemFont(ofSize: 13, weight: .semibold), color: .labelColor)
        titleLabel.frame = NSRect(x: 48, y: titleY, width: detail == nil ? 292 : 174, height: 17)
        view.addSubview(titleLabel)

        if let detail {
            let detailLabel = label(detail, font: .systemFont(ofSize: 12, weight: .semibold), color: accent)
            detailLabel.alignment = .right
            detailLabel.frame = NSRect(x: 238, y: titleY, width: 104, height: 17)
            view.addSubview(detailLabel)
        }

        if let subtitle {
            let subtitleLabel = label(subtitle, font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
            subtitleLabel.frame = NSRect(x: 48, y: subtitleY, width: 292, height: 14)
            view.addSubview(subtitleLabel)
        }

        if let progress {
            let progressBar = NSProgressIndicator(frame: NSRect(x: 48, y: progressY, width: 292, height: 5))
            progressBar.isIndeterminate = false
            progressBar.minValue = 0
            progressBar.maxValue = 100
            progressBar.doubleValue = min(100, max(0, progress))
            progressBar.controlSize = .small
            progressBar.style = .bar
            view.addSubview(progressBar)
        }

        return view
    }

    private func label(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
        let textField = NSTextField(labelWithString: text)
        textField.font = font
        textField.textColor = color
        textField.lineBreakMode = .byTruncatingTail
        textField.maximumNumberOfLines = 1
        textField.allowsDefaultTighteningForTruncation = true
        return textField
    }

    private func colorForRemaining(_ remaining: Double) -> NSColor {
        if remaining <= 20 {
            return .systemRed
        }
        if remaining <= 40 {
            return .systemOrange
        }
        return .systemGreen
    }

    private func shortError(_ error: String) -> String {
        if error.count <= 70 {
            return error
        }
        return String(error.prefix(67)) + "..."
    }

    private func loadAuth() throws -> AuthTokens {
        let path = NSString(string: "~/.codex/auth.json").expandingTildeInPath
        guard FileManager.default.fileExists(atPath: path) else {
            throw AppError.authFileMissing(path)
        }

        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        guard
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let tokens = json["tokens"] as? [String: Any]
        else {
            throw AppError.invalidAuthFile(path)
        }

        guard let accessToken = tokens["access_token"] as? String, !accessToken.isEmpty else {
            throw AppError.missingAccessToken(path)
        }

        let accountId = tokens["account_id"] as? String
        return AuthTokens(accessToken: accessToken, accountId: accountId)
    }

    private func loadLatestRateLimitSnapshot() -> RateLimitSnapshot? {
        let sessionsPath = NSString(string: "~/.codex/sessions").expandingTildeInPath
        let sessionsURL = URL(fileURLWithPath: sessionsPath)

        guard let enumerator = FileManager.default.enumerator(
            at: sessionsURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var files: [(url: URL, modified: Date)] = []
        for case let url as URL in enumerator where url.pathExtension == "jsonl" {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            files.append((url, modified))
        }

        let recentFiles = files
            .sorted { $0.modified > $1.modified }
            .prefix(20)

        var best: RateLimitSnapshot?
        for file in recentFiles {
            guard let content = tailString(from: file.url, maxBytes: 512 * 1024) else {
                continue
            }

            for line in content.split(separator: "\n").reversed() {
                guard
                    let data = String(line).data(using: .utf8),
                    let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                    let payload = object["payload"] as? [String: Any],
                    let rateLimits = payload["rate_limits"] as? [String: Any]
                else {
                    continue
                }

                let timestamp = firstDateValue(object["timestamp"]) ?? file.modified
                let snapshot = parseRateLimits(rateLimits, updatedAt: timestamp)

                if best == nil || (snapshot.updatedAt ?? .distantPast) > (best?.updatedAt ?? .distantPast) {
                    best = snapshot
                }

                break
            }
        }

        return best
    }

    private func tailString(from url: URL, maxBytes: UInt64) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer {
            try? handle.close()
        }

        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > maxBytes ? size - maxBytes : 0
        do {
            try handle.seek(toOffset: start)
            let data = try handle.readToEnd() ?? Data()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    private func parseRateLimits(_ object: [String: Any], updatedAt: Date?) -> RateLimitSnapshot {
        let limitId = firstString(in: object, keys: ["limit_id", "limitId"])
        let planType = firstString(in: object, keys: ["plan_type", "planType"])
        let reachedType = firstString(in: object, keys: ["rate_limit_reached_type", "rateLimitReachedType"])

        return RateLimitSnapshot(
            limitId: limitId,
            planType: planType,
            primary: parseUsageWindow(object["primary"] as? [String: Any], fallbackLabel: "5h Session"),
            secondary: parseUsageWindow(object["secondary"] as? [String: Any], fallbackLabel: "Weekly"),
            reachedType: reachedType,
            updatedAt: updatedAt
        )
    }

    private func parseUsageWindow(_ object: [String: Any]?, fallbackLabel: String) -> UsageWindow? {
        guard let object, let usedPercent = numberValue(object["used_percent"] ?? object["usedPercent"]) else {
            return nil
        }

        let windowMinutes = intValue(object["window_minutes"] ?? object["windowMinutes"])
        let label = labelForWindow(minutes: windowMinutes) ?? fallbackLabel
        let resetValue = object["resets_at"] ?? object["resetsAt"]
        let resetsAt = resetValue.flatMap { formatDate($0) }

        return UsageWindow(
            label: label,
            usedPercent: usedPercent,
            windowMinutes: windowMinutes,
            resetsAt: resetsAt
        )
    }

    private func fetchCredits(auth: AuthTokens, completion: @escaping (Result<(available: Int, credits: [ResetCredit]), Error>) -> Void) {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue("Bearer \(auth.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("Codex Desktop", forHTTPHeaderField: "originator")
        request.setValue("codex-usage-monitor/1.0", forHTTPHeaderField: "User-Agent")
        if let accountId = auth.accountId {
            request.setValue(accountId, forHTTPHeaderField: "ChatGPT-Account-ID")
        }

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                completion(.failure(error))
                return
            }

            if let httpResponse = response as? HTTPURLResponse, !(200...299).contains(httpResponse.statusCode) {
                let body = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                completion(.failure(AppError.httpFailure(httpResponse.statusCode, body)))
                return
            }

            guard
                let data,
                let json = try? JSONSerialization.jsonObject(with: data)
            else {
                completion(.failure(AppError.badResponse))
                return
            }

            let credits = self.extractCredits(from: json)
            let available = self.extractAvailableCount(from: json) ?? credits.count
            completion(.success((available, credits)))
        }.resume()
    }

    private func extractAvailableCount(from json: Any) -> Int? {
        guard let object = json as? [String: Any] else {
            return nil
        }

        for key in ["available_resets", "availableResets", "available_reset_count", "availableResetCount", "count"] {
            if let value = object[key] as? Int {
                return value
            }
            if let value = object[key] as? String, let number = Int(value) {
                return number
            }
        }

        return nil
    }

    private func extractCredits(from json: Any) -> [ResetCredit] {
        var objects: [[String: Any]] = []
        walk(json, into: &objects)

        var seen = Set<String>()
        return objects.compactMap { object in
            guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
                  let marker = String(data: data, encoding: .utf8),
                  !seen.contains(marker)
            else {
                return nil
            }
            seen.insert(marker)

            let title = firstString(in: object, keys: ["title", "name", "label", "type", "kind", "description"]) ?? "Rate limit reset credit"
            let granted = firstDateString(in: object, keys: ["granted_at", "grantedAt", "granted"])
            let expires = firstDateString(in: object, keys: ["expires_at", "expiresAt", "expires", "expiration", "expired_at"])
            let detail = firstString(in: object, keys: ["detail", "details", "message", "reason"])

            return ResetCredit(title: title, granted: granted, expires: expires, detail: detail)
        }
    }

    private func walk(_ value: Any, into objects: inout [[String: Any]]) {
        if let object = value as? [String: Any] {
            let lowerKeys = Set(object.keys.map { $0.lowercased() })
            let hasCreditField = !lowerKeys.intersection([
                "granted_at",
                "grantedat",
                "granted",
                "expires_at",
                "expiresat",
                "expires",
                "expiration",
                "detail",
                "details"
            ]).isEmpty

            let hasResetText = object.values.contains { child in
                guard let text = child as? String else {
                    return false
                }
                return text.localizedCaseInsensitiveContains("reset")
            }

            if hasCreditField || hasResetText {
                objects.append(object)
            }

            for child in object.values {
                walk(child, into: &objects)
            }
        } else if let array = value as? [Any] {
            for child in array {
                walk(child, into: &objects)
            }
        }
    }

    private func firstString(in object: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = object[key] as? String, !value.isEmpty {
                return value
            }
            if let value = object[key] as? NSNumber {
                return value.stringValue
            }
        }
        return nil
    }

    private func firstDateValue(_ value: Any?) -> Date? {
        guard let value else {
            return nil
        }

        if let number = value as? NSNumber {
            var seconds = number.doubleValue
            if seconds > 10_000_000_000 {
                seconds = seconds / 1000
            }
            return Date(timeIntervalSince1970: seconds)
        }

        guard let raw = value as? String, !raw.isEmpty else {
            return nil
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: raw) {
            return date
        }

        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: raw)
    }

    private func numberValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber {
            return number.doubleValue
        }
        if let string = value as? String {
            return Double(string)
        }
        return nil
    }

    private func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber {
            return number.intValue
        }
        if let string = value as? String {
            return Int(string)
        }
        return nil
    }

    private func labelForWindow(minutes: Int?) -> String? {
        guard let minutes else {
            return nil
        }
        if minutes == 300 {
            return "5h Session"
        }
        if minutes == 10_080 {
            return "Weekly"
        }
        return durationText(minutes: minutes)
    }

    private func durationText(minutes: Int) -> String {
        if minutes % 10_080 == 0 {
            let weeks = minutes / 10_080
            return weeks == 1 ? "1 week" : "\(weeks) weeks"
        }
        if minutes % 60 == 0 {
            let hours = minutes / 60
            return hours == 1 ? "1 hour" : "\(hours) hours"
        }
        return "\(minutes) minutes"
    }

    private func percentText(_ value: Double) -> String {
        if value.rounded() == value {
            return "\(Int(value))%"
        }
        return String(format: "%.1f%%", value)
    }

    private func firstDateString(in object: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = object[key] {
                return formatDate(value)
            }
        }
        return nil
    }

    private func formatDate(_ value: Any) -> String? {
        if let number = value as? NSNumber {
            var seconds = number.doubleValue
            if seconds > 10_000_000_000 {
                seconds = seconds / 1000
            }
            return displayDateString(Date(timeIntervalSince1970: seconds))
        }

        guard let raw = value as? String, !raw.isEmpty else {
            return nil
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: raw) {
            return displayDateString(date)
        }

        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: raw) {
            return displayDateString(date)
        }

        return raw
    }

    private func displayDateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, h:mm a"
        return formatter.string(from: date)
    }

    private func wrap(_ text: String, width: Int) -> [String] {
        var lines: [String] = []
        var current = ""

        for word in text.split(separator: " ") {
            let next = current.isEmpty ? String(word) : "\(current) \(word)"
            if next.count > width, !current.isEmpty {
                lines.append(current)
                current = String(word)
            } else {
                current = next
            }
        }

        if !current.isEmpty {
            lines.append(current)
        }

        return lines.isEmpty ? [text] : lines
    }
}

let app = NSApplication.shared
let delegate = CodexUsageMonitorApp()
app.delegate = delegate
app.run()
