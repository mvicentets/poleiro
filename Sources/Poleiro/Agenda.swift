import AppKit
import EventKit
import SwiftUI

/// Compromissos do app Calendário e itens do app Lembretes, pelo EventKit da Apple.
@MainActor
final class Agenda: ObservableObject {
    struct Event: Identifiable, Equatable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let allDay: Bool
        let color: CGColor?
    }

    struct Item: Identifiable {
        let id: String
        let title: String
        let due: Date?
        let reminder: EKReminder
    }

    private let store = EKEventStore()
    @Published private(set) var events: [Event] = []
    @Published private(set) var items: [Item] = []
    @Published private(set) var calendarAccess = false
    @Published private(set) var remindersAccess = false
    @Published var newItem = ""

    init() {
        updateAccess()
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        reload()
    }

    var askedBefore: Bool {
        EKEventStore.authorizationStatus(for: .event) != .notDetermined
            || EKEventStore.authorizationStatus(for: .reminder) != .notDetermined
    }

    private func updateAccess() {
        calendarAccess = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        remindersAccess = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    }

    func requestAccess() {
        NSApp.activate(ignoringOtherApps: true)
        Task { @MainActor in
            _ = try? await store.requestFullAccessToEvents()
            _ = try? await store.requestFullAccessToReminders()
            updateAccess()
            reload()
        }
    }

    func openPrivacySettings() {
        SystemMonitor.openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")
    }

    private var demoMode = false

    func setDemo(events: [Event], items: [(String, Date?)]) {
        demoMode = true
        calendarAccess = true
        remindersAccess = true
        self.events = events
        self.items = items.enumerated().map { i, it in
            Item(id: "d\(i)", title: it.0, due: it.1, reminder: EKReminder(eventStore: store))
        }
    }

    func reload() {
        guard !demoMode else { return }
        updateAccess()
        let cal = Calendar.current
        if calendarAccess {
            let now = Date()
            let end = cal.date(byAdding: .day, value: 7, to: cal.startOfDay(for: now))!
            let pred = store.predicateForEvents(withStart: now, end: end, calendars: nil)
            events = store.events(matching: pred)
                .sorted { $0.startDate < $1.startDate }
                .prefix(30)
                .map { e in
                    Event(id: (e.eventIdentifier ?? UUID().uuidString) + "\(e.startDate.timeIntervalSince1970)",
                          title: e.title ?? "(sem título)", start: e.startDate, end: e.endDate,
                          allDay: e.isAllDay, color: e.calendar?.cgColor)
                }
        } else {
            events = []
        }
        if remindersAccess {
            let pred = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
            store.fetchReminders(matching: pred) { found in
                let list = (found ?? []).map { r in
                    Item(id: r.calendarItemIdentifier, title: r.title ?? "",
                         due: r.dueDateComponents.flatMap { Calendar.current.date(from: $0) }, reminder: r)
                }
                .sorted { a, b in
                    switch (a.due, b.due) {
                    case let (x?, y?): return x < y
                    case (_?, nil): return true
                    case (nil, _?): return false
                    default: return a.title.localizedCompare(b.title) == .orderedAscending
                    }
                }
                Task { @MainActor [weak self] in self?.items = list }
            }
        } else {
            items = []
        }
    }

    func complete(_ item: Item) {
        guard !demoMode else { return }
        item.reminder.isCompleted = true
        try? store.save(item.reminder, commit: true)
        items.removeAll { $0.id == item.id }
    }

    /// Cria no app Lembretes. Entende "pagar conta amanhã 10h" como os lembretes do Poleiro.
    func addItem() {
        let text = newItem.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, remindersAccess, let list = store.defaultCalendarForNewReminders() else { return }
        let r = EKReminder(eventStore: store)
        r.calendar = list
        if let parsed = ReminderParser.parse(text) {
            r.title = parsed.title
            r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: parsed.date)
            r.addAlarm(EKAlarm(absoluteDate: parsed.date))
        } else {
            r.title = text
        }
        try? store.save(r, commit: true)
        newItem = ""
        reload()
    }

    static func openApp(_ bundleID: String) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    static func when(_ e: Event, now: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.dateFormat = "HH:mm"
        if e.allDay { return "\(day(e.start, now: now)) · dia todo" }
        if e.start <= now { return "agora · até \(f.string(from: e.end))" }
        return "\(day(e.start, now: now)) · \(f.string(from: e.start))–\(f.string(from: e.end))"
    }

    static func day(_ d: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: d)).day ?? 0
        switch days {
        case ..<1: return "hoje"
        case 1: return "amanhã"
        default:
            let f = DateFormatter()
            f.locale = Locale(identifier: "pt_BR")
            f.dateFormat = "EEEE"
            return f.string(from: d)
        }
    }
}

// MARK: - Aba

struct AgendaTab: View {
    @ObservedObject var agenda: Agenda

    var body: some View {
        if !agenda.calendarAccess && !agenda.remindersAccess {
            VStack(spacing: 8) {
                Image(systemName: "calendar.badge.clock").font(.system(size: 28)).foregroundStyle(.secondary)
                Text("Seus compromissos e lembretes aqui").font(.system(size: 14, weight: .semibold))
                Text("Do app Calendário (iCloud, Google… o que já estiver nele) e do app Lembretes.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                if agenda.askedBefore {
                    Button("Abrir Privacidade nos Ajustes") { agenda.openPrivacySettings() }
                        .controlSize(.small).padding(.top, 4)
                    Text("Ative o Poleiro em Calendários e em Lembretes.")
                        .font(.system(size: 10)).foregroundStyle(.tertiary)
                } else {
                    Button("Permitir acesso") { agenda.requestAccess() }
                        .controlSize(.small).padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        SectionLabel(title: "Calendário", icon: "calendar")
                        Spacer()
                        Button("Abrir") { Agenda.openApp("com.apple.iCal") }
                            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    if !agenda.calendarAccess {
                        Button("Permitir acesso ao Calendário") { agenda.requestAccess() }.controlSize(.small)
                    } else if agenda.events.isEmpty {
                        Text("Nada nos próximos 7 dias.").font(.system(size: 12)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 3) {
                                ForEach(agenda.events) { e in eventRow(e) }
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        SectionLabel(title: "Lembretes", icon: "checklist")
                        Spacer()
                        Button("Abrir") { Agenda.openApp("com.apple.reminders") }
                            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    if !agenda.remindersAccess {
                        Button("Permitir acesso aos Lembretes") { agenda.requestAccess() }.controlSize(.small)
                    } else {
                        TextField("Novo… ex.: pagar conta amanhã 10h", text: $agenda.newItem)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .padding(7)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.07)))
                            .onSubmit { agenda.addItem() }
                        ScrollView {
                            LazyVStack(spacing: 3) {
                                ForEach(agenda.items) { i in itemRow(i) }
                            }
                        }
                    }
                }
                .frame(width: 240)
            }
            .onAppear { agenda.reload() }
        }
    }

    private func eventRow(_ e: Agenda.Event) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(e.color.map { Color(cgColor: $0) } ?? .accentColor)
                .frame(width: 3, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(e.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Text(Agenda.when(e)).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.05)))
    }

    private func itemRow(_ i: Agenda.Item) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Button { withAnimation { agenda.complete(i) } } label: {
                Image(systemName: "circle").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Marcar como feito")
            VStack(alignment: .leading, spacing: 1) {
                Text(i.title).font(.system(size: 12)).lineLimit(2)
                if let d = i.due {
                    Text(ReminderParser.describe(d))
                        .font(.system(size: 10))
                        .foregroundStyle(d < Date() ? Color.red.opacity(0.9) : Color.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.05)))
    }
}
