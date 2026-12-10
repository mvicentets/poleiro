import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Apps favoritos para abrir com um clique.
@MainActor
final class Launcher: ObservableObject {
    @Published private(set) var apps: [String]   // caminhos dos .app

    private static let starters = [
        "com.apple.Safari", "com.google.Chrome", "com.apple.mail", "com.spotify.client",
        "net.whatsapp.WhatsApp", "com.apple.Notes", "com.apple.finder", "com.apple.systempreferences",
    ]

    init() {
        if let saved = Store.load([String].self, "atalhos.json") {
            apps = saved.filter { FileManager.default.fileExists(atPath: $0) }
        } else {
            apps = Self.starters.compactMap {
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path
            }
        }
    }

    func add(_ urls: [URL]) {
        for u in urls where u.pathExtension == "app" {
            let p = u.standardizedFileURL.path
            if !apps.contains(p) { apps.append(p) }
        }
        save()
    }

    func remove(_ path: String) {
        apps.removeAll { $0 == path }
        save()
    }

    func move(_ path: String, by offset: Int) {
        guard let i = apps.firstIndex(of: path) else { return }
        let j = min(max(i + offset, 0), apps.count - 1)
        apps.swapAt(i, j)
        save()
    }

    func open(_ path: String) {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
    }

    func pickApps() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.message = "Escolha apps para os atalhos"
        panel.prompt = "Adicionar"
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK { add(panel.urls) }
    }

    static func name(_ path: String) -> String {
        var n = FileManager.default.displayName(atPath: path)
        if n.hasSuffix(".app") { n = String(n.dropLast(4)) }
        return n
    }

    private func save() { Store.save(apps, "atalhos.json") }
}

/// IAs: abre o app se estiver instalado; senão, o site.
struct AIService: Identifiable {
    let name: String
    let url: String
    let bundleID: String?
    let color: Color
    var id: String { name }

    static let all: [AIService] = [
        AIService(name: "Claude", url: "https://claude.ai/new", bundleID: "com.anthropic.claudefordesktop",
                  color: Color(red: 0.85, green: 0.47, blue: 0.34)),
        AIService(name: "ChatGPT", url: "https://chatgpt.com", bundleID: "com.openai.chat",
                  color: Color(red: 0.3, green: 0.75, blue: 0.6)),
        AIService(name: "Gemini", url: "https://gemini.google.com/app", bundleID: nil,
                  color: Color(red: 0.4, green: 0.55, blue: 1.0)),
        AIService(name: "Perplexity", url: "https://www.perplexity.ai", bundleID: "ai.perplexity.mac",
                  color: Color(red: 0.3, green: 0.7, blue: 0.75)),
        AIService(name: "Copilot", url: "https://copilot.microsoft.com", bundleID: nil,
                  color: Color(red: 0.55, green: 0.45, blue: 0.95)),
        AIService(name: "DeepSeek", url: "https://chat.deepseek.com", bundleID: nil,
                  color: Color(red: 0.3, green: 0.45, blue: 0.95)),
    ]

    var installedApp: URL? {
        bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
    }

    func open() {
        if let app = installedApp {
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
        } else if let u = URL(string: url) {
            NSWorkspace.shared.open(u)
        }
    }
}

// MARK: - Aba

struct LauncherTab: View {
    @ObservedObject var launcher: Launcher

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(title: "Apps", icon: "square.grid.2x2")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(launcher.apps, id: \.self) { path in
                        AppTile(path: path, launcher: launcher)
                    }
                    Button { launcher.pickApps() } label: {
                        VStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                                .foregroundStyle(.tertiary)
                                .overlay(Image(systemName: "plus").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary))
                                .frame(width: 40, height: 40)
                            Text("Adicionar").font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                        .frame(width: 56, height: 64)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Escolher apps (ou arraste um app até aqui)")
                }
            }
            .frame(height: 64)

            SectionLabel(title: "IAs", icon: "sparkles")
                .padding(.top, 4)
            HStack(spacing: 6) {
                ForEach(AIService.all) { ai in AIButton(ai: ai) }
            }
        }
    }
}

struct SectionLabel: View {
    let title: String
    let icon: String
    var body: some View {
        Label(title, systemImage: icon)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
    }
}

struct AppTile: View {
    let path: String
    let launcher: Launcher
    @StateObject private var hover = HoverState()

    var body: some View {
        Button { launcher.open(path) } label: {
            VStack(spacing: 4) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                    .resizable().frame(width: 40, height: 40)
                    .scaleEffect(hover.on ? 1.08 : 1)
                Text(Launcher.name(path)).font(.system(size: 10)).lineLimit(1)
                    .frame(width: 54)
            }
            .frame(width: 56, height: 64)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(hover.on ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { on in withAnimation(.easeOut(duration: 0.12)) { hover.on = on } }
        .help(Launcher.name(path))
        .contextMenu {
            Button("Mover para a esquerda") { launcher.move(path, by: -1) }
            Button("Mover para a direita") { launcher.move(path, by: 1) }
            Divider()
            Button("Remover dos atalhos") { launcher.remove(path) }
        }
    }
}

struct AIButton: View {
    let ai: AIService
    @StateObject private var hover = HoverState()

    var body: some View {
        Button { ai.open() } label: {
            HStack(spacing: 6) {
                if let app = ai.installedApp {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 16, height: 16)
                } else {
                    Circle().fill(ai.color).frame(width: 14, height: 14)
                        .overlay(Image(systemName: "sparkle").font(.system(size: 8, weight: .bold)).foregroundStyle(.white))
                }
                Text(ai.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(hover.on ? 0.14 : 0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .help(ai.installedApp != nil ? "Abrir o app \(ai.name)" : "Abrir \(ai.url)")
    }
}
