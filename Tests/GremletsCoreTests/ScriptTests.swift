import Foundation
import Testing

/// The shell scripts Claude Code runs on every event fail silently by design (they must never block Claude), so a
/// syntax slip (an apostrophe inside the quoted Python block) would quietly switch the Claude buddy off. Catch it here.
@Suite struct ScriptTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func run(_ tool: String, _ args: [String], stdin: String? = nil) throws -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe(), inp = Pipe()
        p.standardOutput = out; p.standardError = out; p.standardInput = inp
        try p.run()
        if let s = stdin { inp.fileHandleForWriting.write(Data(s.utf8)) }
        try? inp.fileHandleForWriting.close()
        p.waitUntilExit()
        return (p.terminationStatus, String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "")
    }

    @Test(arguments: ["gremlet", "gremlet-claude-hook", "gremlet-statusline", "install-claude-extras", "bundle.sh",
                      "gremlet-phone-gate", "install-phone-remote"])
    func shellScriptParses(_ name: String) throws {
        let path = Self.repo.appendingPathComponent("scripts/\(name)").path
        guard FileManager.default.fileExists(atPath: path) else { return }
        let (status, out) = try run("/bin/bash", ["-n", path])
        #expect(status == 0, "\(name): \(out)")
    }

    /// The hook's Python block must build a query (nothing on stdout; the request goes to a port nobody listens on).
    @Test func hookBuildsAQueryWithoutPrinting() throws {
        let path = Self.repo.appendingPathComponent("scripts/gremlet-claude-hook").path
        let (status, out) = try run("/usr/bin/env", ["GREMLETS_PORT=1", "/bin/bash", "-x", path],
                                    stdin: #"{"hook_event_name":"UserPromptSubmit","session_id":"t","cwd":"/x/Probe"}"#)
        #expect(status == 0)
        #expect(out.contains("query='event=start&session=t&project=Probe"), "\(out)")
    }

    @Test func mcpServerCompiles() throws {
        let path = Self.repo.appendingPathComponent("scripts/gremlets-mcp.py").path
        guard FileManager.default.fileExists(atPath: path) else { return }
        let (status, out) = try run("/usr/bin/python3", ["-c", "import ast,sys; ast.parse(open(sys.argv[1]).read())", path])
        #expect(status == 0, "\(out)")
    }

    /// A finished chat is held open so you can answer it from the phone. It must let go when something waits in line
    /// there, or that waits as long as you're away; and it must keep holding when nothing does.
    @Test(arguments: [true, false]) func theHoldLetsGoWhenSomethingWaits(_ queued: Bool) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let chat = dir.appendingPathComponent("chat.jsonl"), port = dir.appendingPathComponent("port"), server = dir.appendingPathComponent("desk.py")
        try #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Done."}]}}"#.appending("\n").write(to: chat, atomically: true, encoding: .utf8)
        // A pretend desk: it takes the ask, then "queues" a line once it's asked whether there's an answer, and gives up itself after a while.
        try """
        import http.server, json, sys, time
        chat, port, queued = sys.argv[1], sys.argv[2], sys.argv[3] == "true"
        class H(http.server.BaseHTTPRequestHandler):
            began = 0; wrote = False
            def log_message(self, *a): pass
            def do_POST(self):
                self.rfile.read(int(self.headers.get("Content-Length") or 0))
                if self.path == "/desk/ask": H.began = time.time(); out = {"id": "a", "wait": 60}
                else:
                    if queued and not H.wrote:
                        H.wrote = True; open(chat, "a").write(json.dumps({"type": "queue-operation", "operation": "enqueue", "content": "go"}) + chr(10))
                    out = {"state": "pass" if time.time() - H.began > 9 else "pending"}
                b = json.dumps(out).encode(); self.send_response(200); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
                if "timeout=1" in self.path: open(port + ".let-go", "w").write("1")
        s = http.server.HTTPServer(("127.0.0.1", 0), H); open(port + ".new", "w").write(str(s.server_address[1]))
        import os; os.rename(port + ".new", port); s.serve_forever()
        """.write(to: server, atomically: true, encoding: .utf8)
        let desk = Process(); desk.executableURL = URL(fileURLWithPath: "/usr/bin/python3"); desk.arguments = [server.path, chat.path, port.path, "\(queued)"]
        desk.standardError = FileHandle.nullDevice; try desk.run(); defer { desk.terminate() }
        for _ in 0..<600 where !FileManager.default.fileExists(atPath: port.path) { Thread.sleep(forTimeInterval: 0.1) }
        let n = try String(contentsOf: port, encoding: .utf8)
        let (status, out) = try run("/usr/bin/env", ["-u", "GREMLETS_QUIET", "GREMLETS_PORT=\(n)", "/bin/bash", Self.repo.appendingPathComponent("scripts/gremlet-phone-gate").path],
                                    stdin: #"{"hook_event_name":"Stop","session_id":"t","cwd":"/","last_assistant_message":"Done.","transcript_path":"\#(chat.path)"}"#)
        #expect(status == 0 && out.isEmpty, "\(out)")
        // It says goodbye itself only when it lets go before there's an answer.
        #expect(FileManager.default.fileExists(atPath: port.path + ".let-go") == queued)
    }
}
