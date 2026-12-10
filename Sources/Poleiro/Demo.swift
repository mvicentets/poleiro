import AppKit
import EventKit
import SwiftUI

/// Modo demonstração (POLEIRO_DEMO=1): conteúdo inventado para as imagens do README.
/// Usa uma pasta própria (Poleiro-Demo) e nunca toca nos dados de verdade.
enum Demo {
    static let on = ProcessInfo.processInfo.environment["POLEIRO_DEMO"] != nil
    static let detail = ProcessInfo.processInfo.environment["POLEIRO_DETAIL"]

    /// Escreve os arquivos de exemplo na pasta de demonstração (antes de os modelos lerem).
    static func seed() {
        let dir = Store.dir
        let fm = FileManager.default
        for name in ["clipboard.json", "shelf.json", "lembretes.json", "atalhos.json", "notas.txt"] {
            try? fm.removeItem(at: dir.appendingPathComponent(name))
        }

        // Prateleira: arquivos vazios só para os ícones certos.
        let files = dir.appendingPathComponent("arquivos", isDirectory: true)
        try? fm.createDirectory(at: files, withIntermediateDirectories: true)
        let names = ["Proposta comercial.pdf", "Foto da viagem.jpg", "Orçamento 2027.xlsx",
                     "Apresentação.key", "Notas da reunião.txt"]
        for n in names { fm.createFile(atPath: files.appendingPathComponent(n).path, contents: Data()) }
        Store.save(names.map { ShelfItem(path: files.appendingPathComponent($0).path) }, "shelf.json")

        let now = Date()
        Store.save([
            ClipItem(text: "Reunião de planejamento quinta às 15h, sala 3", date: now.addingTimeInterval(-90)),
            ClipItem(text: "https://exemplo.com/relatorio-anual", date: now.addingTimeInterval(-600)),
            ClipItem(text: "Rua das Flores, 123 – Centro", date: now.addingTimeInterval(-3_600), pinned: true),
            ClipItem(text: "Obrigado pelo retorno! Envio a versão final até sexta.", date: now.addingTimeInterval(-7_200)),
            ClipItem(text: "#7C5CFF", date: now.addingTimeInterval(-10_800)),
        ], "clipboard.json")

        let cal = Calendar.current
        func at(_ days: Int, _ h: Int, _ m: Int = 0) -> Date {
            cal.date(bySettingHour: h, minute: m, second: 0, of: cal.date(byAdding: .day, value: days, to: now)!)!
        }
        Store.save([
            Reminder(title: "Ligar para a mãe", date: at(0, 23, 30)),
            Reminder(title: "Dentista", date: at(1, 9, 30)),
            Reminder(title: "Enviar o relatório", date: at(2, 10)),
        ], "lembretes.json")

        try? "Ideias para o fim de semana\n• trilha no sábado cedo\n• testar a receita de pão\n• terminar o livro\n\nComprar: café, frutas, pão"
            .write(to: dir.appendingPathComponent("notas.txt"), atomically: true, encoding: .utf8)

        let apps = ["com.apple.Safari", "com.apple.mail", "com.apple.Music", "com.apple.Notes",
                    "com.apple.iCal", "com.apple.Photos", "com.apple.finder", "com.apple.systempreferences"]
            .compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path }
        Store.save(apps, "atalhos.json")
    }

    /// Capa inventada: degradê com um símbolo.
    static func artwork(_ a: NSColor, _ b: NSColor, symbol: String, size: CGFloat = 300) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { r in
            NSGradient(colors: [a, b])?.draw(in: r, angle: -45)
            if let s = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: size * 0.38, weight: .semibold)) {
                let tinted = NSImage(size: s.size, flipped: false) { rr in
                    s.draw(in: rr)
                    NSColor.white.withAlphaComponent(0.85).set()
                    rr.fill(using: .sourceAtop)
                    return true
                }
                let o = NSPoint(x: (size - s.size.width) / 2, y: (size - s.size.height) / 2)
                tinted.draw(at: o, from: .zero, operation: .sourceOver, fraction: 1)
            }
            return true
        }
    }

    /// Salva uma capa em PNG (para a lista da playlist carregar por URL).
    static func artworkFile(_ name: String, _ a: NSColor, _ b: NSColor, symbol: String) -> URL {
        let url = Store.dir.appendingPathComponent("capa-\(name).png")
        let img = artwork(a, b, symbol: symbol, size: 64)
        if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
        return url
    }

    /// Fundo neutro atrás da ilha, para as capturas não mostrarem nada da tela real.
    static func backdrop() -> NSWindow? {
        guard let f = NSScreen.screens.first?.frame else { return nil }
        let size = CGSize(width: 900, height: 420)
        let w = NSWindow(contentRect: NSRect(x: f.midX - size.width / 2, y: f.maxY - size.height,
                                             width: size.width, height: size.height),
                         styleMask: [.borderless], backing: .buffered, defer: false)
        w.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        w.ignoresMouseEvents = true
        w.collectionBehavior = [.canJoinAllSpaces, .stationary]
        w.contentView = NSHostingView(rootView: Backdrop())
        w.orderFrontRegardless()
        return w
    }

    struct Backdrop: View {
        var body: some View {
            ZStack {
                LinearGradient(colors: [Color(red: 0.16, green: 0.12, blue: 0.36),
                                        Color(red: 0.05, green: 0.27, blue: 0.45)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle().fill(Color(red: 0.95, green: 0.45, blue: 0.55).opacity(0.55))
                    .frame(width: 320).blur(radius: 90).offset(x: -260, y: 60)
                Circle().fill(Color(red: 0.35, green: 0.75, blue: 0.95).opacity(0.5))
                    .frame(width: 300).blur(radius: 90).offset(x: 270, y: 120)
            }
        }
    }
}

// MARK: - Dados inventados em cada parte

extension NowPlaying {
    func applyDemo() {
        demoMode = true
        setDemo(player: .spotify, title: "Luzes da Cidade", artist: "Banda Exemplo", album: "Noites de Verão",
                artwork: Demo.artwork(.systemPink, .systemIndigo, symbol: "moon.stars.fill"),
                duration: 214, position: 71)
    }
}

extension PlayQueue {
    func applyDemo() {
        let songs: [(String, String, NSColor, NSColor, String)] = [
            ("Luzes da Cidade", "Banda Exemplo", .systemPink, .systemIndigo, "moon.stars.fill"),
            ("Estrada Aberta", "Os Viajantes", .systemOrange, .systemRed, "car.fill"),
            ("Maré Alta", "Coral do Porto", .systemTeal, .systemBlue, "water.waves"),
            ("Café às Seis", "Duo Manhã", .systemBrown, .systemOrange, "cup.and.saucer.fill"),
            ("Céu de Agosto", "Banda Exemplo", .systemPurple, .systemBlue, "cloud.sun.fill"),
            ("Ritmo do Bairro", "Grupo Esquina", .systemGreen, .systemTeal, "music.note"),
            ("Volta pra Casa", "Os Viajantes", .systemYellow, .systemOrange, "house.fill"),
            ("Fim de Tarde", "Duo Manhã", .systemRed, .systemPurple, "sunset.fill"),
        ]
        func item(_ i: Int, _ prefix: String, current: Bool) -> Item {
            let s = songs[i]
            return Item(id: "\(prefix)\(i)", name: s.0, artist: s.1,
                        image: Demo.artworkFile("\(i)", s.2, s.3, symbol: s.4),
                        spotifyURI: "demo:\(i)", musicID: nil, isCurrent: current)
        }
        setDemo(name: "Para dirigir", kind: "playlist",
                upNext: [item(1, "q", current: false), item(2, "q", current: false)],
                context: songs.indices.map { item($0, "c", current: $0 == 0) })
    }
}

extension Agenda {
    func applyDemo() {
        let cal = Calendar.current
        let now = Date()
        func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date {
            cal.date(bySettingHour: h, minute: m, second: 0, of: cal.date(byAdding: .day, value: d, to: now)!)!
        }
        let blue = NSColor.systemBlue.cgColor, green = NSColor.systemGreen.cgColor
        let orange = NSColor.systemOrange.cgColor, purple = NSColor.systemPurple.cgColor
        setDemo(events: [
            Event(id: "1", title: "Café com a equipe", start: at(1, 9), end: at(1, 9, 30), allDay: false, color: orange),
            Event(id: "2", title: "Revisão do projeto", start: at(1, 14), end: at(1, 15), allDay: false, color: blue),
            Event(id: "3", title: "Aniversário da Ana", start: at(2, 0), end: at(3, 0), allDay: true, color: purple),
            Event(id: "4", title: "Academia", start: at(2, 18, 30), end: at(2, 19, 30), allDay: false, color: green),
            Event(id: "5", title: "Apresentação para o cliente", start: at(3, 10), end: at(3, 11), allDay: false, color: blue),
        ], items: [
            ("Comprar presente da Ana", at(1, 18)),
            ("Renovar a assinatura", nil),
            ("Levar o carro na revisão", at(4, 8)),
        ])
    }
}

extension SystemMonitor {
    func applyDemo() {
        func app(_ id: String) -> String? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.path }
        var procs: [ProcGroup] = []
        let list: [(String, String, Double, UInt64, Int)] = [
            ("com.apple.Safari", "Safari", 12.4, 2_150_000_000, 14),
            ("com.apple.Music", "Música", 4.1, 640_000_000, 3),
            ("com.apple.Photos", "Fotos", 3.2, 910_000_000, 4),
            ("com.apple.mail", "Mail", 1.8, 420_000_000, 2),
            ("com.apple.Notes", "Notas", 0.9, 260_000_000, 2),
            ("com.apple.finder", "Finder", 0.6, 180_000_000, 1),
        ]
        for (id, name, cpu, mem, n) in list {
            procs.append(ProcGroup(id: id, name: name, bundlePath: app(id), cpu: cpu, mem: mem, count: n))
        }
        setDemo(cpu: 0.18, memUsed: 9_400_000_000, diskFree: 214_000_000_000, diskTotal: 494_000_000_000,
                battery: Battery(level: 0.82, charging: true, pluggedIn: true), processes: procs)
    }
}
