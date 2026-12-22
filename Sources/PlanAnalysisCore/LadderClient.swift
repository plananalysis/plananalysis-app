import Foundation

public struct LadderUploadResult: Sendable {
    public var accepted: Int
    public var detailURLs: [URL]

    public init(accepted: Int, detailURLs: [URL]) {
        self.accepted = accepted
        self.detailURLs = detailURLs
    }
}

public struct LadderClient: Sendable {
    public var baseURL: URL
    public var session: URLSession
    public var bearerToken: String?

    public init(baseURL: URL, session: URLSession = .shared, bearerToken: String? = nil) {
        self.baseURL = baseURL
        self.session = session
        self.bearerToken = bearerToken
    }

    public static func validatedBaseURL(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else {
            throw LadderError.invalidURL(trimmed)
        }
        let isLocalhost = host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]"
        if scheme == "https" || (scheme == "http" && isLocalhost) {
            return url
        }
        throw LadderError.insecureURL(trimmed)
    }

    public func upload(_ entries: [LadderEntry]) async throws -> LadderUploadResult {
        guard let scheme = baseURL.scheme?.lowercased(), let host = baseURL.host?.lowercased() else {
            throw LadderError.invalidURL(baseURL.absoluteString)
        }
        let isLocalhost = host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]"
        guard scheme == "https" || (scheme == "http" && isLocalhost) else {
            throw LadderError.insecureURL(baseURL.absoluteString)
        }

        var req = URLRequest(url: baseURL.appending(path: "v1/ladder"))
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("plananalysis-app/\(PlanAnalysisVersion.current)", forHTTPHeaderField: "User-Agent")
        if let bearerToken, !bearerToken.isEmpty {
            req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        req.httpBody = try enc.encode(UploadBody(entries: entries))

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (resp as? HTTPURLResponse)?.statusCode ?? -1
            let body = String(data: data.prefix(512), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw LadderError.http(status, body?.isEmpty == true ? nil : body)
        }
        let decoded = try JSONDecoder().decode(UploadResponse.self, from: data)
        return LadderUploadResult(
            accepted: decoded.accepted,
            detailURLs: decoded.plans.compactMap { URL(string: $0.detailURL) }
        )
    }

    public enum LadderError: Error, LocalizedError, Equatable {
        case invalidURL(String)
        case insecureURL(String)
        case http(Int, String?)

        public var errorDescription: String? {
            switch self {
            case .invalidURL(let raw):
                return "Invalid ladder URL: \(raw)"
            case .insecureURL(let raw):
                return "Ladder URL must use https:// (except localhost): \(raw)"
            case .http(let code, let body):
                if let body, !body.isEmpty {
                    return "Ladder server returned HTTP \(code): \(body)"
                }
                return "Ladder server returned HTTP \(code)"
            }
        }
    }

    private struct UploadBody: Codable {
        var entries: [LadderEntry]
    }

    private struct UploadResponse: Codable {
        var accepted: Int
        var plans: [PlanRef]
    }

    private struct PlanRef: Codable {
        var planId: String
        var detailURL: String
    }
}
