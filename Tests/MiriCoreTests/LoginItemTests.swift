import MiriCore
import Testing

@Suite("LoginItemPolicy")
struct LoginItemTests {
    @Test func `outside Applications takes no service action`() {
        for enabled in [false, true] {
            for status in LoginItemServiceStatus.allCases {
                #expect(
                    LoginItemPolicy.action(enabled: enabled, inApplicationsFolder: false, status: status) == .none)
            }
        }
    }

    @Test func `enabled preference registers only unregistered or missing items`() {
        #expect(LoginItemPolicy.action(enabled: true, inApplicationsFolder: true, status: .notRegistered) == .register)
        #expect(LoginItemPolicy.action(enabled: true, inApplicationsFolder: true, status: .notFound) == .register)
        #expect(LoginItemPolicy.action(enabled: true, inApplicationsFolder: true, status: .enabled) == .none)
        #expect(LoginItemPolicy.action(enabled: true, inApplicationsFolder: true, status: .requiresApproval) == .none)
    }

    @Test func `disabled preference unregisters both enabled and requiresApproval items`() {
        #expect(LoginItemPolicy.action(enabled: false, inApplicationsFolder: true, status: .enabled) == .unregister)
        #expect(
            LoginItemPolicy.action(enabled: false, inApplicationsFolder: true, status: .requiresApproval)
                == .unregister)
        #expect(LoginItemPolicy.action(enabled: false, inApplicationsFolder: true, status: .notRegistered) == .none)
        #expect(LoginItemPolicy.action(enabled: false, inApplicationsFolder: true, status: .notFound) == .none)
    }

    @Test func `notice reports when Miri will not start at login and offers Login Items`() {
        let approval = LoginItemPolicy.notice(enabled: true, inApplicationsFolder: true, status: .requiresApproval)
        if case .needsLoginItems(let message) = approval {
            #expect(message.contains("will not start at login"))
            #expect(message.contains("Login Items"))
        } else {
            Issue.record("Expected needsLoginItems notice for requiresApproval, got \(String(describing: approval))")
        }

        for status in [LoginItemServiceStatus.notRegistered, .notFound] {
            let notice = LoginItemPolicy.notice(enabled: true, inApplicationsFolder: true, status: status)
            if case .needsLoginItems(let message) = notice {
                #expect(message.contains("will not start at login"))
                #expect(message.contains("Login Items"))
            } else {
                Issue.record("Expected needsLoginItems notice for \(status), got \(String(describing: notice))")
            }
        }
    }

    @Test func `registration failure keeps needsLoginItems notice and includes error detail`() {
        for status in [LoginItemServiceStatus.notRegistered, .notFound] {
            let notice = LoginItemPolicy.notice(
                enabled: true, inApplicationsFolder: true, status: status, failure: "Operation not permitted")
            if case .needsLoginItems(let message) = notice {
                #expect(message.contains("will not start at login"))
                #expect(message.contains("Login Items"))
                #expect(message.contains("Operation not permitted"))
            } else {
                Issue.record(
                    "Expected needsLoginItems notice for \(status) with failure, got \(String(describing: notice))")
            }
        }
    }

    @Test func `disabled preference with enabled service warns and offers Login Items`() {
        let refreshNotice = LoginItemPolicy.notice(enabled: false, inApplicationsFolder: true, status: .enabled)
        if case .needsLoginItems(let message) = refreshNotice {
            #expect(message.contains("still set to start at login"))
            #expect(message.contains("Login Items"))
        } else {
            Issue.record("Expected needsLoginItems notice, got \(String(describing: refreshNotice))")
        }

        let failedNotice = LoginItemPolicy.notice(
            enabled: false, inApplicationsFolder: true, status: .enabled, failure: "Operation not permitted")
        if case .needsLoginItems(let message) = failedNotice {
            #expect(message.contains("still set to start at login"))
            #expect(message.contains("Operation not permitted"))
        } else {
            Issue.record("Expected needsLoginItems notice with failure, got \(String(describing: failedNotice))")
        }
    }

    @Test func `notice is nil when enabled in Applications or when preference is off and not enabled`() {
        #expect(LoginItemPolicy.notice(enabled: true, inApplicationsFolder: true, status: .enabled) == nil)
        for status in [LoginItemServiceStatus.notRegistered, .notFound, .requiresApproval] {
            #expect(LoginItemPolicy.notice(enabled: false, inApplicationsFolder: true, status: status) == nil)
        }
        for status in LoginItemServiceStatus.allCases {
            #expect(LoginItemPolicy.notice(enabled: false, inApplicationsFolder: false, status: status) == nil)
        }
    }

    @Test func `notice prompts to move Miri when enabled outside Applications`() {
        let notice = LoginItemPolicy.notice(enabled: true, inApplicationsFolder: false, status: .notRegistered)
        if case .notInApplications(let message) = notice {
            #expect(message.contains("Applications"))
        } else {
            Issue.record("Expected notInApplications notice, got \(String(describing: notice))")
        }
    }

    @Test func `unregister failure on requiresApproval reports failure notice`() {
        let notice = LoginItemPolicy.notice(
            enabled: false, inApplicationsFolder: true, status: .requiresApproval, failure: "Operation not permitted")
        if case .failed(let message) = notice {
            #expect(message.contains("Operation not permitted"))
        } else {
            Issue.record("Expected failed notice, got \(String(describing: notice))")
        }
    }
}
