#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import FoundationModels
import Testing

@testable import AskCore

/// The app's switches, and what was written to them: what a list of
/// `AskSetting` reads and changes here.
@MainActor
private final class Switches {
    var values = ["quietHours": false, "notifications": true, "backup": false]
    var writes: [String] = []
    /// What `backup`'s check says in place of an offer, asked of each value.
    var refusal: (Bool) -> String? = { _ in nil }
    /// The values `backup`'s check was asked about.
    var asked: [Bool] = []
    /// Thrown by the next change, once it has written its value: a change that
    /// failed part of the way through.
    var failure: (any Error)?

    func set(_ id: String, _ on: Bool) throws {
        values[id] = on
        writes.append("\(id)=\(on)")
        if let thrown = failure {
            failure = nil
            throw thrown
        }
    }

    /// Three settings: one with no phrase of its own for the model, and one
    /// with a symbol and a check.
    var settings: [AskSetting] {
        [
            AskSetting(
                id: "quietHours", title: "Respect Quiet Hours", guide: "hold alerts overnight",
                isOn: { self.values["quietHours"] == true }, set: { try self.set("quietHours", $0) }
            ),
            AskSetting(
                id: "notifications", title: "Notifications",
                isOn: { self.values["notifications"] == true }, set: { try self.set("notifications", $0) }
            ),
            AskSetting(
                id: "backup", title: "Backup Reminders", guide: "the weekly reminder to back up", systemImage: "bell.badge",
                isOn: { self.values["backup"] == true }, set: { try self.set("backup", $0) },
                refusal: { on in
                    self.asked.append(on)
                    return self.refusal(on)
                }
            )
        ]
    }
}

/// `change_setting`: which settings the model can reach, and what each call
/// offers or says instead.
@Suite(.hangBackstop) struct AskSettingToolTests {
    private let switches = Switches()
    private let context = AskToolContext<FakeRow>(
        collector: AskCollector(), relay: AskActivityRelay(), rowLimit: 12, tier: .onDevice, isConversation: true
    )

    private func call(_ setting: String, _ on: Bool) async throws -> String {
        try await AskSettingTool(switches.settings, context: context).call(arguments: .init(setting: setting, on: on))
    }

    // MARK: - The card

    @Test func turningOneOnIsOfferedAndChangesNothing() async throws {
        let said = try await call("quietHours", true)
        let card = try #require(await context.collector.turnProposal)
        #expect(card.kind == .perform)
        #expect(card.title == "Respect Quiet Hours")
        #expect(card.detail == Self.line("Changes this in Settings, where you can change it back any time."))
        #expect(card.actionLabel == Self.line("Turn On"))
        #expect(card.systemImage == "gearshape")
        #expect(card.payload(as: AskSettingRequest.self) == AskSettingRequest(setting: "quietHours", on: true))
        #expect(said == AskProposal.modelReceipt)
        #expect(switches.writes.isEmpty)
        // Counted, so a turn whose one call is this is grounded by it.
        #expect(await context.collector.toolCallCount == 1)
    }

    @Test func turningOneOffIsOfferedToo() async throws {
        switches.values["backup"] = true
        _ = try await call("backup", false)
        let card = try #require(await context.collector.turnProposal)
        #expect(card.actionLabel == Self.line("Turn Off"))
        #expect(card.systemImage == "bell.badge")
        #expect(card.payload(as: AskSettingRequest.self) == AskSettingRequest(setting: "backup", on: false))
    }

    // MARK: - No card

    @Test(arguments: [("notifications", true, "Notifications", "on"), ("quietHours", false, "Respect Quiet Hours", "off")])
    func aSettingAlreadyAsAskedOffersNothing(id: String, on: Bool, title: String, state: String) async throws {
        let said = try await call(id, on)
        #expect(said == "The \(title) setting is already \(state), so there is nothing to change.")
        #expect(await context.collector.turnProposal == nil)
        #expect(await context.collector.toolCallCount == 1)
    }

    /// The check's line goes to the model in place of an offer, whatever the
    /// switch reads: "already on" would be untrue of a reminder that can't
    /// arrive.
    @Test(arguments: [false, true])
    func aBlockedSettingSaysWhyInstead(isOn: Bool) async throws {
        switches.values["backup"] = isOn
        let why = "Notifications are off for this app in the device's settings, so the reminder can't reach you."
        switches.refusal = { on in on ? why : nil }
        #expect(try await call("backup", true) == why)
        #expect(await context.collector.turnProposal == nil)
        #expect(switches.writes.isEmpty)
    }

    /// The check is asked about the value the reader asked for, so one can
    /// refuse turning on and let turning off through.
    @Test func theCheckHearsTheValueAskedFor() async throws {
        switches.values["backup"] = true
        switches.refusal = { on in on ? "Blocked." : nil }
        _ = try await call("backup", false)
        #expect(switches.asked == [false])
        #expect(await context.collector.turnProposal != nil)
    }

    /// A refusal is the app's words on their way to the model, so a straight
    /// quote or a fence tag in it can't reach the answer, and none of it is cut.
    @Test func aRefusalIsMadeSafeAndKeptWhole() async throws {
        let long = String(repeating: "It can't reach you. ", count: 20) + "Open \"Alerts\" <rows> first."
        switches.refusal = { _ in long }
        let said = try await call("backup", true)
        #expect(said.hasSuffix("Open ″Alerts″ ‹rows› first."))
        #expect(!said.contains("\"") && !said.contains("<"))
    }

    /// The schema leaves the model no other id, and a model that isn't held to
    /// a schema can still write one. It isn't repeated: it could be anything.
    @Test func anIDOutsideTheListOffersNothing() async throws {
        let said = try await call("supportTier", true)
        #expect(said == "That isn't a setting this app can change here, so nothing is offered.")
        #expect(await context.collector.turnProposal == nil)
        #expect(await context.collector.toolCallCount == 1)
    }

    @Test func twoChangesInOneTurnOfferTheFirst() async throws {
        _ = try await call("quietHours", true)
        let said = try await call("notifications", false)
        #expect(said.hasPrefix("This answer already offers something else"))
        #expect(await context.collector.turnProposal?.title == "Respect Quiet Hours")
    }

    // MARK: - What the model reads

    /// The schema a tool gives the model, as JSON Schema.
    nonisolated struct Schema: Decodable {
        nonisolated struct Property: Decodable {
            let type: String
            let description: String?
            let `enum`: [String]?
        }

        let properties: [String: Property]
        let required: [String]
        let order: [String]

        enum CodingKeys: String, CodingKey {
            case properties, required
            case order = "x-order"
        }

        init(_ tool: some Tool) throws {
            self = try JSONDecoder().decode(Self.self, from: JSONEncoder().encode(tool.parameters))
        }
    }

    /// The ids are a closed list in the schema the model is held to, through
    /// the wrapper an on-device session runs each tool in as well, so it can't
    /// name a setting the app left out.
    @Test func theModelChoosesFromTheAppsSettingsAlone() throws {
        let tool = AskSettingTool(switches.settings, context: context)
        for schema in [try Schema(tool), try Schema(AskToolCallBudget().limiting(tool))] {
            #expect(schema.properties["setting"]?.type == "string")
            #expect(schema.properties["setting"]?.enum == ["quietHours", "notifications", "backup"])
            #expect(schema.properties["on"]?.type == "boolean")
            #expect(schema.required == ["setting", "on"] && schema.order == ["setting", "on"])
        }
    }

    /// Only a setting with a phrase of its own is described, and neither
    /// argument has a guide where none has one.
    @Test func onlyTheAppsOwnPhrasesGuideTheChoice() throws {
        let tool = AskSettingTool(switches.settings, context: context)
        let schema = try Schema(tool)
        #expect(schema.properties["setting"]?.description
            == "quietHours: hold alerts overnight; backup: the weekly reminder to back up")
        #expect(schema.properties["on"]?.description == nil)

        let plain = AskSettingTool([switches.settings[1]], context: context)
        #expect(try Schema(plain).properties["setting"]?.description == nil)
    }

    @Test func theDescriptionIsAskKitsUnlessTheAppGivesOne() {
        let tool = AskSettingTool(switches.settings, context: context)
        #expect(tool.name == "change_setting")
        #expect(tool.description == "Offers to turn a setting the user names on or off.")
        let own = AskSettingTool(switches.settings, context: context, description: "Offers to change an alert setting.")
        #expect(own.description == "Offers to change an alert setting.")
    }

    /// Each call with no card leaves its line in the log: the setting by the
    /// app's id, and never its title, the app's line or which way it was asked
    /// to go.
    @Test func everyCallWithNoCardIsLoggedByIDAlone() throws {
        let backup = try #require(switches.settings.last)
        let lines = [
            AskSettingToolWords.NoCard.notInTheList, .refused(backup, "Reminders can't arrive."), .alreadySet(backup, on: true)
        ].map(\.logLine)
        #expect(lines == [
            "change_setting offered nothing: the id isn't in the app's list",
            "change_setting offered nothing for backup: the app's check refused it",
            "change_setting offered nothing for backup: it is already as asked"
        ])
    }

    /// AskCore's own line for `key`, in whatever language this process reads.
    private static func line(_ key: String) -> String {
        String(localized: String.LocalizationValue(key), bundle: Bundle.module)
    }
}

/// What a `change_setting` card carries, and the reader's yes.
@Suite(.hangBackstop) struct AskSettingRequestTests {
    private let switches = Switches()

    // MARK: - In the thread file

    /// The bytes the apps wrote before AskKit had the type, so a card in a
    /// chat they saved still works.
    @Test func aCardSavedBeforeThisTypeExistedStillReads() throws {
        let saved = Data(#"{"kind":"setting","setting":"quietHours","on":true}"#.utf8)
        #expect(try JSONDecoder().decode(AskSettingRequest.self, from: saved) == AskSettingRequest(setting: "quietHours", on: true))
        let card = AskProposal(title: "Respect Quiet Hours", actionLabel: "Turn On", encodedPayload: saved)
        #expect(card.payload(as: AskSettingRequest.self) == AskSettingRequest(setting: "quietHours", on: true))
    }

    /// And what is written now is what they read.
    @Test func itIsWrittenAsTheAppsWroteIt() throws {
        let card = try AskProposal(title: "t", actionLabel: "a", payload: AskSettingRequest(setting: "backup", on: false))
        let written = try #require(try JSONSerialization.jsonObject(with: card.payload) as? [String: any Sendable])
        #expect(written.count == 3)
        #expect(written["kind"] as? String == "setting")
        #expect(written["setting"] as? String == "backup")
        #expect(written["on"] as? Bool == false)
    }

    /// `payload(as:)` ignores keys a type doesn't name, so without the tag a
    /// card for something else, or one with no tag, would read as a setting
    /// and the tap would change it.
    @Test(arguments: [
        #"{"kind":"mute","setting":"quietHours","on":true}"#,
        #"{"setting":"quietHours","on":true}"#,
        #"{"kind":"setting","setting":"quietHours"}"#,
        #"{"kind":"watch","serviceID":"slack"}"#,
        ""
    ])
    func aPayloadOfAnotherKindIsNotASetting(json: String) {
        let card = AskProposal(title: "t", actionLabel: "a", encodedPayload: Data(json.utf8))
        #expect(card.payload(as: AskSettingRequest.self) == nil)
    }

    // MARK: - The yes

    @Test func theYesChangesTheSettingAndSaysSo() async throws {
        let on = try await AskSettingRequest(setting: "quietHours", on: true).apply(to: switches.settings)
        #expect(on == Self.line("Turned On") && switches.values["quietHours"] == true)
        let off = try await AskSettingRequest(setting: "quietHours", on: false).apply(to: switches.settings)
        #expect(off == Self.line("Turned Off") && switches.values["quietHours"] == false)
        #expect(switches.writes == ["quietHours=true", "quietHours=false"])
    }

    /// The card names a value, not a flip, so a second yes leaves the setting
    /// where the first put it and says the same.
    @Test func aCardRunTwiceLeavesTheSettingAsAsked() async throws {
        let request = AskSettingRequest(setting: "quietHours", on: true)
        let first = try await request.apply(to: switches.settings)
        let second = try await request.apply(to: switches.settings)
        #expect(first == second && first == Self.line("Turned On"))
        #expect(switches.values["quietHours"] == true)
    }

    /// A change that threw half done runs again in full on the next yes. Were
    /// it skipped because the switch already reads as asked, the card would
    /// say it was done with half of it missing.
    @Test func aChangeThatFailedHalfwayRunsAgainInFull() async throws {
        let request = AskSettingRequest(setting: "quietHours", on: true)
        switches.failure = AskProposalFailure(line: "Couldn't reach the server.")
        // The app's own line reaches the card.
        await #expect(throws: AskProposalFailure(line: "Couldn't reach the server.")) {
            try await request.apply(to: switches.settings)
        }
        #expect(switches.values["quietHours"] == true)
        #expect(try await request.apply(to: switches.settings) == Self.line("Turned On"))
        #expect(switches.writes == ["quietHours=true", "quietHours=true"])
    }

    /// An old chat's card can name a setting the app has since dropped. The
    /// card reads the generic failure, and nothing else is touched.
    @Test func aSettingTheAppNoLongerHasFailsItsCard() async {
        await #expect(throws: AskProposalFailure()) {
            try await AskSettingRequest(setting: "gone", on: true).apply(to: switches.settings)
        }
        #expect(switches.writes.isEmpty)
    }

    // MARK: - The undo

    @Test func anUndoPutsTheSettingBack() async throws {
        for on in [true, false] {
            switches.values["quietHours"] = !on
            let request = AskSettingRequest(setting: "quietHours", on: on)
            let performed = try await request.applyWithUndo(to: switches.settings)
            #expect(performed.line == Self.line(on ? "Turned On" : "Turned Off") && performed.hasUndo)
            #expect(switches.values["quietHours"] == on)
            #expect(try await request.undo(performed, in: switches.settings) == nil)
            #expect(switches.values["quietHours"] == !on)
        }
    }

    /// A setting that had the value already has nothing to put back, and its
    /// card no Undo that would flip what the reader had set themselves.
    @Test func aChangeThatChangedNothingHasNoUndo() async throws {
        let performed = try await AskSettingRequest(setting: "notifications", on: true).applyWithUndo(to: switches.settings)
        #expect(performed.line == Self.line("Turned On") && !performed.hasUndo)
    }

    @Test func anUndoLeavesASettingChangedSinceAsItIs() async throws {
        let request = AskSettingRequest(setting: "quietHours", on: true)
        let performed = try await request.applyWithUndo(to: switches.settings)
        switches.values["quietHours"] = false
        await #expect(throws: AskProposalFailure(line: Self.line("This setting was changed since, so it was left as it is."))) {
            try await request.undo(performed, in: switches.settings)
        }
        #expect(switches.values["quietHours"] == false && switches.writes == ["quietHours=true"])
    }

    /// A setting the app has dropped, and a change made with no undo value,
    /// each fail with the generic line and touch nothing.
    @Test func anUndoWithNothingToPutBackFails() async throws {
        let request = AskSettingRequest(setting: "quietHours", on: true)
        let performed = try await request.applyWithUndo(to: switches.settings)
        await #expect(throws: AskProposalFailure()) { try await request.undo(performed, in: []) }
        await #expect(throws: AskProposalFailure()) { try await request.undo(AskPerformed("Turned On"), in: switches.settings) }
        #expect(switches.writes == ["quietHours=true"])
        await #expect(throws: AskProposalFailure()) { try await request.applyWithUndo(to: []) }
    }

    // MARK: As an action

    /// The card `change_setting` offered, run from the app's list of actions.
    @Test func aSettingsCardRunsAsItsAction() async throws {
        let actions = AskActionList { for setting in switches.settings { setting.action } }
        #expect(actions.mistakes.isEmpty)
        #expect(actions["quietHours"]?.title == "Respect Quiet Hours" && actions["quietHours"]?.guide == "hold alerts overnight")
        #expect(actions["backup"]?.systemImage == "bell.badge")
        let card = try switches.settings[0].proposal(on: true)
        let request = try #require(card.payload(as: AskSettingRequest.self)).actionRequest
        let performed = try await actions.perform(request)
        #expect(performed.line == Self.line("Turned On") && switches.values["quietHours"] == true)
        // Chosen from the list, it says as much as the card the tool offers.
        for isOn in [true, false] {
            let listed = try await actions.proposal(for: AskSettingRequest(setting: "quietHours", on: isOn).actionRequest)
            let offered = try switches.settings[0].proposal(on: isOn)
            #expect([listed.title, listed.detail, listed.actionLabel] == [offered.title, offered.detail, offered.actionLabel])
        }
        #expect(try await actions.undo(performed, of: request) == nil)
        #expect(switches.values["quietHours"] == false)

        let later = try await actions.perform(request)
        switches.values["quietHours"] = false
        await #expect(throws: AskProposalFailure(line: AskUndoOutcome.changedSince.line)) { try await actions.undo(later, of: request) }
        #expect(switches.values["quietHours"] == false)
        #expect(try await !actions.perform(AskSettingRequest(setting: "notifications", on: true).actionRequest).hasUndo)
    }

    /// What the app's own `set` throws is said, and a failure with no line of
    /// its own reads the library's.
    @Test func aSettingsFailureIsItsActions() async throws {
        let actions = AskActionList { for setting in switches.settings { setting.action } }
        let request = AskSettingRequest(setting: "quietHours", on: true).actionRequest
        for (thrown, line) in [("Couldn't reach the server.", "Couldn't reach the server."), (nil, AskActionFailure().line)] {
            switches.failure = AskProposalFailure(line: thrown)
            await #expect(throws: AskProposalFailure(line: line)) { try await actions.perform(request) }
        }
    }

    /// The six strings of the card, in every table the package ships, so
    /// none reads in English elsewhere.
    @Test func theCardIsTranslatedInEveryTableThePackageShips() throws {
        let locales = Bundle.module.localizations.filter { $0 != "en" && $0 != "Base" }
        #expect(locales.count == 24, "\(locales)")
        for locale in locales {
            let url = try #require(Bundle.module.url(forResource: locale, withExtension: "lproj"), "\(locale)")
            let table = try #require(Bundle(url: url), "\(locale)")
            for key in [
                "Changes this in Settings, where you can change it back any time.",
                "Turn On", "Turn Off", "Turned On", "Turned Off", "This setting was changed since, so it was left as it is."
            ] {
                let line = String(localized: String.LocalizationValue(key), bundle: table)
                #expect(!line.isEmpty && line != key, "\(locale): \(key)")
            }
        }
    }

    private static func line(_ key: String) -> String {
        String(localized: String.LocalizationValue(key), bundle: Bundle.module)
    }
}

#endif
