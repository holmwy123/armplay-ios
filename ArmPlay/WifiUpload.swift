import Foundation
import Network
import Darwin

/// A tiny web page served from the phone: open its address on a computer on the same Wi-Fi, pick game files or a whole folder, and they are copied
/// into ArmPlay. Files arrive as one stream straight to disk (a game can be bigger than the phone's free memory).
final class WifiUpload {
    static let port: UInt16 = 8080
    private var listener: NWListener?
    private(set) var received = 0
    var onChange: (() -> Void)?

    /// the phone's address on the Wi-Fi, like 192.168.1.20
    static func address() -> String? {
        var ifa: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifa) == 0, let first = ifa else { return nil }
        defer { freeifaddrs(ifa) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            let i = cur.pointee
            if i.ifa_addr.pointee.sa_family == UInt8(AF_INET), String(cString: i.ifa_name) == "en0" {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                getnameinfo(i.ifa_addr, socklen_t(i.ifa_addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
                return String(cString: host)
            }
            p = i.ifa_next
        }
        return nil
    }

    func start() throws {
        let l = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: WifiUpload.port)!)
        l.newConnectionHandler = { [weak self] c in self?.handle(c) }
        l.start(queue: .global(qos: .userInitiated))
        listener = l
        try? FileManager.default.createDirectory(at: WifiUpload.tmp, withIntermediateDirectories: true)
    }
    func stop() { listener?.cancel(); listener = nil }

    private static var tmp: URL { Library.documents.appendingPathComponent(".uploading", isDirectory: true) }

    private func handle(_ c: NWConnection) {
        c.start(queue: .global(qos: .userInitiated))
        readHeader(c, Data())
    }
    private func readHeader(_ c: NWConnection, _ buf: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            guard let self = self else { return }
            var b = buf; if let d = data { b.append(d) }
            if let r = b.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: b[..<r.lowerBound], as: UTF8.self)
                self.route(c, head, Data(b[r.upperBound...]))
            } else if done || err != nil || b.count > 65536 { c.cancel() }
            else { self.readHeader(c, b) }
        }
    }
    private func send(_ c: NWConnection, _ status: String, _ type: String, _ body: Data) {
        let h = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        c.send(content: Data(h.utf8) + body, completion: .contentProcessed { _ in c.cancel() })
    }

    private func route(_ c: NWConnection, _ head: String, _ rest: Data) {
        let lines = head.components(separatedBy: "\r\n")
        let parts = (lines.first ?? "").split(separator: " ").map(String.init)
        guard parts.count >= 2 else { c.cancel(); return }
        let method = parts[0], target = parts[1]
        if method == "GET" { send(c, "200 OK", "text/html; charset=utf-8", Data(WifiUpload.page.utf8)); return }
        guard method == "PUT", let comps = URLComponents(string: target) else { send(c, "405 Method Not Allowed", "text/plain", Data("no".utf8)); return }
        var length = 0
        for l in lines.dropFirst() where l.lowercased().hasPrefix("content-length:") { length = Int(l.dropFirst(15).trimmingCharacters(in: .whitespaces)) ?? 0 }
        let name = comps.queryItems?.first(where: { $0.name == "name" })?.value ?? "file"
        let sys = comps.queryItems?.first(where: { $0.name == "sys" })?.value ?? ""
        let tmp = WifiUpload.tmp.appendingPathComponent(UUID().uuidString)
        FileManager.default.createFile(atPath: tmp.path, contents: nil)
        guard let fh = try? FileHandle(forWritingTo: tmp) else { send(c, "500 Error", "text/plain", Data("disk".utf8)); return }
        var got = 0
        func finish(_ ok: Bool) {
            try? fh.close()
            if ok, let dest = self.destination(name: name, sys: sys) {
                try? FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: dest)
                if (try? FileManager.default.moveItem(at: tmp, to: dest)) != nil {
                    self.received += 1; DispatchQueue.main.async { self.onChange?() }
                    self.send(c, "200 OK", "text/plain", Data("ok".utf8)); return
                }
            }
            try? FileManager.default.removeItem(at: tmp)
            self.send(c, "500 Error", "text/plain", Data("failed".utf8))
        }
        func pump() {
            if got >= length { finish(true); return }
            c.receive(minimumIncompleteLength: 1, maximumLength: min(1 << 20, length - got)) { data, _, done, err in
                if let d = data, !d.isEmpty { try? fh.write(contentsOf: d); got += d.count }
                if err != nil || (done && got < length) { finish(false); return }
                pump()
            }
        }
        if !rest.isEmpty { try? fh.write(contentsOf: rest); got += rest.count }
        pump()
    }

    /// where a received file goes: ROMs/<console>/ if the page named one, otherwise ROMs/Uploaded/ (ArmPlay then files it by its type)
    private func destination(name: String, sys: String) -> URL? {
        let clean = name.split(separator: "/").map(String.init).filter { $0 != ".." && $0 != "." && !$0.isEmpty }.map { $0.replacingOccurrences(of: "\0", with: "") }
        guard let last = clean.last else { return nil }
        if let s = Systems.all.first(where: { $0.title == sys }) {
            return Library.romsDir.appendingPathComponent(s.title, isDirectory: true).appendingPathComponent(last)
        }
        var u = Library.romsDir.appendingPathComponent("Uploaded", isDirectory: true)
        for c in clean { u.appendPathComponent(c) }
        return u
    }

    private static var page: String {
        let opts = Systems.all.map { "<option>\($0.title)</option>" }.joined()
        return """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>ArmPlay</title>
        <style>body{background:#0b0d12;color:#fff;font:16px -apple-system,Segoe UI,sans-serif;margin:0;padding:28px;max-width:640px}
        h1{font-size:26px}p{color:#b3b8c4}select,button,input{font:inherit;color:#fff;background:#232733;border:0;border-radius:10px;padding:10px 14px;margin:6px 6px 6px 0}
        button{background:#7c5cff;cursor:pointer}#log div{padding:5px 0;border-bottom:1px solid #1f2430;color:#c9beff}.bar{height:6px;background:#232733;border-radius:3px;margin-top:4px}.bar i{display:block;height:6px;background:#3ab7ff;border-radius:3px;width:0}</style></head>
        <body><h1>Send games to ArmPlay</h1>
        <p>Pick files, or a whole folder, and they are copied to the phone. Keep the ArmPlay screen open on the phone until it finishes.</p>
        <p>Console: <select id="sys"><option value="">Pick by file type</option>\(opts)</select><br><small>(Needed only for .iso files, which several consoles use.)</small></p>
        <p><input id="files" type="file" multiple> <button onclick="go('files')">Send files</button></p>
        <p><input id="dir" type="file" webkitdirectory> <button onclick="go('dir')">Send folder</button></p>
        <div id="log"></div>
        <script>
        async function go(id){const fs=[...document.getElementById(id).files];const sys=document.getElementById('sys').value;
        for(const f of fs){const row=document.createElement('div');row.innerHTML=f.name+'<div class=bar><i></i></div>';document.getElementById('log').prepend(row);
        const name=f.webkitRelativePath||f.name;
        await new Promise(res=>{const x=new XMLHttpRequest();x.open('PUT','/up?name='+encodeURIComponent(name)+'&sys='+encodeURIComponent(sys));
        x.upload.onprogress=e=>{row.querySelector('i').style.width=(100*e.loaded/e.total)+'%'};
        x.onload=()=>{row.querySelector('i').style.width='100%';row.firstChild.textContent=f.name+(x.status==200?'  \\u2713 sent':'  failed');res()};
        x.onerror=()=>{row.firstChild.textContent=f.name+'  failed';res()};x.send(f);});}}
        </script></body></html>
        """
    }
}
