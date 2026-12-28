import Foundation

enum GoogleHealthError: LocalizedError {
    case api(status: Int, message: String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case let .api(status, message): "Google Health request failed (\(status)). \(message)"
        case let .decoding(message): "Unexpected Google Health response: \(message)"
        }
    }
}

/// REST client for Google Health API v4. Only the app and its background task use it; widgets never do.
///
/// - Throttled to ~2 requests/second (unverified apps get 2.5 QPS per user).
/// - 429 / 5xx: retried with `Retry-After` or exponential backoff (max 4 tries).
/// - Timeouts and dropped connections: retried twice (2 s, 4 s).
/// - 401: one forced token refresh, then retry.
actor GoogleHealthClient {
    static let shared = GoogleHealthClient(auth: .shared)

    static let base = URL(string: "https://health.googleapis.com/v4/users/me")!
    /// Fitbit / Pixel only - excludes the HEALTH_KIT copies that would double-count steps.
    static let wearablesFamily = "users/me/dataSourceFamilies/google-wearables"

    private let auth: GoogleAuth
    private let session: URLSession
    private var lastRequestAt = Date.distantPast
    private let minInterval: TimeInterval = 0.5
    private(set) var requestCount = 0

    init(auth: GoogleAuth, session: URLSession = .shared) {
        self.auth = auth
        self.session = session
    }

    // MARK: Endpoints

    func identity() async throws -> IdentityResponse {
        try await send(URLRequest(url: Self.base.appending(path: "identity")))
    }

    /// `GET dataTypes/{type}/dataPoints` (or `:reconcile`), following `nextPageToken` (empty pages included).
    func list(_ dataType: String, filter: String?, pageSize: Int, family: String? = nil,
              reconcile: Bool = false, maxPages: Int = 200) async throws -> [DataPointDTO] {
        var all: [DataPointDTO] = []
        var pageToken: String?
        var pages = 0
        repeat {
            var components = URLComponents(
                url: Self.base.appending(path: "dataTypes/\(dataType)/dataPoints\(reconcile ? ":reconcile" : "")"),
                resolvingAgainstBaseURL: false
            )!
            var items = [URLQueryItem(name: "pageSize", value: String(pageSize))]
            if let filter { items.append(.init(name: "filter", value: filter)) }
            if let family { items.append(.init(name: "dataSourceFamily", value: family)) }
            if let pageToken { items.append(.init(name: "pageToken", value: pageToken)) }
            components.queryItems = items
            let response: ListResponse = try await send(URLRequest(url: components.url!))
            all.append(contentsOf: response.dataPoints ?? [])
            pageToken = response.nextPageToken
            pages += 1
        } while pageToken != nil && pages < maxPages
        return all
    }

    /// `POST dataTypes/heart-rate/dataPoints:rollUp` in 60 s windows -> per-minute avg/min/max.
    /// The API caps heart-rate rollups at 14 days per range; callers chunk.
    func heartRateMinutes(from start: Date, to end: Date) async throws -> [RollupResponse.Point] {
        var all: [RollupResponse.Point] = []
        var pageToken: String?
        repeat {
            var body: [String: Any] = [
                "range": ["startTime": Self.iso(start), "endTime": Self.iso(end)],
                "windowSize": "60s",
                "pageSize": 10000,
            ]
            if let pageToken { body["pageToken"] = pageToken }
            var request = URLRequest(url: Self.base.appending(path: "dataTypes/heart-rate/dataPoints:rollUp"))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let response: RollupResponse = try await send(request)
            all.append(contentsOf: response.rollupDataPoints ?? [])
            pageToken = response.nextPageToken
        } while pageToken != nil
        return all
    }

    // MARK: Transport

    private func send<T: Decodable>(_ request: URLRequest, attempt: Int = 0, refreshed: Bool = false) async throws -> T {
        try await throttle()
        var request = request
        let token = try await auth.validAccessToken()
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 60

        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where Self.isTransient(error) && attempt < 2 {
            // A timeout or a dropped connection (weak signal, switching networks): wait and try again.
            requestCount += 1
            try await Task.sleep(for: .seconds(pow(2, Double(attempt)) * 2))
            return try await send(request, attempt: attempt + 1, refreshed: refreshed)
        }
        requestCount += 1
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        switch status {
        case 200..<300:
            do {
                return try Self.decoder.decode(T.self, from: data)
            } catch {
                throw GoogleHealthError.decoding("\(request.url?.path ?? ""): \(error)")
            }
        case 401 where !refreshed:
            _ = try await auth.forceRefresh()
            return try await send(request, attempt: attempt, refreshed: true)
        case let code where [429, 500, 502, 503, 504].contains(code) && attempt < 3:
            let retryAfter = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
            let delay = min(retryAfter ?? pow(2, Double(attempt)) * 1.1, 30)
            try await Task.sleep(for: .seconds(delay))
            return try await send(request, attempt: attempt + 1, refreshed: refreshed)
        default:
            let message = (try? Self.decoder.decode(APIErrorResponse.self, from: data))?.error.message
                ?? String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw GoogleHealthError.api(status: status, message: message)
        }
    }

    /// Network errors worth another try. "Not connected to the internet" is not: it fails fast, and the sync stops.
    static func isTransient(_ error: URLError) -> Bool {
        [.timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed].contains(error.code)
    }

    private func throttle() async throws {
        let wait = minInterval - Date().timeIntervalSince(lastRequestAt)
        if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
        lastRequestAt = Date()
    }

    // MARK: Dates

    /// "2026-11-07T10:00:00Z"
    static func iso(_ date: Date) -> String { rfc3339.string(from: date) }

    /// "2026-11-07" in UTC. Civil-date filters always pad a day on each side, so UTC is fine.
    static func civilDate(_ date: Date) -> String { CivilDayFormat.utc(date) }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let raw = try decoder.singleValueContainer().decode(String.self)
            guard let date = parseRFC3339(raw) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(raw)"))
            }
            return date
        }
        return decoder
    }()

    /// Accepts "2026-11-08T20:33:31Z", "...31.8Z" and "...59.356151Z" (variable fractional digits).
    static func parseRFC3339(_ raw: String) -> Date? {
        var main = raw
        var fraction = 0.0
        if let dot = raw.firstIndex(of: "."), let zone = raw[dot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) {
            fraction = Double("0" + raw[dot..<zone]) ?? 0
            main = String(raw[..<dot]) + String(raw[zone...])
        }
        guard let date = rfc3339.date(from: main) else { return nil }
        return date.addingTimeInterval(fraction)
    }

    nonisolated(unsafe) private static let rfc3339: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
}
