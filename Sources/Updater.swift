import Foundation

/// GitHub 최신 릴리스 조회로 새 버전 확인
final class Updater {
    struct Release {
        let version: String
        let url: URL
    }

    static let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"

    private static let api = URL(string: "https://api.github.com/repos/shjung84/SpellFix/releases/latest")!
    private static let interval: TimeInterval = 24 * 60 * 60

    /// 현재보다 새 릴리스. 없거나 미확인이면 nil
    private(set) var newer: Release?
    private(set) var checked = false
    private var lastCheck: Date?
    private var running = false

    /// 마지막 확인 후 하루 지났을 때만 조회. 완료 시 메인 큐에서 콜백
    func checkIfNeeded(_ done: @escaping () -> Void) {
        if running { return }
        if let last = lastCheck, Date().timeIntervalSince(last) < Self.interval { return }
        running = true
        var req = URLRequest(url: Self.api, timeoutInterval: 10)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("SpellFix", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            let release = data.flatMap(Self.parse)
            DispatchQueue.main.async {
                self.running = false
                // 실패 시 lastCheck 미갱신 → 다음 메뉴 열 때 재시도
                guard let r = release else { return }
                self.lastCheck = Date()
                self.checked = true
                self.newer = Self.isNewer(r.version, than: Self.current) ? r : nil
                done()
            }
        }.resume()
    }

    private static func parse(_ data: Data) -> Release? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = obj["tag_name"] as? String,
              let link = obj["html_url"] as? String, let url = URL(string: link) else { return nil }
        let v = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return Release(version: v, url: url)
    }

    /// "1.10" > "1.9" 처럼 숫자 단위 비교
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }
        let y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}
