import Foundation
import PRBarCore

private func charla(_ id: String, status: CharlaStatus, auto: Bool = false, streak: Int = 0, paused: MailboxPauseReason? = nil,
                    lastKind: MailboxTurnoKind? = .reply, lastAuthor: String = "ale") -> CharlaSummary {
    CharlaSummary(id: id, title: "Charla \(id)", author: "fede", participants: ["fede", "ale"], status: status,
                  pausedReason: paused, autoStreak: streak,
                  lastTurn: lastKind.map { MailboxLastTurn(author: lastAuthor, kind: $0, auto: false, preview: "Hola\nchau",
                                                           createdAt: "t1") },
                  myAuto: MailboxMyAuto(enabled: auto, maxTurns: 10))
}

enum MailboxPresentationTests {
    static let cases: [TestCase] = [
        TestCase("mailbox presentation: filtros Abiertas / Te esperan / Cerradas") {
            let list = [charla("a", status: .yourTurn), charla("b", status: .yourTurn, auto: true),
                        charla("c", status: .waiting), charla("d", status: .closed), charla("e", status: .paused, paused: .limit)]
            try expectEqual(CharlaFilter.open.apply(list).map(\.id), ["a", "b", "c", "e"])
            try expectEqual(CharlaFilter.waitingOnMe.apply(list).map(\.id), ["a", "e"])
            try expectEqual(CharlaFilter.closed.apply(list).map(\.id), ["d"])
            try expectEqual(CharlaFilter.allCases.map(\.title), ["Abiertas", "Te esperan", "Cerradas"])
            // With the store's condition (a failed auto-reply also waits for me).
            try expectEqual(CharlaFilter.waitingOnMe.apply(list, needsAttention: { $0.needsMe || $0.id == "b" }).map(\.id),
                            ["a", "b", "e"])
            try expectEqual(MailboxNames.listSubtitle(list, waiting: 3), "4 charlas · 3 te esperan")
            try expectEqual(CharlaChip(charla("b", status: .yourTurn, auto: true), autoFailed: true).text, "No pude responder")
            try expect(CharlaChip(charla("b", status: .yourTurn, auto: true), autoFailed: true).tone == .orange)
            try expectEqual(CharlaChip(charla("d", status: .closed), autoFailed: true), .closed)
        },
        TestCase("mailbox presentation: chip de estado por charla") {
            try expectEqual(CharlaChip(charla("a", status: .yourTurn, lastKind: .proposal)), .reply)
            try expectEqual(CharlaChip(charla("a", status: .yourTurn, lastKind: nil)), .reply)
            try expectEqual(CharlaChip(charla("a", status: .yourTurn)), .confirm)
            try expectEqual(CharlaChip(charla("a", status: .yourTurn, auto: true, streak: 3)).text, "Auto · turno 3 de 10")
            try expectEqual(CharlaChip(charla("a", status: .waiting, auto: true)).text, "Auto · hasta 10 turnos")
            try expectEqual(CharlaChip(charla("a", status: .paused, auto: true, paused: .objection)).text, "Pausada: objeción")
            try expectEqual(CharlaChip(charla("a", status: .waiting)).text, "Respondida")
            try expectEqual(CharlaChip(charla("a", status: .closed, auto: true)), .closed)
            try expect(CharlaChip(charla("a", status: .yourTurn)).tone == .orange)
            try expect(CharlaChip(charla("a", status: .waiting, auto: true)).tone == .violet)
            try expect(CharlaChip(charla("a", status: .waiting)).tone == .green)
        },
        TestCase("mailbox presentation: nombres, participantes y vista previa") {
            try expectEqual(MailboxNames.claude(of: "fede", me: "fede"), "Tu Claude")
            try expectEqual(MailboxNames.claude(of: "ale", me: "fede"), "Claude de Ale")
            try expectEqual(MailboxNames.list(MailboxNames.others(charla("a", status: .waiting), me: "fede")), "Ale")
            try expectEqual(MailboxNames.list(["ale", "mati", "vicky"]), "Ale, Mati y Vicky")
            try expectEqual(MailboxNames.lastTurnLine(charla("a", status: .waiting), me: "fede"), "Claude de Ale: Hola chau")
            let list = [charla("a", status: .yourTurn), charla("b", status: .waiting), charla("c", status: .closed)]
            try expectEqual(MailboxNames.listSubtitle(list), "2 charlas · 1 te espera")
            try expectEqual(MailboxNames.listSubtitle([charla("b", status: .waiting)]), "1 charla")
        },
        TestCase("mailbox presentation: tiempos cortos en castellano") {
            let now = Date(timeIntervalSince1970: 1_000_000)
            try expectEqual(MailboxTime.short(now.addingTimeInterval(-10), now: now), "ahora")
            try expectEqual(MailboxTime.short(now.addingTimeInterval(-120), now: now), "2 min")
            try expectEqual(MailboxTime.short(now.addingTimeInterval(-3700), now: now), "1 h")
            try expectEqual(MailboxTime.short(now.addingTimeInterval(-90_000), now: now), "ayer")
            try expectEqual(MailboxTime.short(now.addingTimeInterval(-300_000), now: now), "3 d")
            try expectEqual(MailboxTime.short(nil, now: now), "")
        },
    ]
}
