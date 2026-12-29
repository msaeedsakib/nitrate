import Foundation

public struct Request: Sendable {
    public var method: String
    public var path: String
    public var query: [String: String]
    /// By their names in lower case. The values of one that is there more than once are joined with commas.
    public var headers: [String: String]
    public var body: Data

    public init(
        method: String, path: String, query: [String: String] = [:], headers: [String: String] = [:], body: Data = Data()
    ) {
        self.method = method
        self.path = path
        self.query = query
        self.headers = headers
        self.body = body
    }
}

public struct Response: Sendable {
    public enum Body: Sendable {
        case whole(Data)
        case parts(AsyncThrowingStream<Data, any Error>)
    }

    public var status: Int
    public var headers: [String: String]
    public var body: Body

    public init(status: Int, headers: [String: String] = [:], body: Body = .whole(Data())) {
        self.status = status
        self.headers = headers
        self.body = body
    }
}
