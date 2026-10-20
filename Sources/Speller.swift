import AppKit

// MARK: - 모델

enum Mark {
    case spelling, spacing, standard, statistical, underline

    init?(tag: String) {
        if tag.contains("red_text") { self = .spelling }
        else if tag.contains("green_text") { self = .spacing }
        else if tag.contains("violet_text") { self = .standard }
        else if tag.contains("blue_text") { self = .statistical }
        else if tag.contains("result_underline") { self = .underline }
        else { return nil }
    }

    var color: NSColor {
        switch self {
        case .spelling: return .systemRed
        case .spacing: return .systemGreen
        case .standard: return .systemPurple
        case .statistical: return .systemBlue
        case .underline: return .systemOrange
        }
    }
}

struct Span {
    var text: String
    var mark: Mark?
}

/// 원문·교정 대응 단위
struct Part {
    let original: String
    let corrected: String
    let mark: Mark?
    var accepted = true

    var isChange: Bool { mark != nil && original != corrected }
    var output: String { accepted ? corrected : original }
}

enum SpellError: LocalizedError, Equatable {
    case noKey, invalidKey, badResponse, server(String)

    var errorDescription: String? {
        switch self {
        case .noKey: return "네이버 검사기 키를 못 가져옴"
        case .invalidKey: return "네이버 검사기 키가 만료됨"
        case .badResponse: return "네이버 응답 형식이 바뀐 것 같음"
        case .server(let m): return "네이버 오류: \(m)"
        }
    }
}

// MARK: - HTML 파싱

enum SpellHTML {
    static func parse(_ html: String) -> [Span] {
        var spans: [Span] = []
        var current: Mark?
        var buf = ""
        func flush() {
            if !buf.isEmpty { spans.append(Span(text: decode(buf), mark: current)) }
            buf = ""
        }
        var i = html.startIndex
        while i < html.endIndex {
            if html[i] == "<", let close = html[i...].firstIndex(of: ">") {
                let tag = String(html[html.index(after: i)..<close])
                if tag.hasPrefix("br") {
                    buf += "\n"
                } else if tag.hasPrefix("/") {
                    flush()
                    current = nil
                } else {
                    flush()
                    current = Mark(tag: tag)
                }
                i = html.index(after: close)
            } else {
                buf.append(html[i])
                i = html.index(after: i)
            }
        }
        flush()
        return spans
    }

    // 네이버는 &를 이스케이프하지 않으므로 &amp; 는 그대로 둠
    static func decode(_ s: String) -> String {
        s.replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }

    /// 원문 밑줄 구간과 교정 구간을 순서대로 짝지음
    static func align(origin: [Span], fixed: [Span]) -> [Part]? {
        let o = origin.filter { $0.mark != nil }
        let f = fixed.filter { $0.mark != nil }
        guard o.count == f.count else { return nil }
        var parts: [Part] = []
        var k = 0
        for s in fixed {
            if let m = s.mark {
                parts.append(Part(original: o[k].text, corrected: s.text, mark: m))
                k += 1
            } else {
                parts.append(Part(original: s.text, corrected: s.text, mark: nil))
            }
        }
        return parts
    }
}

// MARK: - 텍스트 분할

enum Piece {
    case keep(String)
    case check(String)
}

enum Chunker {
    /// 요청당 글자 수 제한 대응. 줄바꿈 > 공백 순으로 끊음
    static func split(_ text: String, limit: Int = 300) -> [Piece] {
        var tokens: [String] = []
        var cur = ""
        var curIsSpace: Bool?
        for ch in text {
            let isSpace = ch.isWhitespace
            if isSpace != curIsSpace, !cur.isEmpty {
                tokens.append(cur)
                cur = ""
            }
            cur.append(ch)
            curIsSpace = isSpace
            if !isSpace, cur.count >= limit {
                tokens.append(cur)
                cur = ""
            }
        }
        if !cur.isEmpty { tokens.append(cur) }

        var pieces: [Piece] = []
        func isSpace(_ t: String) -> Bool { t.first?.isWhitespace ?? false }
        func emit(_ toks: [String]) {
            var t = toks
            var lead = "", trail = ""
            if let f = t.first, isSpace(f) { lead = f; t.removeFirst() }
            if let l = t.last, isSpace(l) { trail = l; t.removeLast() }
            if !lead.isEmpty { pieces.append(.keep(lead)) }
            if !t.isEmpty { pieces.append(.check(t.joined())) }
            if !trail.isEmpty { pieces.append(.keep(trail)) }
        }

        var group: [String] = []
        var len = 0
        for tok in tokens {
            if len + tok.count > limit, !group.isEmpty {
                let cut = group.lastIndex(where: { $0.contains("\n") }) ?? group.lastIndex(where: isSpace)
                if let cut = cut, cut > 0 {
                    emit(Array(group[..<cut]))
                    pieces.append(.keep(group[cut]))
                    group = Array(group[(cut + 1)...])
                } else {
                    emit(group)
                    group = []
                }
                len = group.reduce(0) { $0 + $1.count }
            }
            group.append(tok)
            len += tok.count
        }
        emit(group)
        return pieces
    }
}

// MARK: - 네이버 맞춤법 검사기

final class NaverSpeller {
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"

    private var passportKey: String?
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        return URLSession(configuration: c)
    }()

    /// 완료 콜백은 메인 스레드
    func check(_ text: String, completion: @escaping (Result<[Part], Error>) -> Void) {
        let pieces = Chunker.split(text)
        var parts: [Part] = []
        func next(_ i: Int) {
            if i == pieces.count {
                DispatchQueue.main.async { completion(.success(parts)) }
                return
            }
            switch pieces[i] {
            case .keep(let s):
                parts.append(Part(original: s, corrected: s, mark: nil))
                next(i + 1)
            case .check(let s):
                checkChunk(s, retry: true) { r in
                    switch r {
                    case .success(let p):
                        parts += p
                        next(i + 1)
                    case .failure(let e):
                        DispatchQueue.main.async { completion(.failure(e)) }
                    }
                }
            }
        }
        next(0)
    }

    private func checkChunk(_ s: String, retry: Bool, completion: @escaping (Result<[Part], Error>) -> Void) {
        withKey { r in
            switch r {
            case .failure(let e):
                completion(.failure(e))
            case .success(let key):
                self.request(s, key: key) { r in
                    if case .failure(let e) = r, (e as? SpellError) == .invalidKey, retry {
                        self.passportKey = nil
                        self.checkChunk(s, retry: false, completion: completion)
                    } else {
                        completion(r)
                    }
                }
            }
        }
    }

    /// 검색 결과 페이지에 박힌 passportKey 추출
    private func withKey(_ completion: @escaping (Result<String, Error>) -> Void) {
        if let key = passportKey { return completion(.success(key)) }
        let url = URL(string: "https://search.naver.com/search.naver?where=nexearch&sm=top_hty&fbm=0&ie=utf8&query=" + Self.encode("맞춤법검사기"))!
        var req = URLRequest(url: url)
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        session.dataTask(with: req) { data, _, err in
            if let err = err { return completion(.failure(err)) }
            guard let data = data, let html = String(data: data, encoding: .utf8),
                  let r = html.range(of: "passportKey=[A-Za-z0-9]+", options: .regularExpression) else {
                return completion(.failure(SpellError.noKey))
            }
            let key = String(html[r].dropFirst("passportKey=".count))
            self.passportKey = key
            completion(.success(key))
        }.resume()
    }

    private func request(_ s: String, key: String, completion: @escaping (Result<[Part], Error>) -> Void) {
        let query = [("passportKey", key), ("_callback", "cb"), ("q", s), ("where", "nexearch"), ("color_blindness", "0")]
            .map { "\($0.0)=\(Self.encode($0.1))" }
            .joined(separator: "&")
        var req = URLRequest(url: URL(string: "https://m.search.naver.com/p/csearch/ocontent/util/SpellerProxy?" + query)!)
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://search.naver.com/", forHTTPHeaderField: "Referer")
        session.dataTask(with: req) { data, _, err in
            if let err = err { return completion(.failure(err)) }
            guard let data = data, let body = String(data: data, encoding: .utf8),
                  let open = body.firstIndex(of: "("), let close = body.lastIndex(of: ")"), open < close,
                  let json = try? JSONSerialization.jsonObject(with: Data(body[body.index(after: open)..<close].utf8)) as? [String: Any],
                  let message = json["message"] as? [String: Any] else {
                return completion(.failure(SpellError.badResponse))
            }
            if let error = message["error"] as? String {
                return completion(.failure(error.contains("키") ? SpellError.invalidKey : SpellError.server(error)))
            }
            guard let result = message["result"] as? [String: Any],
                  let originHTML = result["origin_html"] as? String,
                  let fixedHTML = result["html"] as? String else {
                return completion(.failure(SpellError.badResponse))
            }
            let fixed = SpellHTML.parse(fixedHTML)
            if let parts = SpellHTML.align(origin: SpellHTML.parse(originHTML), fixed: fixed),
               parts.map({ $0.original }).joined() == s {
                completion(.success(parts))
            } else {
                // 대응 실패 시 청크 전체를 한 덩어리 교정으로 취급
                let corrected = fixed.map { $0.text }.joined()
                completion(.success([Part(original: s, corrected: corrected, mark: corrected == s ? nil : .spelling)]))
            }
        }.resume()
    }

    private static let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")

    static func encode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}
