import Foundation
import StandIn

guard let port = CommandLine.arguments.dropFirst().first.flatMap({ UInt16($0) }) else {
    print("Usage: swift run standin <port>")
    exit(1)
}
let standIn = StandIn()
print("Listening on \(try await standIn.start(port: port))")
while true { try await Task.sleep(for: .seconds(3600)) }
