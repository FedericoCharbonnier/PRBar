// Sources/PRBarTests/JiraClientTests.swift
import Foundation
import PRBarCore

private func creds() -> JiraCredentials {
    JiraCredentials(site: "acme.atlassian.net", email: "me@acme.com", token: "tok")
}

enum JiraClientTests {
    static let cases: [TestCase] = [
        TestCase("jira client: issue status uses Basic auth and parses name") {
            let transport = FakeTransport([(200, [:], #"{"fields":{"status":{"name":"Code Review"}}}"#)])
            let status = try await JiraClient(transport: transport).issueStatus(key: "TIME-1", credentials: creds())
            try expectEqual(status, "Code Review")
            let request = transport.requests[0]
            try expectEqual(request.url?.absoluteString, "https://acme.atlassian.net/rest/api/3/issue/TIME-1?fields=status")
            // Basic base64("me@acme.com:tok")
            let expected = "Basic " + Data("me@acme.com:tok".utf8).base64EncodedString()
            try expectEqual(request.value(forHTTPHeaderField: "Authorization"), expected)
        },
        TestCase("jira client: transitions parse id by target status name") {
            let body = #"{"transitions":[{"id":"31","to":{"name":"In Staging"}},{"id":"21","to":{"name":"Code Review"}}]}"#
            let transport = FakeTransport([(200, [:], body)])
            let id = try await JiraClient(transport: transport).transitionID(key: "TIME-1", toStatus: "In Staging", credentials: creds())
            try expectEqual(id, "31")
        },
        TestCase("jira client: missing transition → PRBarError.jira") {
            let transport = FakeTransport([(200, [:], #"{"transitions":[{"id":"21","to":{"name":"Code Review"}}]}"#)])
            let error = try await expectThrows {
                _ = try await JiraClient(transport: transport).transitionID(key: "TIME-1", toStatus: "In Staging", credentials: creds())
            }
            try expect(error as? PRBarError == .jira("no transition to In Staging"))
        },
        TestCase("jira client: perform transition posts the id") {
            let transport = FakeTransport([(204, [:], "")])
            try await JiraClient(transport: transport).performTransition(key: "TIME-1", transitionID: "31", credentials: creds())
            let request = transport.requests[0]
            try expectEqual(request.httpMethod, "POST")
            try expectEqual(request.url?.absoluteString, "https://acme.atlassian.net/rest/api/3/issue/TIME-1/transitions")
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            try expectEqual((body?["transition"] as? [String: Any])?["id"] as? String, "31")
        },
        TestCase("jira client: 401 → PRBarError.http") {
            let transport = FakeTransport([(401, [:], "nope")])
            let error = try await expectThrows {
                _ = try await JiraClient(transport: transport).issueStatus(key: "TIME-1", credentials: creds())
            }
            try expect(error as? PRBarError == .http(status: 401, message: "Jira issue/TIME-1"))
        },
    ]
}
