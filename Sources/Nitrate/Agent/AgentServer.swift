import Foundation
import ImageIO
import LocalHTTP
import MCP
import UniformTypeIdentifiers

/// The MCP server that agents on this Mac connect to. It works as long as the app is open, with or without the window.
@MainActor @Observable
final class AgentServer {
    enum State: Equatable {
        case listening
        /// Agents cannot connect, and why.
        case failed(String)
    }

    private(set) var state = State.listening
    let instructions = """
        Nitrate is a Mac app that makes videos out of web pages. These tools work with the videos in the app. Read the guidance \
        with get_guidance before you make or change a video. list_channels and list_styles show what the user has set up.
        """
    var address: String { "http://127.0.0.1:\(port)/mcp" }

    private let port: UInt16
    private let reportsEvery: Duration
    // Hosts and origins are checked in `answer`, since the SDK refuses a foreign host with 421.
    private let transport = StatelessHTTPServerTransport(
        validators: [AcceptHeaderValidator(mode: .requiresJSON), ContentTypeValidator(), ProtocolVersionValidator()])
    @ObservationIgnored private var server: Server?
    @ObservationIgnored private var listener: HTTPListener?

    init(port: UInt16, reportsEvery: Duration = .seconds(5)) {
        self.port = port
        self.reportsEvery = reportsEvery
    }

    /// Offers the tools and takes requests from now on.
    func start(_ tools: [AgentTool]) async {
        do {
            try await offer(tools)
            let listener = HTTPListener(port: port) { [weak self] in await self?.answer($0) ?? Response(status: 503) }
            self.listener = listener
            _ = try await listener.start()
        } catch let error as POSIXError where error.code == .EADDRINUSE {
            state = .failed("Another app is using port \(port). Quit that app, then open Nitrate again.")
        } catch {
            state = .failed("Nitrate couldn’t start accepting connections. \(error.localizedDescription)")
        }
    }

    /// Makes `answer` work with these tools.
    func offer(_ tools: [AgentTool]) async throws {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let server = Server(
            name: "nitrate", version: version, instructions: instructions, capabilities: .init(tools: .init(listChanged: false)))
        for tool in tools {
            await server.addTool(Tool(name: tool.name, description: tool.description, inputSchema: tool.input)) {
                [reportsEvery] arguments, context in
                await Self.call(tool, Arguments(values: arguments), context, reportsEvery: reportsEvery)
            }
        }
        try await server.start(transport: transport)
        self.server = server
    }

    nonisolated func answer(_ request: LocalHTTP.Request) async -> LocalHTTP.Response {
        let hosts = ["127.0.0.1:\(port)", "localhost:\(port)"]
        guard let host = request.headers["host"], hosts.contains(host.lowercased()) else { return Response(status: 403) }
        if let origin = request.headers["origin"], !hosts.contains(where: { origin == "http://\($0)" }) {
            return Response(status: 403)
        }
        guard request.path == "/mcp" else { return Response(status: 404) }
        let response = await transport.handleRequest(
            HTTPRequest(method: request.method, headers: request.headers, body: request.body, path: request.path))
        let body: LocalHTTP.Response.Body =
            switch response.body {
            case .empty: .whole(Data())
            case .data(let data): .whole(data)
            case .stream(let events): .parts(events)
            }
        return Response(status: response.statusCode, headers: response.headers, body: body)
    }

    /// Runs a tool. While it does, macOS does not slow the app down, and the agent hears regularly how far it is.
    private nonisolated static func call(
        _ tool: AgentTool, _ arguments: Arguments, _ context: Server.HandlerContext, reportsEvery interval: Duration
    ) async -> CallTool.Result {
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: tool.name)
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let progress = ToolProgress()
        let reports = Task {
            var done = 0.0
            while true {
                try await Task.sleep(for: interval)
                let last = progress.last
                // MCP wants every report to be higher than the one before.
                done = max(last.done, done + 0.000001)
                try await context.reportProgress(done, total: 1, message: last.message)
            }
        }
        defer { reports.cancel() }
        do {
            return try await tool.run(arguments, progress).result
        } catch {
            return .error(error.localizedDescription)
        }
    }
}

extension ToolAnswer {
    fileprivate var result: CallTool.Result {
        get throws {
            switch self {
            case .text(let text):
                return .text(text)
            case .json(let value):
                return .text(String(decoding: try JSONEncoder.forAgents.encode(value), as: UTF8.self))
            case .picture(let picture, let text):
                let png = NSMutableData()
                guard let file = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                CGImageDestinationAddImage(file, picture, nil)
                guard CGImageDestinationFinalize(file) else { throw CocoaError(.fileWriteUnknown) }
                return CallTool.Result(content: [.image(png as Data, mimeType: "image/png"), .text(text)])
            }
        }
    }
}
