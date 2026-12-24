import Foundation

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

package enum Gateway {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 80
        config.timeoutIntervalForResource = 140
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()
    private static func check(_ code: Int) throws {
        switch code {
        case 200...299: break
        case 401, 403: throw StudioError.message("AI Gateway rejected the key. Check Settings.")
        case 402: throw StudioError.message("There is no credit available on AI Gateway.")
        case 429: throw StudioError.message("The composer is busy. Try again in a moment.")
        default: throw StudioError.message("The composer is unavailable. Try again in a moment.")
        }
    }
    package static func send(_ body: Data, to path: String, headers: [String: String] = [:]) async throws -> Data {
        let apiKey = try Credentials.resolve()
        var request = URLRequest(url: URL(string: "https://ai-gateway.vercel.sh/v1/" + path)!)
        request.httpMethod = "POST"
        request.setValue("Bearer " + apiKey, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = body
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        try check((response as? HTTPURLResponse)?.statusCode ?? 0)
        guard data.count < 4_000_000 else { throw StudioError.message("Try a shorter arrangement.") }
        return data
    }
}
