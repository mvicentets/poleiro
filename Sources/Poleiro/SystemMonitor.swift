import AppKit
import Darwin
import Foundation
import IOKit.ps
import SwiftUI

/// Atividade do Mac: processador, memória, armazenamento e bateria.
/// Só mede enquanto a aba Sistema está aberta.
@MainActor
final class SystemMonitor: ObservableObject {
    @Published private(set) var cpu: Double = 0            // 0…1
    @Published private(set) var memUsed: UInt64 = 0
    let memTotal = ProcessInfo.processInfo.physicalMemory
    @Published private(set) var diskFree: Int64 = 0
    @Published private(set) var diskTotal: Int64 = 0
    @Published private(set) var battery: Battery?
    @Published private(set) var uptime: TimeInterval = 0

    struct Battery: Equatable {
        var level: Double      // 0…1
        var charging: Bool
        var pluggedIn: Bool
    }

    enum Detail { case cpu, memory, disk }
    /// Qual detalhe está aberto (nil = os cartões).
    @Published var detail: Detail? {
        didSet { if detail != oldValue { detailChanged() } }
    }
    @Published private(set) var processes: [ProcGroup] = []
    @Published private(set) var folders: [FolderSizer.Folder] = []

    private var timer: Timer?
    private var lastTicks: (busy: UInt64, total: UInt64)?
    private let sampler = ProcessSampler()
    private let workQueue = DispatchQueue(label: "poleiro.processos")
    private var foldersLoadedAt: Date?

    static func bytes(_ n: Int64, disk: Bool = false) -> String {
        // Disco na conta do Finder (1 GB = 1000 MB); memória como no Monitor de Atividade.
        ByteCountFormatter.string(fromByteCount: n, countStyle: disk ? .file : .memory)
    }

    static func openSettings(_ url: String) {
        if let u = URL(string: url) { NSWorkspace.shared.open(u) }
    }

    /// Fecha o app (como ⌘Q: ele pode pedir para salvar).
    func quit(_ g: ProcGroup) {
        guard g.canQuit, let path = g.bundlePath else { return }
        for app in NSWorkspace.shared.runningApplications where app.bundleURL?.path == path {
            app.terminate()
        }
        processes.removeAll { $0.id == g.id }
    }

    private func detailChanged() {
        guard !demoMode else { return }
        switch detail {
        case .cpu, .memory:
            sampleProcesses()
            // A 1ª leitura não tem CPU (precisa de duas); faz a 2ª logo.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.sampleProcesses() }
        case .disk:
            loadFolders()
        case nil:
            break
        }
    }

    private func sampleProcesses() {
        guard detail == .cpu || detail == .memory else { return }
        let sampler = self.sampler
        workQueue.async {
            let result = sampler.sample()
            Task { @MainActor [weak self] in self?.processes = result }
        }
    }

    private func loadFolders() {
        if let t = foldersLoadedAt, Date().timeIntervalSince(t) < 300, !folders.isEmpty { return }
        foldersLoadedAt = Date()
        folders = FolderSizer.defaultFolders()
        for f in folders {
            DispatchQueue.global(qos: .utility).async {
                let size = FolderSizer.size(of: f.path) ?? 0
                Task { @MainActor [weak self] in
                    guard let self, let i = self.folders.firstIndex(where: { $0.path == f.path }) else { return }
                    self.folders[i].size = size
                    self.folders.sort { ($0.size ?? -1) > ($1.size ?? -1) }
                }
            }
        }
    }

    private var demoMode = false

    func setDemo(cpu: Double, memUsed: UInt64, diskFree: Int64, diskTotal: Int64,
                 battery: Battery?, processes: [ProcGroup]) {
        demoMode = true
        self.cpu = cpu; self.memUsed = memUsed; self.diskFree = diskFree; self.diskTotal = diskTotal
        self.battery = battery; self.processes = processes
    }

    func start() {
        guard !demoMode else { return }
        guard timer == nil else { return }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        lastTicks = nil
        detail = nil
    }

    private func sample() {
        sampleCPU()
        sampleMemory()
        sampleDisk()
        sampleBattery()
        uptime = ProcessInfo.processInfo.systemUptime
        sampleProcesses()
    }

    private func sampleCPU() {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard r == KERN_SUCCESS else { return }
        let user = UInt64(info.cpu_ticks.0), sys = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        let busy = user + sys + nice
        let total = busy + idle
        if let last = lastTicks, total > last.total {
            cpu = Double(busy - last.busy) / Double(total - last.total)
        }
        lastTicks = (busy, total)
    }

    /// Mesmo cálculo de "Memória Usada" do Monitor de Atividade:
    /// memória de apps + memória residente (wired) + comprimida.
    private func sampleMemory() {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard r == KERN_SUCCESS else { return }
        let page = UInt64(vm_kernel_page_size)
        let app = UInt64(stats.internal_page_count) &- UInt64(stats.purgeable_count)
        memUsed = (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
    }

    private func sampleDisk() {
        let url = URL(fileURLWithPath: "/")
        guard let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey,
                                                        .volumeTotalCapacityKey]) else { return }
        diskFree = v.volumeAvailableCapacityForImportantUsage ?? 0
        diskTotal = Int64(v.volumeTotalCapacity ?? 0)
    }

    private func sampleBattery() {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            battery = nil
            return
        }
        for src in list {
            guard let d = IOPSGetPowerSourceDescription(blob, src)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let cur = d[kIOPSCurrentCapacityKey] as? Int,
                  let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            battery = Battery(level: Double(cur) / Double(max),
                              charging: d[kIOPSIsChargingKey] as? Bool ?? false,
                              pluggedIn: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
            return
        }
        battery = nil
    }
}

// MARK: - Aba

struct SystemTab: View {
    @ObservedObject var monitor: SystemMonitor

    var body: some View {
        Group {
            switch monitor.detail {
            case .cpu: ProcessListView(monitor: monitor, kind: .cpu)
            case .memory: ProcessListView(monitor: monitor, kind: .memory)
            case .disk: DiskDetailView(monitor: monitor)
            case nil: cards
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop() }
    }

    private var cards: some View {
        HStack(spacing: 10) {
            StatCard(title: "Processador", icon: "cpu",
                     value: monitor.cpu, big: percent(monitor.cpu),
                     detail: "em uso", tappable: true) { monitor.detail = .cpu }
            StatCard(title: "Memória", icon: "memorychip",
                     value: ratio(Double(monitor.memUsed), Double(monitor.memTotal)),
                     big: SystemMonitor.bytes(Int64(monitor.memUsed)),
                     detail: "de \(SystemMonitor.bytes(Int64(monitor.memTotal)))",
                     tappable: true) { monitor.detail = .memory }
            StatCard(title: "Armazenamento", icon: "internaldrive",
                     value: ratio(Double(monitor.diskTotal - monitor.diskFree), Double(monitor.diskTotal)),
                     big: SystemMonitor.bytes(monitor.diskFree, disk: true),
                     detail: "livres de \(SystemMonitor.bytes(monitor.diskTotal, disk: true))",
                     tappable: true) { monitor.detail = .disk }
            if let b = monitor.battery {
                StatCard(title: "Bateria", icon: b.charging ? "battery.100.bolt" : "battery.75",
                         value: b.level, big: percent(b.level),
                         detail: b.charging ? "carregando" : (b.pluggedIn ? "na tomada" : "na bateria"),
                         good: true, tappable: true) {
                    SystemMonitor.openSettings("x-apple.systempreferences:com.apple.Battery-Settings.extension")
                }
            } else {
                StatCard(title: "Ligado há", icon: "clock",
                         value: nil, big: duration(monitor.uptime), detail: "desde o último reinício")
            }
        }
    }

    private func ratio(_ a: Double, _ b: Double) -> Double { b > 0 ? min(max(a / b, 0), 1) : 0 }
    private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
    private func duration(_ t: TimeInterval) -> String {
        let h = Int(t) / 3600, d = h / 24
        return d > 0 ? "\(d) d \(h % 24) h" : "\(h) h \((Int(t) % 3600) / 60) min"
    }
}

/// Cabeçalho das telas de detalhe: voltar, título e um resumo à direita.
struct DetailHeader: View {
    let title: String
    let trailing: String
    let back: () -> Void
    var body: some View {
        HStack {
            Button(action: back) {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left")
                    Text("Sistema")
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer()
            Text(title).font(.system(size: 12, weight: .semibold))
            Spacer()
            Text(trailing).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                .frame(minWidth: 60, alignment: .trailing)
        }
    }
}

struct ProcessListView: View {
    enum Kind { case cpu, memory }
    @ObservedObject var monitor: SystemMonitor
    let kind: Kind

    private var rows: [ProcGroup] {
        let sorted = monitor.processes.sorted {
            kind == .cpu ? ($0.cpu, $0.mem) > ($1.cpu, $1.mem) : $0.mem > $1.mem
        }
        return Array(sorted.prefix(20))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            DetailHeader(title: kind == .cpu ? "Usando o processador" : "Usando a memória",
                         trailing: kind == .cpu
                            ? "\(Int((monitor.cpu * 100).rounded()))% no total"
                            : SystemMonitor.bytes(Int64(monitor.memUsed))) {
                monitor.detail = nil
            }
            if monitor.processes.isEmpty {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(rows) { g in row(g) }
                    }
                }
            }
        }
    }

    private func row(_ g: ProcGroup) -> some View {
        let maxValue = kind == .cpu ? max(rows.first?.cpu ?? 1, 1) : Double(max(rows.first?.mem ?? 1, 1))
        let value = kind == .cpu ? g.cpu : Double(g.mem)
        return HStack(spacing: 8) {
            Image(nsImage: AppIcons.icon(for: g)).resizable().frame(width: 18, height: 18)
            Text(g.name).font(.system(size: 12)).lineLimit(1)
            if g.count > 1 {
                Text("\(g.count) processos").font(.system(size: 10)).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 8)
            Capsule().fill(Color.white.opacity(0.12))
                .frame(width: 60, height: 4)
                .overlay(alignment: .leading) {
                    Capsule().fill(Color.accentColor).frame(width: 60 * min(value / maxValue, 1), height: 4)
                }
            Text(kind == .cpu ? String(format: "%.1f%%", g.cpu) : SystemMonitor.bytes(Int64(g.mem)))
                .font(.system(size: 11, weight: .medium)).monospacedDigit()
                .frame(width: 64, alignment: .trailing)
            if g.canQuit {
                Button { monitor.quit(g) } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Fechar \(g.name)")
            } else {
                Color.clear.frame(width: 13, height: 13)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.05)))
    }
}

struct DiskDetailView: View {
    @ObservedObject var monitor: SystemMonitor

    var body: some View {
        let largest = monitor.folders.compactMap(\.size).max() ?? 1
        VStack(alignment: .leading, spacing: 8) {
            DetailHeader(title: "Suas pastas",
                         trailing: "\(SystemMonitor.bytes(monitor.diskFree, disk: true)) livres") {
                monitor.detail = nil
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(monitor.folders) { f in
                        Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f.path)]) } label: {
                            HStack(spacing: 8) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: f.path)).resizable().frame(width: 18, height: 18)
                                Text(f.name).font(.system(size: 12))
                                Spacer()
                                if let s = f.size {
                                    Capsule().fill(Color.white.opacity(0.12)).frame(width: 90, height: 4)
                                        .overlay(alignment: .leading) {
                                            Capsule().fill(Color.accentColor)
                                                .frame(width: 90 * Double(s) / Double(max(largest, 1)), height: 4)
                                        }
                                    Text(SystemMonitor.bytes(s, disk: true))
                                        .font(.system(size: 11, weight: .medium)).monospacedDigit()
                                        .frame(width: 64, alignment: .trailing)
                                } else {
                                    ProgressView().controlSize(.mini)
                                }
                            }
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.05)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Mostrar no Finder")
                    }
                    Button("Gerenciar armazenamento…") {
                        SystemMonitor.openSettings("x-apple.systempreferences:com.apple.settings.Storage")
                    }
                    .controlSize(.small)
                    .padding(.top, 6)
                }
            }
        }
    }
}

/// Cartão com anel de uso, como os widgets do macOS.
struct StatCard: View {
    let title: String
    let icon: String
    let value: Double?
    let big: String
    let detail: String
    var good = false   // na bateria, cheio é bom
    var tappable = false
    var action: () -> Void = {}
    @StateObject private var hover = HoverState()

    private var color: Color {
        guard let v = value else { return .accentColor }
        if good { return v < 0.2 ? .red : v < 0.4 ? .orange : .green }
        return v > 0.85 ? .red : v > 0.65 ? .orange : .green
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: icon)
                    Text(title).lineLimit(1)
                    if tappable {
                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                            .opacity(hover.on ? 1 : 0.4)
                    }
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

                ZStack {
                    Circle().stroke(Color.white.opacity(0.1), lineWidth: 6)
                    if let v = value {
                        Circle().trim(from: 0, to: v)
                            .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.easeOut(duration: 0.5), value: v)
                    }
                    Text(big)
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                }
                .frame(width: 74, height: 74)

                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(tappable && hover.on ? 0.12 : 0.07))
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!tappable)
        .onHover { hover.on = $0 }
    }
}
