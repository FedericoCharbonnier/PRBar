import Foundation
import PRBarCore

private func classify(_ pr: PullRequest, me: String = "me", watching: Set<String> = ["juan"]) -> PRCategory? {
    ActionClassifier.classify(pr, me: me, watchedUsers: watching)
}

enum ClassifierTests {
    static let cases: [TestCase] = [
        TestCase("latest feedback: la review o el comentario más reciente de otra persona (sin bots, sin los míos ni aprobaciones)") {
            let pr = makePR(author: "me", reviews: [review("ana", .changesRequested, at: 10), review("luis", .approved, at: 90),
                                                    review("me", .commented, at: 95), review("bot", .commented, at: 99, bot: true)],
                            comments: [comment("ana", at: 30), comment("ME", at: 80), comment("ci", at: 98, bot: true)])
            try expectEqual(ActionClassifier.latestFeedbackAt(pr, me: "me"), at(30))
            try expectEqual(ActionClassifier.latestFeedbackAt(makePR(author: "me"), me: "me"), nil)
        },
        TestCase("classifier: autor no seguido y sin pedido de review → irrelevante") {
            try expectEqual(classify(makePR(author: "otro")), nil)
        },
        TestCase("classifier: autor seguido sin review mía → para revisar") {
            try expectEqual(classify(makePR()), .toReview)
        },
        TestCase("classifier: review pedida aunque no siga al autor → para revisar") {
            try expectEqual(classify(makePR(author: "otro", requested: ["me"])), .toReview)
        },
        TestCase("classifier: draft → otros") {
            try expectEqual(classify(makePR(isDraft: true)), .other)
        },
        TestCase("classifier: draft con review pedida → otros") {
            try expectEqual(classify(makePR(isDraft: true, requested: ["me"])), .other)
        },
        TestCase("classifier: aprobado y sin commits nuevos → otros") {
            try expectEqual(classify(makePR(lastCommit: 0, reviews: [review("me", .approved, at: 10)])), .other)
        },
        TestCase("classifier: aprobado y con commits nuevos → otros") {
            try expectEqual(classify(makePR(lastCommit: 20, reviews: [review("me", .approved, at: 10)])), .other)
        },
        TestCase("classifier: pedí cambios y hubo commit después → actualizado") {
            try expectEqual(classify(makePR(lastCommit: 20, reviews: [review("me", .changesRequested, at: 10)])), .updatedSinceMyReview)
        },
        TestCase("classifier: pedí cambios y no hubo commit después → otros") {
            try expectEqual(classify(makePR(lastCommit: 5, reviews: [review("me", .changesRequested, at: 10)])), .other)
        },
        TestCase("classifier: comenté y hubo commit después → actualizado") {
            try expectEqual(classify(makePR(lastCommit: 20, reviews: [review("me", .commented, at: 10)])), .updatedSinceMyReview)
        },
        TestCase("classifier: comentario general del autor después de mi review, sin commit → actualizado (author replied)") {
            let pr = makePR(lastCommit: 5, reviews: [review("me", .commented, at: 10)], comments: [comment("juan", at: 20)])
            try expectEqual(classify(pr), .updatedSinceMyReview)
            try expectEqual(ActionClassifier.reviewUpdateReason(pr, me: "me"), .authorReplied)
        },
        TestCase("classifier: respuesta del autor en un hilo (review COMMENTED suya) → actualizado (author replied)") {
            let pr = makePR(lastCommit: 5, reviews: [review("me", .changesRequested, at: 10), review("Juan", .commented, at: 15)])
            try expectEqual(classify(pr), .updatedSinceMyReview)
            try expectEqual(ActionClassifier.reviewUpdateReason(pr, me: "me"), .authorReplied)
        },
        TestCase("classifier: review propia del autor con cuerpo → actualizado (author replied)") {
            let pr = makePR(lastCommit: 5, reviews: [review("me", .commented, at: 10), review("juan", .changesRequested, at: 12)])
            try expectEqual(ActionClassifier.reviewUpdateReason(pr, me: "me"), .authorReplied)
        },
        TestCase("classifier: bots, mis comentarios y otros reviewers no cuentan como respuesta del autor") {
            let pr = makePR(lastCommit: 5, reviews: [review("me", .commented, at: 10), review("ana", .commented, at: 12),
                                                     review("juan", .commented, at: 13, bot: true)],
                            comments: [comment("me", at: 20), comment("ci-bot", at: 21, bot: true), comment("ana", at: 22)])
            try expectEqual(classify(pr), .other)
            try expectEqual(ActionClassifier.reviewUpdateReason(pr, me: "me"), nil)
        },
        TestCase("classifier: un PR de un bot no cuenta sus propios comentarios") {
            let pr = makePR(author: "dependabot", lastCommit: 5, reviews: [review("me", .commented, at: 10)],
                            comments: [comment("dependabot", at: 20, bot: true)])
            try expectEqual(classify(pr, watching: ["dependabot"]), .other)
        },
        TestCase("classifier: commit nuevo y respuesta del autor → both; solo commit → newCommits") {
            let both = makePR(lastCommit: 20, reviews: [review("me", .commented, at: 10)], comments: [comment("juan", at: 15)])
            try expectEqual(classify(both), .updatedSinceMyReview)
            try expectEqual(ActionClassifier.reviewUpdateReason(both, me: "me"), .both)
            let commits = makePR(lastCommit: 20, reviews: [review("me", .commented, at: 10)], comments: [comment("juan", at: 5)])
            try expectEqual(ActionClassifier.reviewUpdateReason(commits, me: "me"), .newCommits)
        },
        TestCase("classifier: respuesta del autor anterior a mi review, o después de aprobar → otros") {
            let before = makePR(lastCommit: 5, reviews: [review("me", .commented, at: 10)], comments: [comment("juan", at: 8)])
            try expectEqual(classify(before), .other)
            let approved = makePR(lastCommit: 5, reviews: [review("me", .approved, at: 10)], comments: [comment("juan", at: 20)])
            try expectEqual(classify(approved), .other)
            try expectEqual(ActionClassifier.reviewUpdateReason(approved, me: "me"), nil)
        },
        TestCase("classifier: ClassifiedPR.updateReason usa la cuenta como yo y solo en Updated Since My Review") {
            let pr = makePR(lastCommit: 5, reviews: [review("me", .commented, at: 10)], comments: [comment("juan", at: 20)])
            try expectEqual(ClassifiedPR(pr: pr, category: .updatedSinceMyReview, account: "me").updateReason, .authorReplied)
            try expectEqual(ClassifiedPR(pr: pr, category: .toReview, account: "me").updateReason, nil)
            try expectEqual(ReviewUpdateReason.authorReplied.title, "Author replied · no new commits")
            try expectEqual(ReviewUpdateReason.both.title, "New commits · author replied")
            try expectEqual(ReviewUpdateReason.newCommits.title, "New commits")
        },
        TestCase("classifier: gana mi última review") {
            let pr = makePR(lastCommit: 20, reviews: [review("me", .changesRequested, at: 10), review("me", .approved, at: 30)])
            try expectEqual(classify(pr), .other)
        },
        TestCase("classifier: reviews pendientes o descartadas no cuentan") {
            let pr = makePR(reviews: [review("me", .pending, at: 10), review("me", .dismissed, at: 11)])
            try expectEqual(classify(pr), .toReview)
        },
        TestCase("classifier: me vuelven a pedir review después de aprobar → para revisar") {
            let pr = makePR(lastCommit: 20, reviews: [review("me", .approved, at: 10)], requested: ["me"])
            try expectEqual(classify(pr), .toReview)
        },
        TestCase("classifier: logins sin distinguir mayúsculas") {
            let pr = makePR(author: "Juan", lastCommit: 20, reviews: [review("ME", .changesRequested, at: 10)])
            try expectEqual(classify(pr, me: "me", watching: ["JUAN"]), .updatedSinceMyReview)
        },
        TestCase("classifier: mi PR con cambios pedidos después del último commit → feedback") {
            let pr = makePR(author: "me", lastCommit: 0, reviews: [review("ana", .changesRequested, at: 5)])
            try expectEqual(classify(pr), .myFeedback)
            try expectEqual(ActionClassifier.newFeedback(pr, me: "me"), FeedbackSummary(changesRequested: true, count: 1))
        },
        TestCase("classifier: mi PR con comentario de otro después del commit → feedback") {
            let pr = makePR(author: "me", lastCommit: 0, comments: [comment("ana", at: 3), comment("leo", at: 4)])
            try expectEqual(classify(pr), .myFeedback)
            try expectEqual(ActionClassifier.newFeedback(pr, me: "me"), FeedbackSummary(changesRequested: false, count: 2))
        },
        TestCase("classifier: mi PR con feedback anterior al último commit → otros") {
            let pr = makePR(author: "me", lastCommit: 10, reviews: [review("ana", .changesRequested, at: 5)], comments: [comment("ana", at: 6)])
            try expectEqual(classify(pr), .other)
        },
        TestCase("classifier: mis propios comentarios no son feedback") {
            try expectEqual(classify(makePR(author: "me", lastCommit: 0, comments: [comment("me", at: 5)])), .other)
        },
        TestCase("classifier: feedback que respondí en un hilo sin commit → otros (espera al revisor)") {
            let pr = makePR(author: "me", lastCommit: 0, reviews: [review("ana", .changesRequested, at: 5), review("me", .commented, at: 7)])
            try expectEqual(classify(pr), .other)
            try expect(ActionClassifier.unansweredFeedback(pr, me: "me").isEmpty)
        },
        TestCase("classifier: feedback que respondí con un comentario general sin commit → otros") {
            let pr = makePR(author: "me", lastCommit: 0, comments: [comment("ana", at: 3), comment("me", at: 4)])
            try expectEqual(classify(pr), .other)
        },
        TestCase("classifier: feedback nuevo después de mi respuesta → feedback de nuevo") {
            let pr = makePR(author: "me", lastCommit: 0, reviews: [review("ana", .commented, at: 5), review("me", .commented, at: 7)],
                            comments: [comment("ana", at: 9)])
            try expectEqual(classify(pr), .myFeedback)
            try expectEqual(ActionClassifier.unansweredFeedback(pr, me: "me").count, 1)
        },
        TestCase("classifier: mi respuesta antes del feedback no lo responde") {
            let pr = makePR(author: "me", lastCommit: 0, reviews: [review("me", .commented, at: 2), review("ana", .changesRequested, at: 5)])
            try expectEqual(classify(pr), .myFeedback)
        },
        TestCase("classifier: aprobado, con cambios pedidos que respondí en un hilo → listo para mergear") {
            let pr = makePR(author: "me", lastCommit: 0, reviews: [review("leo", .approved, at: 1), review("ana", .commented, at: 5), review("me", .commented, at: 7)])
            try expect(ActionClassifier.feedbackBlockingMerge(pr, me: "me").isEmpty)
        },
        TestCase("classifier: comentarios de bots no son feedback") {
            try expectEqual(classify(makePR(author: "me", lastCommit: 0, comments: [comment("codecov", at: 5, bot: true)])), .other)
        },
        TestCase("classifier: una aprobación no es feedback") {
            let pr = makePR(author: "me", lastCommit: 0, reviews: [review("ana", .approved, at: 5)])
            try expect(ActionClassifier.newFeedback(pr, me: "me").isEmpty)
            try expectEqual(classify(pr), .readyToMerge)
        },
    ]
}
