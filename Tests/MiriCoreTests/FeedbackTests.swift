import Foundation
import Testing

@testable import MiriCore

struct FeedbackTests {
    @Test func feedbackEmailAddressesSupportWithSubjectPrefix() throws {
        let components = try #require(URLComponents(url: Feedback.email, resolvingAgainstBaseURL: false))
        #expect(components.scheme == "mailto")
        #expect(components.path == "support@miriwm.app")
        #expect(components.queryItems == [URLQueryItem(name: "subject", value: "Feedback: ")])
    }

    @Test func bugReportAddressesSupportWithSubjectPrefix() throws {
        let components = try #require(URLComponents(url: Feedback.bugReport, resolvingAgainstBaseURL: false))
        #expect(components.scheme == "mailto")
        #expect(components.path == "support@miriwm.app")
        #expect(components.queryItems == [URLQueryItem(name: "subject", value: "Bug Report: ")])
    }

    @Test func licenseHelpAddressesSupportWithSubjectPrefix() throws {
        let components = try #require(URLComponents(url: Feedback.licenseHelp, resolvingAgainstBaseURL: false))
        #expect(components.scheme == "mailto")
        #expect(components.path == "support@miriwm.app")
        #expect(components.queryItems == [URLQueryItem(name: "subject", value: "License Help: ")])
    }
}
