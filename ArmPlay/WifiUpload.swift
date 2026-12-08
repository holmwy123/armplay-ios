import Foundation
import Network
import Darwin

/// A tiny web page served from the phone: open its address on a computer on the same Wi-Fi, pick game files or a whole folder, and they are copied
/// into ArmPlay. Files arrive as one stream straight to disk (a game can be bigger than the phone's free memory).
final class WifiUpload {
    static let port: UInt16 = 8080
    private var listener: NWListener?
    private(set) var received = 0
    private(set) var skipped = 0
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
        if method == "GET" {
            if let u = URLComponents(string: target), u.path == "/have" {          // the page asks first: is this file already on the phone?
                let name = (u.queryItems?.first(where: { $0.name == "name" })?.value ?? "").split(separator: "/").last.map(String.init) ?? ""
                let size = Int64(u.queryItems?.first(where: { $0.name == "size" })?.value ?? "") ?? -1
                let has = Library.hasCopy(name, size)
                if has { skipped += 1; DispatchQueue.main.async { self.onChange?() } }
                send(c, "200 OK", "text/plain", Data((has ? "yes" : "no").utf8)); return
            }
            send(c, "200 OK", "text/html; charset=utf-8", Data(WifiUpload.page.utf8)); return
        }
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
        <style>
        *{box-sizing:border-box}body{background:#0b0d12;color:#fff;font:16px -apple-system,Segoe UI,Roboto,sans-serif;margin:0;padding:32px 20px;display:flex;justify-content:center}
        main{width:100%;max-width:720px}h1{font-size:28px;margin:0 0 6px}.sub{color:#b3b8c4;margin:0 0 22px}
        #zone{display:flex;flex-direction:column;align-items:center;justify-content:center;gap:8px;height:220px;border:2px dashed #4a4f66;border-radius:22px;background:#151926;cursor:pointer;text-align:center;transition:.15s}
        #zone.over{border-color:#7c5cff;background:#1d2140}#zone b{font-size:20px}#zone span{color:#b3b8c4}
        .link{margin-top:12px;color:#c9beff;cursor:pointer;background:none;border:0;font:inherit;padding:0;text-decoration:underline}
        details{margin-top:16px;color:#b3b8c4}select{font:inherit;color:#fff;background:#232733;border:0;border-radius:10px;padding:8px 12px;margin-top:8px}
        #sum{margin:22px 0 8px;color:#c9beff}.row{padding:8px 0;border-bottom:1px solid #1f2430;font-size:14px;word-break:break-all}
        .bar{height:5px;background:#232733;border-radius:3px;margin-top:6px}.bar i{display:block;height:5px;background:#3ab7ff;border-radius:3px;width:0}
        .ok{color:#6fe39a}.skip{color:#b3b8c4}.bad{color:#ff6b6b}
        </style></head><body><main>
        <h1>Send games to ArmPlay</h1>
        <p class="sub">Drop files or folders here, or click the box to choose files. Keep ArmPlay open on the phone until it finishes.</p>
        <div id="zone"><b>Drop games here</b><span>or click to choose files (hold Ctrl or Shift to pick several)</span></div>
        <input id="files" type="file" multiple hidden><input id="dir" type="file" webkitdirectory hidden>
        <button class="link" onclick="document.getElementById('dir').click()">Choose a whole folder instead</button>
        <details><summary>Only for .iso files</summary>Several consoles use .iso. If your files aren&#39;t in folders named after the console, pick it here:<br>
        <select id="sys"><option value="">Pick by folder and file type</option>\(opts)</select></details>
        <div id="sum"></div><div id="log"></div>
        <script>
        const z=document.getElementById('zone'),log=document.getElementById('log'),sum=document.getElementById('sum');
        let sent=0,skipped=0,failed=0,total=0,queue=Promise.resolve();
        function upd(){sum.textContent=sent+' sent, '+skipped+' already on the phone (not copied), '+failed+' failed, of '+total}
        z.onclick=()=>document.getElementById('files').click();
        document.getElementById('files').onchange=e=>{add([...e.target.files].map(f=>({f,name:f.name})));e.target.value=''};
        document.getElementById('dir').onchange=e=>{add([...e.target.files].map(f=>({f,name:f.webkitRelativePath||f.name})));e.target.value=''};
        z.ondragover=e=>{e.preventDefault();z.classList.add('over')};z.ondragleave=()=>z.classList.remove('over');
        z.ondrop=async e=>{e.preventDefault();z.classList.remove('over');const out=[];const items=[...e.dataTransfer.items].map(i=>i.webkitGetAsEntry&&i.webkitGetAsEntry());
          async function walk(en){if(!en)return;if(en.isFile){await new Promise(r=>en.file(f=>{out.push({f,name:en.fullPath.replace(/^\\//,'')});r()}))}
            else{const rd=en.createReader();let all=[];while(true){const b=await new Promise(r=>rd.readEntries(r));if(!b.length)break;all=all.concat(b)}for(const c of all)await walk(c)}}
          for(const en of items)await walk(en);add(out)};
        function add(list){for(const it of list){total++;const row=document.createElement('div');row.className='row';row.innerHTML='<span></span><div class=bar><i></i></div>';row.firstChild.textContent=it.name;log.prepend(row);
          queue=queue.then(()=>one(it,row))}upd()}
        async function one(it,row){const sys=document.getElementById('sys').value;const bar=row.querySelector('i'),label=row.firstChild;
          try{const h=await fetch('/have?name='+encodeURIComponent(it.name)+'&size='+it.f.size);if((await h.text())==='yes'){skipped++;bar.style.width='100%';label.textContent=it.name+'  \\u2014 already on the phone, not copied';label.className='skip';upd();return}}catch(e){}
          await new Promise(res=>{const x=new XMLHttpRequest();x.open('PUT','/up?name='+encodeURIComponent(it.name)+'&sys='+encodeURIComponent(sys));
            x.upload.onprogress=e=>{bar.style.width=(100*e.loaded/e.total)+'%'};
            x.onload=()=>{if(x.status==200){sent++;bar.style.width='100%';label.textContent=it.name+'  \\u2713 sent';label.className='ok'}else{failed++;label.textContent=it.name+'  failed';label.className='bad'}upd();res()};
            x.onerror=()=>{failed++;label.textContent=it.name+'  failed';label.className='bad';upd();res()};x.send(it.f)})}
        </script></main></body></html>
        """
    }
}
