import Foundation
import PerchCore
import Testing

@Test func tmuxPaneIsSelectedBeforeTerminalAutomationEvenIfItTimesOut() {
    var actions: [String] = []
    let result = TmuxPaneLocator.returnToTask(
        ttyName: "ttys002",
        run: { arguments in
            actions.append(arguments.first ?? "")
            return switch arguments.first {
            case "list-panes": "/dev/ttys002\t%2\t$1\n"
            case "list-clients": "/dev/ttys009\t$1\n"
            case "display-message": "%2\t/dev/ttys002\n"
            default: ""
            }
        },
        focus: { tty in actions.append("focus \(tty)"); return false }
    )
    #expect(result.outcome == .paneSelected)
    #expect(result.paneID == "%2")
    #expect(actions == [
        "list-panes", "list-clients", "select-window", "select-pane", "display-message", "focus ttys009",
    ])
}

@Test func absentTmuxRouteFallsBackOnlyToExactDirectTTY() {
    var requested: [String] = []
    let result = TmuxPaneLocator.returnToTask(
        ttyName: "ttys002",
        run: { _ in nil },
        focus: { requested.append($0); return true }
    )
    #expect(result.outcome == .focused)
    #expect(result.paneID == nil)
    #expect(requested == ["ttys002"])
}

@Test func legacyPiStartupCannotHideEitherOfTwoConcurrentTasks() throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func canonical(_ name: String, session: String, tty: String, offset: TimeInterval) throws -> AgentEvent {
        let raw = try JSONSerialization.data(withJSONObject: [
            "hook_event_name": name, "session_id": session, "tty": tty,
        ])
        return try HookPayloadSanitizer.decodeCanonical(
            expectedProvider: .pi,
            data: HookPayloadSanitizer.sanitize(provider: .pi, rawData: raw, receivedAt: now + offset)
        )
    }
    let a = try canonical("AgentStart", session: "A", tty: "ttys002", offset: 0)
    let b = try canonical("AgentStart", session: "B", tty: "ttys008", offset: 0)
    var reducer = AgentStateReducer()
    reducer.ingest(a)
    reducer.ingest(b)

    #expect(throws: CanonicalAgentEventError.ignoredLifecycleEvent) {
        _ = try canonical("SessionStart", session: "A", tty: "ttys002", offset: 1)
    }
    let probe = try HookPayloadSanitizer.decodeCanonical(
        expectedProvider: .pi,
        data: HookPayloadSanitizer.sanitize(provider: .pi, rawData: IntegrationVerificationProbe.rawPayload(for: .pi))
    )
    #expect(IntegrationVerificationProbe.matches(probe))
    #expect(Set(AgentTaskInbox.entries(sessions: reducer.sessions, mutedSessionKeys: [])
        .compactMap(\.resumeURL)) == ["perch-tty://ttys002", "perch-tty://ttys008"])

    let heartbeat = try canonical("AgentHeartbeat", session: "B", tty: "ttys008", offset: 30)
    reducer.ingest(heartbeat)
    reducer.ingest(try canonical("SessionShutdown", session: "A", tty: "ttys002", offset: 31))
    let remaining = try #require(AgentTaskInbox.entries(
        sessions: reducer.sessions, mutedSessionKeys: []
    ).first)
    #expect(remaining.key.sessionID == b.sessionID)
    #expect(remaining.phase == .working)
    #expect(remaining.updatedAt == now + 30)
}

@Test func tmuxNeverReportsFocusAfterASelectionFailureOrWrongActivePane() {
    let route = TmuxPaneLocator.Route(
        paneID: "%2", sessionID: "$1", clientTTYName: "ttys009"
    )
    for failedCommand in ["select-window", "select-pane", "display-message"] {
        var askedToFocus = false
        let outcome = TmuxPaneLocator.returnToPane(
            route: route,
            expectedTTY: "ttys002",
            run: { arguments in
                if arguments.first == failedCommand { return nil }
                return ""
            },
            focus: { _ in askedToFocus = true; return true }
        )
        #expect(outcome == .notLocated)
        #expect(!askedToFocus)
    }
    for confirmation in ["%1\t/dev/ttys001\n", "%2\t/dev/ttys001\n"] {
        let outcome = TmuxPaneLocator.returnToPane(
            route: route,
            expectedTTY: "ttys002",
            run: { $0.first == "display-message" ? confirmation : "" },
            focus: { _ in Issue.record("must not focus a different task"); return true }
        )
        #expect(outcome == .notLocated)
    }
}

@Test func tmuxSeparatesExactFocusFromPaneSelection() {
    for (client, canFocus, expected): (String?, Bool, TmuxPaneLocator.ReturnOutcome) in [
        ("ttys009", true, .focused),
        ("ttys009", false, .paneSelected),
        (nil, true, .paneSelected),
    ] {
        var requestedClients: [String] = []
        let outcome = TmuxPaneLocator.returnToPane(
            route: .init(paneID: "%2", sessionID: "$1", clientTTYName: client),
            expectedTTY: "ttys002",
            run: { $0.first == "display-message" ? "%2\t/dev/ttys002\n" : "" },
            focus: { requestedClients.append($0); return canFocus }
        )
        #expect(outcome == expected)
        #expect(requestedClients == (client.map { [$0] } ?? []))
    }
}

@Test func uncheckedIntegrationCanBeCheckedAndProbeIsNotARealTask() {
    func stage(checking: Bool = false, probed: Bool = false, realTask: Bool = false)
        -> IntegrationConnectionStage {
        IntegrationConnectionPolicy.stage(
            receiverReady: true,
            signals: .init(
                isInstalled: true, isChecking: checking, checkFailed: false,
                relayVerified: probed, lifecycleConnected: realTask
            )
        )
    }
    #expect(stage() == .readyToCheck)
    #expect(stage(checking: true) == .checking)
    #expect(stage(probed: true) == .awaitingRealState)
    #expect(stage(probed: true, realTask: true) == .live)
    #expect(IntegrationConnectionPolicy.overallStage(
        receiverReady: true, providerStages: [.live, .readyToCheck]
    ) == .readyToCheck)
}
