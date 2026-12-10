import AppKit

// MARK: - Notas

@MainActor
final class NotesStore: ObservableObject {
    @Published var text: String {
        didSet { try? text.write(to: Self.file, atomically: true, encoding: .utf8) }
    }
    private static var file: URL { Store.dir.appendingPathComponent("notas.txt") }

    init() {
        text = (try? String(contentsOf: Self.file, encoding: .utf8)) ?? ""
    }
}

// MARK: - Lembretes

struct Reminder: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var date: Date
    var fired = false
}

@MainActor
final class Reminders: ObservableObject {
    @Published private(set) var items: [Reminder]
    /// (lembrete, atrasado?) — chamado quando chega a hora.
    var onFire: ((Reminder, Bool) -> Void)?
    private var timer: Timer?

    init() {
        items = Store.load([Reminder].self, "lembretes.json") ?? []
    }

    /// Chame depois de definir onFire: dispara os que venceram com o Mac desligado.
    func start() {
        check()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    var upcoming: [Reminder] {
        items.filter { !$0.fired }.sorted { $0.date < $1.date }
    }

    func add(title: String, date: Date) {
        items.append(Reminder(title: title, date: date))
        save()
    }

    func remove(_ r: Reminder) {
        items.removeAll { $0.id == r.id }
        save()
    }

    private func check() {
        let now = Date()
        var changed = false
        for i in items.indices where !items[i].fired && items[i].date <= now {
            items[i].fired = true
            changed = true
            onFire?(items[i], now.timeIntervalSince(items[i].date) > 120)
        }
        if changed {
            items.removeAll { $0.fired && now.timeIntervalSince($0.date) > 86_400 }
            save()
        }
    }

    private func save() { Store.save(items, "lembretes.json") }
}

// MARK: - Entender "ligar mãe 18h"

enum ReminderParser {
    struct Result: Equatable {
        let title: String
        let date: Date
    }

    private static let ptBR = Locale(identifier: "pt_BR")
    private static let weekdays: [String: Int] = [
        "domingo": 1, "segunda": 2, "terca": 3, "quarta": 4, "quinta": 5, "sexta": 6, "sabado": 7,
        "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7,
    ]

    static func parse(_ raw: String, now: Date = Date()) -> Result? {
        let original = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty else { return nil }
        let folded = original.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: ptBR)
        let source = (folded as NSString).length == (original as NSString).length ? original : folded
        let work = NSMutableString(string: folded)
        var mask = [Bool](repeating: false, count: work.length)

        /// Procura o padrão, apaga o trecho achado e devolve os grupos.
        func take(_ pattern: String) -> [String?]? {
            let re = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            guard let m = re.firstMatch(in: work as String, range: NSRange(location: 0, length: work.length)) else {
                return nil
            }
            var groups: [String?] = []
            for i in 0..<m.numberOfRanges {
                let r = m.range(at: i)
                groups.append(r.location == NSNotFound ? nil : work.substring(with: r))
            }
            work.replaceCharacters(in: m.range, with: String(repeating: " ", count: m.range.length))
            for i in m.range.location..<(m.range.location + m.range.length) { mask[i] = true }
            return groups
        }

        let cal = Calendar.current
        var relative: TimeInterval?
        var dayOffset: Int?
        var weekday: Int?
        var explicit: DateComponents?
        var hour: Int?
        var minute = 0

        // "em 5 min", "daqui a 2 horas", "in 10 minutes"
        if let g = take(#"\b(?:em|daqui a|daqui|in)\s+(\d+)\s*(minutos|minuto|minutes|minute|mins|min|m|horas|hora|hours|hour|hrs|hr|h|dias|dia|days|day)\b"#),
           let n = Double(g[1] ?? "") {
            let unit = g[2] ?? "m"
            relative = unit.hasPrefix("d") ? n * 86_400 : unit.hasPrefix("h") ? n * 3_600 : n * 60
        }

        // Dia
        if take(#"\bdepois de amanha\b"#) != nil { dayOffset = 2 }
        else if take(#"\b(?:amanha|tomorrow)\b"#) != nil { dayOffset = 1 }
        else if take(#"\b(?:hoje|today|hj)\b"#) != nil { dayOffset = 0 }

        if let g = take(#"\b(?:(?:na|no|nesta|neste|proxima|proximo|next|on|this)\s+)?(domingo|segunda|terca|quarta|quinta|sexta|sabado|sunday|monday|tuesday|wednesday|thursday|friday|saturday)(?:[- ]feira)?\b"#) {
            weekday = weekdays[g[1] ?? ""]
        }

        if let g = take(#"\b(?:(?:dia|em|on)\s+)?(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?\b"#),
           let d = Int(g[1] ?? ""), let mo = Int(g[2] ?? "") {
            var c = DateComponents(month: mo, day: d)
            if let y = Int(g[3] ?? "") { c.year = y < 100 ? 2000 + y : y }
            explicit = c
        }

        // Hora
        if take(#"\b(?:(?:as|ao|at)\s+)?(?:meio[- ]dia|noon)\b"#) != nil {
            hour = 12
        } else if take(#"\b(?:(?:as|a|at)\s+)?(?:meia[- ]noite|midnight)\b"#) != nil {
            hour = 0
        } else if let g = take(#"\b(?:(?:as|at)\s+)?(\d{1,2})(?:h(\d{2})?|:(\d{2}))\s*(am|pm)?(?![\w:])"#) {
            hour = Int(g[1] ?? "")
            minute = Int(g[2] ?? g[3] ?? "") ?? 0
            if let ap = g[4] { hour = adjust(hour, ap) }
        } else if let g = take(#"\b(?:(?:as|at)\s+)?(\d{1,2})\s*(am|pm)\b"#) {
            hour = adjust(Int(g[1] ?? ""), g[2] ?? "")
        } else if let g = take(#"\b(?:as|at)\s+(\d{1,2})\b"#) {
            hour = Int(g[1] ?? "")
        } else if let g = take(#"\b(\d{1,2})(?=\s+(?:da|de)\s+(?:manha|tarde|noite|madrugada)\b)"#) {
            hour = Int(g[1] ?? "") // "7 da noite"
        }
        if let g = take(#"\b(?:da|de|a)\s+(manha|tarde|noite|madrugada)\b"#), let h = hour,
           (g[1] == "tarde" || g[1] == "noite"), h < 12 {
            hour = h + 12
        }
        if let h = hour, !(0..<24).contains(h) { return nil }
        guard (0..<60).contains(minute) else { return nil }

        guard relative != nil || dayOffset != nil || weekday != nil || explicit != nil || hour != nil else {
            return nil
        }

        var date: Date
        if let relative {
            date = now.addingTimeInterval(relative)
        } else {
            let today = cal.startOfDay(for: now)
            var base = today
            if var c = explicit {
                let hadYear = c.year != nil
                if c.year == nil { c.year = cal.component(.year, from: now) }
                guard let d = cal.date(from: c) else { return nil }
                base = d
                if !hadYear, base < today { base = cal.date(byAdding: .year, value: 1, to: base)! }
            } else if let dayOffset {
                base = cal.date(byAdding: .day, value: dayOffset, to: today)!
            } else if let weekday {
                let diff = (weekday - cal.component(.weekday, from: today) + 7) % 7
                base = cal.date(byAdding: .day, value: diff, to: today)!
            }
            guard let d = cal.date(bySettingHour: hour ?? 9, minute: minute, second: 0, of: base) else { return nil }
            date = d
            if date <= now {
                if weekday != nil {
                    date = cal.date(byAdding: .day, value: 7, to: date)!
                } else if dayOffset == nil && explicit == nil {
                    date = cal.date(byAdding: .day, value: 1, to: date)!
                } else {
                    return nil // horário que já passou
                }
            }
        }

        // O que sobra é o título.
        var units = Array(source.utf16)
        for i in units.indices where i < mask.count && mask[i] { units[i] = 32 }
        var title = String(decoding: units, as: UTF16.self)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for prefix in ["me lembre de ", "me lembra de ", "lembrar de ", "lembrete: ", "lembrete ", "remind me to "]
        where title.lowercased().hasPrefix(prefix) {
            title = String(title.dropFirst(prefix.count))
        }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: " ,.-–:;"))
        if title.isEmpty { title = "Lembrete" }
        return Result(title: title, date: date)
    }

    private static func adjust(_ h: Int?, _ ampm: String) -> Int? {
        guard let h else { return nil }
        if ampm == "pm", h < 12 { return h + 12 }
        if ampm == "am", h == 12 { return 0 }
        return h
    }

    /// "hoje às 18:00", "amanhã às 9:30", "sexta-feira às 10:00", "25/12 às 9:00"
    static func describe(_ d: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        let f = DateFormatter()
        f.locale = ptBR
        f.dateFormat = "HH:mm"
        let time = f.string(from: d)
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: d)).day ?? 0
        let day: String
        switch days {
        case 0: day = "hoje"
        case 1: day = "amanhã"
        case 2..<7: f.dateFormat = "EEEE"; day = f.string(from: d)
        default: f.dateFormat = "dd/MM"; day = f.string(from: d)
        }
        return "\(day) às \(time)"
    }
}
