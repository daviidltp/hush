import Foundation
import Testing
@testable import BovedaCore

@Suite struct AgentTabsTests {
    let entry = UUID()
    let vault = URL(fileURLWithPath: "/synthetic.kdbx")
    let target = AgentTabs.Destination(connection: UUID(), client: "browser", tabID: 7)

    @Test func onlyTheBoundAgentAndLoginCanUseTheTabUntilExpiry() {
        var tabs = AgentTabs()
        let start = ContinuousClock.now
        let token = tabs.reserve(agent: "a", vault: vault, entry: entry, now: start)
        let tab = "hush:" + token
        #expect(tabs.destination(for: tab, agent: "a", vault: vault, entry: entry) == nil)
        #expect(tabs.bind("unknown", to: target) == false)
        #expect(tabs.bind(token, to: target) == true)
        #expect(tabs.destination(for: tab, agent: "a", vault: vault, entry: entry) == target)
        #expect(tabs.destination(for: "7", agent: "a", vault: vault, entry: entry) == nil)
        #expect(tabs.destination(for: tab, agent: "b", vault: vault, entry: entry) == nil)
        #expect(tabs.destination(for: tab, agent: "a", vault: vault.appendingPathComponent("other"), entry: entry) == nil)
        #expect(tabs.destination(for: tab, agent: "a", vault: vault, entry: UUID()) == nil)
        #expect(tabs.destination(for: tab, agent: "a", vault: vault, entry: entry, now: start + .seconds(300)) == nil)
        #expect(tabs.destination(for: tab, agent: "a", vault: vault, entry: entry,
                                 now: start + .seconds(285), minimumRemaining: .seconds(15)) == nil)
        #expect(tabs.bind(token, to: target, now: start + .seconds(301)) == false)
    }

    @Test func competingBrowsersWithTheSameTabNumberInvalidateTheReservation() {
        var tabs = AgentTabs()
        let token = tabs.reserve(agent: "a", vault: vault, entry: entry)
        #expect(tabs.bind(token, to: target) == true)
        #expect(tabs.bind(token, to: .init(connection: UUID(), client: target.client, tabID: target.tabID)) == false)
        #expect(tabs.destination(for: "hush:" + token, agent: "a", vault: vault, entry: entry) == nil)
        #expect(tabs.bind(token, to: target) == false)
    }

    @Test func reservingTheTabAgainRevokesTheOldHandle() {
        var tabs = AgentTabs()
        let first = tabs.reserve(agent: "a", vault: vault, entry: entry)
        let second = tabs.reserve(agent: "b", vault: vault, entry: entry)
        #expect(tabs.bind(first, to: target) == true)
        #expect(tabs.bind(second, to: target) == true)
        #expect(tabs.destination(for: "hush:" + first, agent: "a", vault: vault, entry: entry) == nil)
        #expect(tabs.destination(for: "hush:" + second, agent: "b", vault: vault, entry: entry) == target)
    }

    @Test func bothDocumentsMustBelongToTheEntry() {
        let top: [String: Any] = ["frameId": 0, "document": "main", "origin": "https://example.test"]
        let form: [String: Any] = ["frameId": 7, "document": "sub", "origin": "https://login.example.test", "password": true]
        func choose(_ frames: [[String: Any]]) -> AgentTabs.Choice {
            AgentTabs.choose(frames) { $0 == "https://example.test" || $0 == "https://login.example.test" }
        }
        let wrong = ["origin": "https://other.test"]
        #expect(choose([form]) == .refuse("no-page"))
        #expect(choose([top, top, form]) == .refuse("no-page"))
        #expect(choose([top]) == .refuse("no-field"))
        #expect(choose([top.merging(wrong) { $1 }, form]) == .refuse("wrong-site-other.test"))
        #expect(choose([top, form.merging(wrong) { $1 }]) == .refuse("wrong-frame-other.test"))
        #expect(choose([form, top]) == .fill(top: AgentTabs.Frame(top)!, frame: AgentTabs.Frame(form)!))
    }
}
