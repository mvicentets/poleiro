import AppKit
import Darwin

/// Um app (com todos os seus processos auxiliares somados) ou um processo solto.
struct ProcGroup: Identifiable, Equatable {
    let id: String
    let name: String
    let bundlePath: String?
    var cpu: Double      // % de um núcleo, como no Monitor de Atividade (pode passar de 100)
    var mem: UInt64      // bytes (pegada de memória)
    var count: Int

    /// Só apps comuns podem ser fechados daqui (não Dock, Finder e outros do sistema).
    var canQuit: Bool {
        guard let b = bundlePath else { return false }
        return !b.hasPrefix("/System/") && !b.hasPrefix("/Library/Apple/")
    }
}

/// Lê CPU e memória de cada processo. O macOS só deixa ler os do seu usuário;
/// os do sistema (root) ficam de fora, como acontece com apps sem privilégio.
final class ProcessSampler {
    private var lastTimes: [pid_t: UInt64] = [:]
    private var lastSample: UInt64 = 0
    private var names: [String: String] = [:]

    func sample() -> [ProcGroup] {
        let now = mach_absolute_time()
        var pids = [pid_t](repeating: 0, count: 8192)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        guard n > 0 else { return [] }

        let elapsed = lastSample > 0 ? now - lastSample : 0
        var groups: [String: ProcGroup] = [:]
        var times: [pid_t: UInt64] = [:]
        var pathBuf = [CChar](repeating: 0, count: 4096)

        for pid in pids.prefix(min(n, pids.count)) where pid > 0 {
            var info = rusage_info_v2()
            let r = withUnsafeMutablePointer(to: &info) { p in
                p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
                }
            }
            guard r == 0 else { continue }

            // Tempos e relógio na mesma unidade (mach), então a razão dá a fração de um núcleo.
            let t = info.ri_user_time + info.ri_system_time
            times[pid] = t
            var cpu = 0.0
            if elapsed > 0, let prev = lastTimes[pid], t >= prev {
                cpu = Double(t - prev) / Double(elapsed) * 100
            }

            let len = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
            var path = len > 0 ? String(cString: pathBuf) : ""
            if path.isEmpty {
                var nb = [CChar](repeating: 0, count: 256)
                proc_name(pid, &nb, 256)
                path = String(cString: nb)
            }
            let (key, name, bundle) = identify(path)
            var g = groups[key] ?? ProcGroup(id: key, name: name, bundlePath: bundle, cpu: 0, mem: 0, count: 0)
            g.cpu += cpu
            g.mem += info.ri_phys_footprint
            g.count += 1
            groups[key] = g
        }
        lastTimes = times
        lastSample = now
        return Self.mergeStrays(groups)
    }

    /// Processos que não dizem onde estão instalados (ex.: "Google Chrome Helper")
    /// entram no app de mesmo nome, em vez de aparecer duplicados.
    private static func mergeStrays(_ groups: [String: ProcGroup]) -> [ProcGroup] {
        var apps = groups.values.filter { $0.bundlePath != nil }
        var others: [ProcGroup] = []
        for g in groups.values where g.bundlePath == nil {
            if let i = apps.indices.first(where: { g.name == apps[$0].name || g.name.hasPrefix(apps[$0].name + " ") }) {
                apps[i].cpu += g.cpu
                apps[i].mem += g.mem
                apps[i].count += g.count
            } else {
                others.append(g)
            }
        }
        return apps + others
    }

    /// Junta os processos pelo app (.app mais externo do caminho).
    private func identify(_ path: String) -> (String, String, String?) {
        if let r = path.range(of: ".app/") ?? (path.hasSuffix(".app") ? path.range(of: ".app") : nil) {
            let bundle = String(path[..<r.lowerBound]) + ".app"
            if let n = names[bundle] { return (bundle, n, bundle) }
            var n = FileManager.default.displayName(atPath: bundle)
            if n.hasSuffix(".app") { n = String(n.dropLast(4)) }
            names[bundle] = n
            return (bundle, n, bundle)
        }
        let name = (path as NSString).lastPathComponent
        return ("exe:" + name, name.isEmpty ? "?" : name, nil)
    }
}

/// Tamanho de pastas, pelo mesmo cálculo do `du`.
enum FolderSizer {
    struct Folder: Identifiable, Equatable {
        var id: String { path }
        let path: String
        let name: String
        var size: Int64?
    }

    static func defaultFolders() -> [Folder] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let list: [(String, String)] = [
            ("\(home)/Downloads", "Downloads"),
            ("\(home)/Desktop", "Mesa"),
            ("\(home)/Documents", "Documentos"),
            ("\(home)/Pictures", "Imagens"),
            ("\(home)/Movies", "Filmes"),
            ("\(home)/Music", "Música"),
            ("/Applications", "Aplicativos"),
        ]
        return list.filter { FileManager.default.fileExists(atPath: $0.0) }
            .map { Folder(path: $0.0, name: $0.1, size: nil) }
    }

    static func size(of path: String) -> Int64? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        p.arguments = ["-skx", path]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let s = String(data: data, encoding: .utf8),
              let kb = Int64(s.split(separator: "\t").first?.trimmingCharacters(in: .whitespaces) ?? "") else {
            return nil
        }
        return kb * 1024
    }
}

enum AppIcons {
    private static var cache: [String: NSImage] = [:]
    static func icon(for group: ProcGroup) -> NSImage {
        if let b = group.bundlePath {
            if let i = cache[b] { return i }
            let i = NSWorkspace.shared.icon(forFile: b)
            cache[b] = i
            return i
        }
        return NSWorkspace.shared.icon(for: .unixExecutable)
    }
}
