import Foundation
import Testing

@testable import MiriCore

struct FeedbackTests {
    @Test func feedbackLinksOpenSupportEmailWithoutPreFilledBody() throws {
        let urls = [Feedback.email, Feedback.bugReport, Feedback.licenseHelp]
        var subjects: Set<String> = []
        for url in urls {
            let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
            #expect(components.scheme == "mailto")
            #expect(components.path == "support@miriwm.app")
            let queryItems = components.queryItems ?? []
            #expect(!queryItems.contains { $0.name.lowercased() == "body" })
            let subject = try #require(queryItems.first { $0.name == "subject" }?.value)
            #expect(!subject.trimmingCharacters(in: .whitespaces).isEmpty)
            subjects.insert(subject)
        }
        #expect(subjects.count == urls.count)
    }
}
