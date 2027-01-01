import Foundation

@MainActor
final class Brain {
    enum Failure: LocalizedError {
        case notInstalled, didNotStart
        var errorDescription: String? {
            switch self {
            case .notInstalled: "Eevee's brain is missing. Download Eevee again, or run scripts/build.sh if you built it yourself."
            case .didNotStart: "Eevee's brain didn't start. The log is at ~/Library/Logs/Eevee.log."
            }
        }
    }

    var onEvent: (([String: Any]) -> Void)?
    var onExit: (() -> Void)?

    private var process: Process?
    private var input: Pipe?
    private var control: URLSessionWebSocketTask?
    private var port = 0
    private let token = UUID().uuidString + UUID().uuidString
    private let session = URLSession(configuration: .ephemeral)
    static let mostAtOnce = 16_777_216
    private static let patience = Duration.seconds(90)

    nonisolated static func note(_ line: String) {
        let file = open(logURL.path, O_WRONLY | O_APPEND | O_CLOEXEC)
        guard file >= 0 else { return }
        try? FileHandle(fileDescriptor: file, closeOnDealloc: true).write(contentsOf: Data("\(Date.now.formatted(.iso8601)) | app | \(line)\n".utf8))
    }

    static func surroundings(_ env: [String: String]) -> [String: String] {
        let kept = env.filter { ["HOME", "USER", "LOGNAME", "PATH", "TMPDIR", "LANG", "SHELL", "SSH_AUTH_SOCK", "__CF_USER_TEXT_ENCODING"].contains($0.key) || $0.key.hasPrefix("LC_") || env["EEVEE_DEMO"] == "1" && $0.key.hasPrefix("EEVEE_") }
        return kept.merging(["PYTHONDONTWRITEBYTECODE": "1", "PYTHONNOUSERSITE": "1", "MallocSpaceEfficient": "1", "EEVEE_FILMS": Bundle.main.executablePath ?? ""]) { $1 }
    }

    nonisolated static let logURL = FileManager.default.homeDirectoryForCurrentUser.appending(
        path: ProcessInfo.processInfo.environment["EEVEE_DEMO"] == "1" ? "Library/Logs/Eevee demo.log" : "Library/Logs/Eevee.log")

    func start(keys: [String: Any], spotify: String, mail: (address: String, password: String), learn: Bool, phones: String) async throws {
        stop()
        let env = ProcessInfo.processInfo.environment
        let dir = (UserDefaults.demo ? env["EEVEE_BRAIN"] : nil) ?? Bundle.main.object(forInfoDictionaryKey: "EeveeBrain") as? String ?? Bundle.main.resourceURL!.appending(path: "brain").path
        guard let python = [dir + "/python/bin/python3", dir + "/.venv/bin/python"].first(where: FileManager.default.isExecutableFile) else { throw Failure.notInstalled }

        let p = Process(), stdin = Pipe(), stdout = Pipe()
        p.executableURL = URL(filePath: python)
        p.arguments = env["EEVEE_DEMO"] == "1" ? ["tests/demo_brain.py"] : ["-m", "eevee_brain"]
        p.currentDirectoryURL = URL(filePath: dir)
        p.environment = Self.surroundings(env)
        p.standardInput = stdin
        p.standardOutput = stdout
        let earlier = Self.logURL.deletingPathExtension().appendingPathExtension("previous.log")
        try? FileManager.default.removeItem(at: earlier)
        try? FileManager.default.moveItem(at: Self.logURL, to: earlier)
        FileManager.default.createFile(atPath: Self.logURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        let log = open(Self.logURL.path, O_WRONLY | O_APPEND | O_CLOEXEC)
        if log >= 0 { p.standardError = FileHandle(fileDescriptor: log, closeOnDealloc: true) }
        p.terminationHandler = { [weak self] ended in
            Task { @MainActor in
                guard let self, self.process === ended else { return }
                self.process = nil
                self.onExit?()
            }
        }
        try p.run()
        process = p
        input = stdin

        var config: [String: Any] = ["token": token, "spotify_token": spotify, "learn": learn,
                                     "mail_address": mail.address, "mail_password": mail.password, "phones": phones, "mac_name": Host.current().localizedName ?? "Mac"]
        config.merge(keys) { $1 }
        if env["EEVEE_DEMO"] == "1" {
            config["deepgram_ws"] = "ws://127.0.0.1:8791"
            config["deepgram_http"] = "http://127.0.0.1:8791"
            config["anthropic_url"] = "http://127.0.0.1:8791"
            config["spotify_api"] = "http://127.0.0.1:8791"
            config["spotify_accounts"] = "http://127.0.0.1:8791"
            let scratch = env["EEVEE_DEMO_DIR"] ?? NSTemporaryDirectory() + "eevee-demo"
            config["data_dir"] = scratch + "/data"
            config["folder"] = scratch + "/Eevee"
        }
        var line = try JSONSerialization.data(withJSONObject: config)
        line.append(0x0A)
        try stdin.fileHandleForWriting.write(contentsOf: line)

        let reader = stdout.fileHandleForReading
        let late = Task { try await Task.sleep(for: Self.patience); p.terminate() }
        let hello = await Task.detached { reader.availableData }.value
        late.cancel()
        guard let json = try? JSONSerialization.jsonObject(with: hello) as? [String: Any],
              let port = json["port"] as? Int, process === p else { throw Failure.didNotStart }
        self.port = port

        let socket = session.webSocketTask(with: request("control"))
        socket.maximumMessageSize = Self.mostAtOnce
        socket.resume()
        control = socket
        receive(on: socket)
    }

    func stop() {
        let old = process
        process = nil
        control?.cancel(with: .goingAway, reason: nil)
        control = nil
        try? input?.fileHandleForWriting.close()
        input = nil
        old?.terminate()
    }

    func send(_ type: String, _ data: [String: Any] = [:]) {
        guard let control, let body = try? JSONSerialization.data(withJSONObject: data.merging(["type": type]) { $1 })
        else { return }
        control.send(.string(String(decoding: body, as: UTF8.self))) { _ in }
    }

    func openVoice(unsure: Bool = false, called: Bool = false, written: Bool = false, talk: String = "") -> URLSessionWebSocketTask {
        var r = request("voice")
        if !talk.isEmpty { r.setValue(talk, forHTTPHeaderField: "X-Eevee-Talk") }
        if written { r.setValue("written", forHTTPHeaderField: "X-Eevee-Mode") }
        if unsure || called { r.setValue(unsure ? "maybe" : "yes", forHTTPHeaderField: "X-Eevee-Woke") }
        let socket = session.webSocketTask(with: r)
        socket.maximumMessageSize = Self.mostAtOnce
        socket.resume()
        return socket
    }

    private func request(_ path: String) -> URLRequest {
        var r = URLRequest(url: URL(string: "ws://127.0.0.1:\(port)/\(path)")!)
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return r
    }

    private func receive(on socket: URLSessionWebSocketTask) {
        Task { [weak self] in
            while let message = try? await socket.receive() {
                guard let self, self.control === socket else { return }
                if case .string(let s) = message,
                   let event = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] {
                    self.onEvent?(event)
                }
            }
            guard let self, self.control === socket, self.process != nil else { return }
            Self.note("the line to the brain broke, so it starts again")
            self.stop()
            self.onExit?()
        }
    }
}
