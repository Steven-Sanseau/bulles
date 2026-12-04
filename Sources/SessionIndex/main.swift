import Foundation
import BullesCore

let arguments = Array(CommandLine.arguments.dropFirst())
func finish(_ code: Int32, _ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}
guard let command = arguments.first else { finish(2, "missing command") }
switch command {
case "--speech-cues":
    guard arguments.count == 2 else { finish(2, "missing session directory") }
    let path = URL(fileURLWithPath: arguments[1]).appendingPathComponent("session.json")
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    guard let data = try? Data(contentsOf: path), let session = try? decoder.decode(Session.self, from: data) else { exit(0) }
    for mark in session.annotations { print("\(mark.index)\t\(mark.speechStartMs ?? mark.timeMs)") }
    if let rest = session.restStartMs { print("rest\t\(rest)") }
case "--annotation-index":
    guard arguments.count >= 2 else { finish(2, "missing sessions directory") }
    struct Index: Decodable {
        struct Mark: Decodable { let timeMs: Int; let screenshot: String? }
        let annotations: [Mark]
    }
    let root = URL(fileURLWithPath: arguments[1])
    let folders = arguments.count > 2 ? Array(arguments.dropFirst(2)) : (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
    for name in folders where !name.contains("/") && !name.contains("\t") && !name.contains("\n") {
        let url = root.appendingPathComponent(name).appendingPathComponent("session.json")
        if let data = try? Data(contentsOf: url), let index = try? JSONDecoder().decode(Index.self, from: data) {
            let markers = index.annotations.map { mark -> String in
                let time = String(mark.timeMs)
                guard let file = mark.screenshot, file.range(of: #"^[0-9]+\.png$"#, options: .regularExpression) != nil else { return time }
                return time + ":" + file
            }
            print(name + "\t" + markers.joined(separator: ","))
        }
    }
default: finish(2, "unknown index command")
}
