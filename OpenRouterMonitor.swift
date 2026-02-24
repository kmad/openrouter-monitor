import Cocoa

// MARK: - Config

enum Config {
    static let file = (NSHomeDirectory() as NSString).appendingPathComponent(".config/openrouter-monitor/api-key")

    static func apiKey() -> String? {
        if let s = try? String(contentsOfFile: file, encoding: .utf8) {
            let k = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !k.isEmpty { return k }
        }
        return ProcessInfo.processInfo.environment["OPENROUTER_API_KEY"]
    }
}

// MARK: - Models

struct CreditsResponse: Codable {
    let data: Credits
    struct Credits: Codable {
        let total_credits: Double
        let total_usage: Double
        var balance: Double { total_credits - total_usage }
    }
}

struct ActivityResponse: Codable {
    let data: [Activity]
    struct Activity: Codable {
        let date: String
        let model: String
        let usage: Double
        let requests: Int
        let prompt_tokens: Int
        let completion_tokens: Int
    }
}

struct APIError: Codable {
    let error: ErrorDetail?
    struct ErrorDetail: Codable {
        let message: String?
        let code: Int?
    }
}

// MARK: - API Client

class API {
    let key: String
    init(key: String) { self.key = key }

    func fetch<T: Codable>(_ path: String, completion: @escaping (Result<T, Error>) -> Void) {
        guard let url = URL(string: "https://openrouter.ai/api/v1" + path) else { return }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("OpenRouterMonitor", forHTTPHeaderField: "X-Title")

        URLSession.shared.dataTask(with: req) { data, response, error in
            if let error = error { return completion(.failure(error)) }
            guard let data = data else { return }

            // Check for API errors
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                let msg: String
                if let apiErr = try? JSONDecoder().decode(APIError.self, from: data),
                   let m = apiErr.error?.message {
                    msg = m
                } else {
                    msg = "HTTP \(http.statusCode)"
                }
                return completion(.failure(NSError(domain: "API", code: http.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: msg])))
            }

            do {
                completion(.success(try JSONDecoder().decode(T.self, from: data)))
            } catch {
                completion(.failure(error))
            }
        }.resume()
    }
}

// MARK: - App Delegate

class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var statusItem: NSStatusItem!
    var menu: NSMenu!
    var api: API?
    var timer: Timer?

    var credits: CreditsResponse.Credits?
    var activity: [ActivityResponse.Activity] = []
    var todayActivity: [ActivityResponse.Activity] = []
    var lastUpdated: Date?
    var lastError: String?

    static let dollarFmt: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        f.maximumFractionDigits = 2
        return f
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateTitle()

        menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        if let key = Config.apiKey() {
            api = API(key: key)
            refresh()
        }

        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    // MARK: - Menu Building

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        if api == nil {
            addLabel(menu, "No API Key Configured", size: 13, bold: true)
            addLabel(menu, "Add key to ~/.config/openrouter-monitor/api-key", size: 11, color: .secondaryLabelColor)
            menu.addItem(.separator())
        } else if let error = lastError {
            addLabel(menu, "Error: \(error)", size: 12, color: .systemRed)
            menu.addItem(.separator())
        }

        if let c = credits {
            // Balance
            let balColor: NSColor
            if c.balance < 1 { balColor = .systemRed }
            else if c.balance < 10 { balColor = .systemOrange }
            else { balColor = .labelColor }
            addLabel(menu, "Balance: \(fmt(c.balance))", size: 14, bold: true, color: balColor)
            addLabel(menu, "Credits: \(fmt(c.total_credits))  \u{00B7}  Used: \(fmt(c.total_usage))", size: 11, color: .secondaryLabelColor)
            menu.addItem(.separator())
        }

        // Daily breakdown (last 10 days)
        let allActivity = todayActivity + activity
        if !allActivity.isEmpty {
            var byDate: [String: [ActivityResponse.Activity]] = [:]
            for item in allActivity {
                // Strip any time portion: "2026-02-22T00:00:00Z" -> "2026-02-22"
                let dateKey = String(item.date.prefix(10))
                byDate[dateKey, default: []].append(item)
            }
            let sortedDates = byDate.keys.sorted(by: >)
            let recentDates = Array(sortedDates.prefix(10))

            let totalRecent = recentDates.flatMap { byDate[$0]! }.reduce(0.0) { $0 + $1.usage }
            addLabel(menu, "Last \(recentDates.count) Days: \(fmt(totalRecent))", size: 12, bold: true)

            let dateParse = DateFormatter()
            dateParse.dateFormat = "yyyy-MM-dd"
            dateParse.timeZone = TimeZone(identifier: "UTC")
            let dateDisplay = DateFormatter()
            dateDisplay.dateFormat = "EEE, MMM d"

            for dateStr in recentDates {
                let items = byDate[dateStr]!
                let dayTotal = items.reduce(0.0) { $0 + $1.usage }
                let dayReqs = items.reduce(0) { $0 + $1.requests }

                let label: String
                if let d = dateParse.date(from: dateStr) {
                    label = dateDisplay.string(from: d)
                } else {
                    label = dateStr
                }

                let padLabel = label.padding(toLength: 12, withPad: " ", startingAt: 0)
                let padCost = fmt(dayTotal).padding(toLength: 8, withPad: " ", startingAt: 0)
                let title = "\(padLabel) \(padCost) \(fmtNum(dayReqs)) req"
                let dayItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                dayItem.attributedTitle = NSAttributedString(string: title, attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
                ])
                dayItem.submenu = buildDaySubmenu(items)
                menu.addItem(dayItem)
            }
            menu.addItem(.separator())
        }

        // Actions
        addAction(menu, "Open Activity Page", #selector(openActivity), "a")

        addAction(menu, "Refresh", #selector(refreshClicked), "r")

        menu.addItem(.separator())
        addAction(menu, "Quit", #selector(quit), "q")
    }

    func buildDaySubmenu(_ items: [ActivityResponse.Activity]) -> NSMenu {
        let sub = NSMenu()
        var grouped: [String: (usage: Double, requests: Int, tokens: Int)] = [:]
        for item in items {
            let e = grouped[item.model] ?? (0, 0, 0)
            grouped[item.model] = (e.usage + item.usage,
                                   e.requests + item.requests,
                                   e.tokens + item.prompt_tokens + item.completion_tokens)
        }
        let sorted = grouped.sorted { $0.value.usage > $1.value.usage }
        let maxName = sorted.map { shortModelName($0.key).count }.max() ?? 20
        for (model, data) in sorted {
            let name = shortModelName(model).padding(toLength: maxName, withPad: " ", startingAt: 0)
            let cost = fmt(data.usage).padding(toLength: 8, withPad: " ", startingAt: 0)
            let reqs = fmtNum(data.requests).padding(toLength: 5, withPad: " ", startingAt: 0)
            let text = "\(name)  \(cost)  \(reqs) req  \(fmtTokens(data.tokens))"
            addLabel(sub, text, size: 11, color: .secondaryLabelColor, mono: true)
        }
        return sub
    }

    func addLabel(_ menu: NSMenu, _ text: String, size: CGFloat, bold: Bool = false,
                  color: NSColor = .labelColor, mono: Bool = false) {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        var attrs: [NSAttributedString.Key: Any] = [.foregroundColor: color]
        if mono {
            attrs[.font] = NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
        } else {
            attrs[.font] = bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size)
        }
        item.attributedTitle = NSAttributedString(string: text, attributes: attrs)
        menu.addItem(item)
    }

    func addAction(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    // MARK: - Title

    func updateTitle() {
        if api == nil {
            statusItem.button?.title = "OR \u{2699}"  // gear
        } else if let error = lastError {
            let _ = error
            statusItem.button?.attributedTitle = NSAttributedString(
                string: "OR \u{26A0}",
                attributes: [.foregroundColor: NSColor.systemOrange,
                             .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)])
        } else if let c = credits {
            let color: NSColor
            if c.balance < 1 { color = .systemRed }
            else if c.balance < 10 { color = .systemOrange }
            else { color = .controlTextColor }
            statusItem.button?.attributedTitle = NSAttributedString(
                string: "OR \(fmt(c.balance))",
                attributes: [.foregroundColor: color,
                             .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)])
        } else {
            statusItem.button?.title = "OR \u{2026}"  // ellipsis
        }
    }

    // MARK: - Actions

    @objc func openActivity() {
        NSWorkspace.shared.open(URL(string: "https://openrouter.ai/activity")!)
    }

    @objc func refreshClicked() { refresh() }
    @objc func quit() { NSApp.terminate(nil) }

    // MARK: - Data Fetching

    func refresh() {
        guard let api = api else { updateTitle(); return }
        lastError = nil

        let today = {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            f.timeZone = TimeZone(identifier: "UTC")
            return f.string(from: Date())
        }()

        api.fetch("/credits") { [weak self] (r: Result<CreditsResponse, Error>) in
            DispatchQueue.main.async {
                switch r {
                case .success(let resp):
                    self?.credits = resp.data
                    self?.lastUpdated = Date()
                    self?.lastError = nil
                case .failure(let err):
                    self?.lastError = err.localizedDescription
                }
                self?.updateTitle()
            }
        }

        api.fetch("/activity") { [weak self] (r: Result<ActivityResponse, Error>) in
            DispatchQueue.main.async {
                if case .success(let resp) = r { self?.activity = resp.data }
            }
        }

        api.fetch("/activity?date=\(today)") { [weak self] (r: Result<ActivityResponse, Error>) in
            DispatchQueue.main.async {
                if case .success(let resp) = r { self?.todayActivity = resp.data }
            }
        }
    }

    // MARK: - Formatting

    func fmt(_ v: Double) -> String {
        Self.dollarFmt.string(from: NSNumber(value: v)) ?? String(format: "$%.2f", v)
    }

    func fmtNum(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    func fmtTokens(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM tok", Double(n) / 1_000_000) }
        if n >= 1_000 { return String(format: "%.0fK tok", Double(n) / 1_000) }
        return "\(n) tok"
    }

    func shortModelName(_ model: String) -> String {
        // "anthropic/claude-sonnet-4-5" -> "claude-sonnet-4-5"
        let parts = model.split(separator: "/", maxSplits: 1)
        let name = parts.count > 1 ? String(parts[1]) : model
        // Truncate if too long for the menu
        if name.count > 30 { return String(name.prefix(27)) + "\u{2026}" }
        return name
    }
}

// MARK: - Main

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
