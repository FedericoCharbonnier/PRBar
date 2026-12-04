import Foundation

// What the popover's Buzón screens show, without SwiftUI (so it can be tested): the list's filters, each charla's
// status chip, who wrote a turn and the short times. The Buzón speaks Spanish, like the mockup.

/// The list's filters (spec PRBar "UI" 2).
public enum CharlaFilter: String, CaseIterable, Sendable, Identifiable {
    case open, waitingOnMe, closed

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .open: "Abiertas"
        case .waitingOnMe: "Te esperan"
        case .closed: "Cerradas"
        }
    }

    /// `needsAttention`: the badge's condition (`MailboxStore.needsAttention`, which also counts a failed auto-reply);
    /// without the store, `needsMe`.
    public func matches(_ charla: CharlaSummary, needsAttention: (CharlaSummary) -> Bool = { $0.needsMe }) -> Bool {
        switch self {
        case .open: charla.isOpen
        case .waitingOnMe: needsAttention(charla)
        case .closed: !charla.isOpen
        }
    }

    public func apply(_ charlas: [CharlaSummary],
                      needsAttention: (CharlaSummary) -> Bool = { $0.needsMe }) -> [CharlaSummary] {
        charlas.filter { matches($0, needsAttention: needsAttention) }
    }
}

/// A charla's status chip in the list.
public enum CharlaChip: Hashable, Sendable {
    /// My turn and I still owe the proposal its answers (or nothing was answered yet).
    case reply
    /// My turn after someone else's answer.
    case confirm
    /// My auto is on: "Auto · turno N de M".
    case auto(turn: Int, of: Int)
    case paused(MailboxPauseReason?)
    /// I answered; waiting for the others.
    case answered
    case closed
    /// My auto-reply failed on the charla's current turn ("no pude responder, revisalo vos").
    case autoFailed

    public enum Tone: Sendable { case orange, violet, green, secondary }

    /// `autoFailed`: my auto-reply failed on the charla's current turn (`MailboxStore.failedAutoTurns`).
    public init(_ charla: CharlaSummary, autoFailed: Bool = false) {
        switch charla.status {
        case .closed: self = .closed
        case _ where autoFailed: self = .autoFailed
        case .paused: self = .paused(charla.pausedReason)
        case _ where charla.pausedReason != nil && charla.isOpen: self = .paused(charla.pausedReason)
        case _ where charla.myAuto.enabled: self = .auto(turn: charla.autoStreak, of: charla.myAuto.maxTurns)
        case .yourTurn: self = charla.lastTurn == nil || charla.lastTurn?.kind == .proposal ? .reply : .confirm
        case .waiting, .other: self = .answered
        }
    }

    public var text: String {
        switch self {
        case .reply: "Te toca responder"
        case .confirm: "Te toca confirmar"
        case .auto(let turn, let max): turn > 0 ? "Auto · turno \(turn) de \(max)" : "Auto · hasta \(max) turnos"
        case .paused(let reason): "Pausada: " + (reason?.text ?? "revisala")
        case .answered: "Respondida"
        case .closed: "Cerrada"
        case .autoFailed: "No pude responder"
        }
    }

    /// Theme colors (spec "UI"): orange when it's my turn or it's paused, violet for auto, green when answered.
    public var tone: Tone {
        switch self {
        case .reply, .confirm, .paused, .autoFailed: .orange
        case .auto: .violet
        case .answered: .green
        case .closed: .secondary
        }
    }
}

/// Names on the Buzón's screens.
public enum MailboxNames {
    /// "ale" → "Ale" (the server's names are lowercase logins).
    public static func display(_ name: String) -> String {
        guard let first = name.first else { return name }
        return first.uppercased() + name.dropFirst()
    }

    /// Who wrote a turn: "Tu Claude" or "Claude de Ale".
    public static func claude(of author: String, me: String?) -> String {
        author == me ? "Tu Claude" : "Claude de \(display(author))"
    }

    /// The other participants, for "con Ale y Mati".
    public static func others(_ charla: CharlaSummary, me: String?) -> [String] {
        let all = ([charla.author] + charla.participants).reduce(into: [String]()) { list, name in
            if !list.contains(name) { list.append(name) }
        }
        return all.filter { $0 != me }
    }

    /// "Ale", "Ale y Mati", "Ale, Mati y Vicky".
    public static func list(_ names: [String]) -> String {
        let shown = names.map(display)
        guard shown.count > 1 else { return shown.first ?? "" }
        return shown.dropLast().joined(separator: ", ") + " y " + shown.last!
    }

    /// The list row's preview: "Claude de Ale: …".
    public static func lastTurnLine(_ charla: CharlaSummary, me: String?) -> String? {
        guard let last = charla.lastTurn else { return nil }
        let preview = UntrustedText.singleLine(last.preview, limit: 200)
        return preview.isEmpty ? claude(of: last.author, me: me) : "\(claude(of: last.author, me: me)): \(preview)"
    }

    /// The list's header subtitle: "4 charlas · 2 te esperan".
    /// `waiting`: how many wait for me (the badge); without it, those that `needsMe`.
    public static func listSubtitle(_ charlas: [CharlaSummary], waiting: Int? = nil) -> String {
        let open = charlas.filter(\.isOpen).count
        let waiting = waiting ?? charlas.filter(\.needsMe).count
        let count = open == 1 ? "1 charla" : "\(open) charlas"
        return waiting == 0 ? count : "\(count) · \(waiting) te \(waiting == 1 ? "espera" : "esperan")"
    }
}

/// Short Spanish times for the list and the turns.
public enum MailboxTime {
    /// "ahora", "2 min", "1 h", "ayer", "3 d".
    public static func short(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "" }
        let seconds = max(now.timeIntervalSince(date), 0)
        switch seconds {
        case ..<60: return "ahora"
        case ..<3600: return "\(Int(seconds / 60)) min"
        case ..<86_400: return "\(Int(seconds / 3600)) h"
        case ..<172_800: return "ayer"
        default: return "\(Int(seconds / 86_400)) d"
        }
    }

    /// "11:04" (local time), for a turn.
    public static func clock(_ date: Date?) -> String {
        guard let date else { return "" }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
