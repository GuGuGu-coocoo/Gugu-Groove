import Foundation

let arguments = CommandLine.arguments
func argument(_ key: String) -> String? {
    guard let index = arguments.firstIndex(of: key), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}

if arguments.contains("--list") {
    let value: [String: Any] = ["devices": inputDevices().map { $0.json }]
    let data = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
    print(String(data: data, encoding: .utf8)!)
} else if let portString = argument("--client-port"), let port = UInt16(portString), port > 0,
          let token = argument("--token"), token.count >= 16 {
    do {
        let server = try AudioServerProcess(port: port, token: token,
            parent: Int32(argument("--parent-pid") ?? "0") ?? 0)
        server.run()
    } catch {
        fputs("\(error)\n", stderr); exit(1)
    }
} else {
    print("Gugu Groove audio engine\n  --list\n  --client-port PORT --token TOKEN --parent-pid PID")
}
