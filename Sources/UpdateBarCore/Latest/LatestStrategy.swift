import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public protocol HTTPClient: Sendable {
    func get(
        url: URL,
        headers: [String: String],
        requireHTTPSFinalURL: Bool
    ) throws -> Data
    func post(url: URL, headers: [String: String], body: Data) throws -> Data
}

public struct URLSessionHTTPClient: HTTPClient {
    private let configuration: URLSessionConfiguration

    public init() {
        configuration = .ephemeral
        configuration.urlCache = nil
    }

    init(configuration: URLSessionConfiguration) {
        self.configuration = configuration
    }

    public func get(
        url: URL,
        headers: [String: String],
        requireHTTPSFinalURL: Bool = false
    ) throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        return try send(
            request: request,
            headers: headers,
            requireHTTPSFinalURL: requireHTTPSFinalURL
        )
    }

    public func post(url: URL, headers: [String: String], body: Data) throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        return try send(request: request, headers: headers, requireHTTPSFinalURL: false)
    }

    private func send(
        request initialRequest: URLRequest,
        headers: [String: String],
        requireHTTPSFinalURL: Bool
    ) throws -> Data {
        var request = initialRequest
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        guard let url = request.url,
            HTTPVersionResponse.allows(url, requireHTTPS: requireHTTPSFinalURL)
        else {
            throw LatestError.invalidSource("unsupported source URL scheme")
        }
        let credentialOrigin = request.value(forHTTPHeaderField: "Authorization") == nil ? nil : url
        let response = HTTPVersionResponse(
            requireHTTPS: requireHTTPSFinalURL, credentialOrigin: credentialOrigin)
        let session = URLSession(
            configuration: configuration, delegate: response, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        session.dataTask(with: request).resume()
        return try response.wait()
    }
}

// One serial delegate queue per request owns the accumulated bytes. wait() only
// reads them after didComplete signals; a timeout cancels without reading them.
private final class HTTPVersionResponse: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let completed = DispatchSemaphore(value: 0)
    private let requireHTTPS: Bool
    private let credentialOrigin: URL?
    private var data = Data()
    private var failure: Error?
    private var acceptedResponse = false

    init(requireHTTPS: Bool, credentialOrigin: URL?) {
        self.requireHTTPS = requireHTTPS
        self.credentialOrigin = credentialOrigin
    }

    static func allows(_ url: URL, requireHTTPS: Bool) -> Bool {
        let scheme = url.scheme?.lowercased()
        return scheme == "https" || (!requireHTTPS && scheme == "http")
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let url = request.url, Self.allows(url, requireHTTPS: requireHTTPS) else {
            failure = LatestError.invalidSource("redirect to a disallowed URL scheme")
            completionHandler(nil)
            return
        }
        if let origin = credentialOrigin,
            url.scheme?.lowercased() != origin.scheme?.lowercased()
                || url.host?.lowercased() != origin.host?.lowercased()
                || url.port != origin.port
        {
            failure = LatestError.invalidSource("authenticated redirect changed origin")
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        if failure == nil {
            if let http = response as? HTTPURLResponse, let url = http.url {
                if !Self.allows(url, requireHTTPS: requireHTTPS) {
                    failure = LatestError.invalidSource("redirect to a disallowed URL scheme")
                } else if !(200...299).contains(http.statusCode) {
                    failure = LatestError.httpStatus(http.statusCode)
                } else if response.expectedContentLength > VersionInput.maximumBytes {
                    failure = VersionInput.LimitError.tooLarge
                }
            } else {
                failure = LatestError.invalidSource("non-http response")
            }
        }
        acceptedResponse = failure == nil
        if !acceptedResponse { dataTask.cancel() }
        completionHandler(acceptedResponse ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        guard acceptedResponse, failure == nil else { return }
        guard chunk.count <= VersionInput.maximumBytes - data.count else {
            failure = VersionInput.LimitError.tooLarge
            dataTask.cancel()
            return
        }
        data.append(chunk)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?)
    {
        failure = failure ?? error
        completed.signal()
    }

    func wait() throws -> Data {
        guard completed.wait(timeout: .now() + 60) == .success else { throw URLError(.timedOut) }
        if let failure { throw failure }
        guard acceptedResponse else { throw LatestError.invalidSource("missing HTTP response") }
        return data
    }
}

public struct LatestContext {
    public var httpClient: HTTPClient
    public var commandRunner: CommandRunning
    public var githubToken: String?
    public var requireHTTPSSource: Bool

    public init(
        httpClient: HTTPClient,
        commandRunner: CommandRunning,
        githubToken: String? = nil,
        requireHTTPSSource: Bool = true
    ) {
        self.httpClient = httpClient
        self.commandRunner = commandRunner
        self.githubToken = githubToken
        self.requireHTTPSSource = requireHTTPSSource
    }
}

public protocol LatestStrategy {
    func latest(for recipe: Recipe, context: LatestContext) throws -> String
}

public enum LatestError: Error, CustomStringConvertible, Equatable {
    case invalidSource(String)
    case httpStatus(Int)
    case missingField(String)
    case commandFailed(String)
    case parseFailed(String)

    public var description: String {
        switch self {
        case .invalidSource(let message): SecretRedactor.redact(message)
        case .httpStatus(let statusCode): "http status \(statusCode)"
        case .missingField(let message): SecretRedactor.redact(message)
        case .commandFailed(let message): SecretRedactor.redact(message)
        case .parseFailed(let message): SecretRedactor.redact(message)
        }
    }
}
