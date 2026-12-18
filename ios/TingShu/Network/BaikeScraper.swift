import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct ScrapeResult: Codable, Hashable {
    var title: String
    var author: String
    var desc: String
    var cover: String
    var url: String
}

/// 百度百科刮削（`BaikeLemmaCardApi`），失败即返回 nil，由调用方用原名兜底。
final class BaikeScraper {
    static let endpoint = "https://baike.baidu.com/api/openapi/BaikeLemmaCardApi"

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func url(for query: String) -> URL? {
        var comp = URLComponents(string: Self.endpoint)
        comp?.queryItems = [
            URLQueryItem(name: "scope", value: "103"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "appid", value: "379020"),
            URLQueryItem(name: "bk_key", value: query),
            URLQueryItem(name: "bk_length", value: "400")
        ]
        return comp?.url
    }

    func scrape(query: String) async throws -> ScrapeResult? {
        guard let url = url(for: query) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue(TingShuHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://baike.baidu.com/", forHTTPHeaderField: "Referer")
        let (data, _) = try await session.data(for: request)
        return Self.parse(data)
    }

    /// 依次用候选名尝试（间隔 260ms），全部失败返回 nil。
    func scrapeWithCandidates(_ candidates: [String]) async -> (result: ScrapeResult, query: String)? {
        for (index, query) in candidates.enumerated() {
            if index > 0 {
                try? await Task.sleep(nanoseconds: 260_000_000)
            }
            if let result = try? await scrape(query: query), result.title.count > 0 {
                return (result, query)
            }
        }
        return nil
    }

    static func parse(_ data: Data) -> ScrapeResult? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let title = TingShuHTTP.toString(obj["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { return nil }
        var desc = TingShuHTTP.toString(obj["abstract"])
        if desc.isEmpty { desc = TingShuHTTP.toString(obj["desc"]) }
        if desc.count > 160 {
            desc = String(desc.prefix(160)) + "…"
        }
        var cover = TingShuHTTP.toString(obj["image"])
        if cover.hasPrefix("//") { cover = "https:" + cover }
        var author = ""
        if let cards = obj["card"] as? [[String: Any]] {
            for card in cards {
                let name = TingShuHTTP.toString(card["name"])
                if name.contains("作者") || name.contains("原著") {
                    // 实际接口 card[].value 是 [String]（Api.java optString(0)）；兼容对象数组与纯字符串
                    if let values = card["value"] as? [String] {
                        author = (values.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    } else if let values = card["value"] as? [[String: Any]], let first = values.first {
                        author = TingShuHTTP.toString(first["text"]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if author.isEmpty { author = TingShuHTTP.toString(first["value"]) }
                    } else if let single = card["value"] as? String {
                        author = single.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    break
                }
            }
        }
        return ScrapeResult(
            title: title,
            author: author,
            desc: desc,
            cover: cover,
            url: TingShuHTTP.toString(obj["url"])
        )
    }
}
