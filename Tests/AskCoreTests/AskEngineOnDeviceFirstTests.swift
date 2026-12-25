#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import FoundationModels
import Synchronization
import Testing
@testable import AskCore

/// **The on-device model answers by default, and Private Cloud Compute only
/// when a turn needs it** (house rule 1): when the device can't serve, or
/// when a turn outgrows the device's window. Apple's "Adding server-side
/// intelligence with Private Cloud Compute": "Start with the on-device
/// model … If you determine your feature needs more reasoning capability or
/// context size, then use PCC." A photo is no reason: the on-device model
/// reads images too ("Analyzing images with multimodal prompting").
///
/// The seam lists its tiers most preferred first, as `AppleModelSeam` now
/// does, the device ahead of Private Cloud Compute.
extension AskEngineTests {
    /// Both tiers serving, in `AppleModelSeam`'s order.
    private static let deviceFirst: [AskTierState] = [.serving(.onDevice), .serving(.privateCloud)]

    /// Private Cloud Compute up, with its day's quota spent.
    private static let spentCloud = AskTierState(tier: .privateCloud, speaksLanguage: true, quotaReached: true)

    // MARK: - Which tier a turn starts on

    @Test func aQuestionGoesToTheDeviceWhenBothTiersServe() async {
        let (engine, seam, log) = makeEngine(states: Self.deviceFirst)
        seam.session(for: .onDevice).script(grounded("From the device."))
        let recording = await record(engine.ask("Which records are on vinyl?"))
        #expect(recording.answer?.text == "From the device.")
        #expect(recording.tiers == [.onDevice])
        #expect(seam.session(for: .privateCloud).prompts.withLock { $0 }.isEmpty)
        #expect(log.routings.withLock { $0 }.contains("onDevice chosen (servable: onDevice, privateCloud)"))
    }

    /// The on-device model reads photos, so a photo is no reason to ask
    /// Private Cloud Compute: it goes to the device, with the line that says
    /// so, and the label never reaches the log.
    @Test func aPhotoGoesToTheDeviceWithALineThatSaysSo() async throws {
        let (engine, seam, log) = makeEngine(states: Self.deviceFirst)
        let session = seam.session(for: .onDevice)
        session.script(grounded("That sleeve is on your shelf."))
        let recording = await record(engine.ask("Which record is this?", mode: .conversation, images: [testPhoto()]))
        #expect(recording.answer?.text == "That sleeve is on your shelf.")
        #expect(recording.tiers == [.onDevice])
        #expect(session.imageLabels.withLock { $0 } == [["Blue record sleeve"]])
        let prompt = try #require(session.prompts.withLock { $0 }.first)
        #expect(prompt.contains(AskPrompt.photoLine(label: "Blue record sleeve")))
        #expect(seam.session(for: .privateCloud).prompts.withLock { $0 }.isEmpty)
        let routings = log.routings.withLock { $0 }
        #expect(routings.contains("photo sent to onDevice"))
        #expect(!routings.contains { $0.contains("Blue record sleeve") })
    }

    /// The device can't serve: Private Cloud Compute takes the turn as the
    /// first tier that can, a photo and all.
    @Test func aDeviceThatCantServeSendsTheTurnToPrivateCloudCompute() async {
        let (engine, seam, _) = makeEngine(states: [
            .down(.onDevice, .appleIntelligenceOff), .serving(.privateCloud)
        ])
        let cloud = seam.session(for: .privateCloud)
        cloud.script(grounded("From the cloud."))
        let text = await record(engine.ask("Which records are on vinyl?"))
        #expect(text.answer?.text == "From the cloud.")
        #expect(text.tiers == [.privateCloud])

        let photo = await record(engine.ask("Which record is this?", mode: .standalone, images: [testPhoto()]))
        #expect(photo.tiers == [.privateCloud])
        #expect(cloud.imageLabels.withLock { $0 }.last == ["Blue record sleeve"])
        #expect(seam.session(for: .onDevice).prompts.withLock { $0 }.isEmpty)
    }

    /// A spent quota keeps Private Cloud Compute out of a turn's start, and
    /// the device answers, the photo with it.
    @Test func aPhotoWithTheQuotaSpentStillGoesToTheDevice() async {
        let (engine, seam, _) = makeEngine(states: [.serving(.onDevice), Self.spentCloud])
        let device = seam.session(for: .onDevice)
        device.script(grounded("From the device."))
        let recording = await record(engine.ask("Which record is this?", mode: .conversation, images: [testPhoto()]))
        #expect(recording.tiers == [.onDevice])
        #expect(device.imageLabels.withLock { $0 } == [["Blue record sleeve"]])
        #expect(seam.session(for: .privateCloud).prompts.withLock { $0 }.isEmpty)
    }

    // MARK: - Not sticky

    /// A turn Private Cloud Compute answered, because the device couldn't,
    /// leaves the thread there only while that lasts. Once the device can
    /// serve, the next question goes to it: the kept Private Cloud Compute
    /// conversation is dropped, and the device's new session is told the
    /// thread so far. The record keeps no picture (`AskExchange.prompt`), so
    /// the follow-up has the earlier answer's words, not the photo.
    @Test func aFollowUpAfterAPrivateCloudTurnGoesBackToTheDevice() async throws {
        let (engine, seam, _) = makeEngine(states: [
            .down(.onDevice, .modelNotReady), .serving(.privateCloud)
        ])
        let cloud = seam.session(for: .privateCloud)
        cloud.script(grounded("That sleeve is Kind of Blue."))
        let first = await record(engine.ask("Which record is this?", mode: .conversation, images: [testPhoto()]))
        #expect(first.tiers == [.privateCloud])
        await engine.settledWarm()

        seam.set(Self.deviceFirst)
        let device = seam.session(for: .onDevice)
        device.script(grounded("It came out in 1959."))
        let next = await record(engine.ask("When did it come out?"))
        #expect(next.answer?.text == "It came out in 1959.")
        #expect(next.tiers == [.onDevice])
        // Not continued on Private Cloud Compute: its one prompt is the first
        // question's.
        #expect(cloud.prompts.withLock { $0 }.count == 1)
        // A new session on the device, told the thread so far, with no photo.
        #expect(next.summarizedCount == 1)
        #expect(device.imageLabels.withLock { $0 } == [[]])
        let prompt = try #require(device.prompts.withLock { $0 }.first)
        #expect(prompt.contains("That sleeve is Kind of Blue."))
        #expect(!prompt.contains(AskPrompt.photoLine(label: "Blue record sleeve")))
    }

    // MARK: - The hand-over

    /// A turn the device's window can't hold goes to Private Cloud Compute,
    /// whose window is four times larger, once: "If you determine your
    /// feature needs more … context size, then use PCC." The prose the
    /// device drew is taken back, as for a hand-down, and the photo goes too.
    @Test func anOverflowOnTheDeviceHandsTheTurnOverToPrivateCloudCompute() async {
        let (engine, seam, log) = makeEngine(states: Self.deviceFirst)
        let device = seam.session(for: .onDevice)
        device.script(FakeSession.Script(
            snapshots: [.answering("Kind of Blue is")], error: AskError.contextTooLarge, toolCallsAfter: 1
        ))
        let cloud = seam.session(for: .privateCloud)
        cloud.script(grounded("From the cloud."))
        let recording = await record(engine.ask("Which record is this?", mode: .conversation, images: [testPhoto()]))
        #expect(recording.answer?.text == "From the cloud.")
        #expect(recording.tiers == [.onDevice, .privateCloud])
        #expect(recording.restarts == [.privateCloud])
        #expect(cloud.imageLabels.withLock { $0 } == [["Blue record sleeve"]])
        #expect(log.routings.withLock { $0 }.contains("onDevice outgrew its window — handing over to privateCloud"))
        // An overflow is no outage: nothing cools.
        #expect(seam.transportFailures.withLock { $0 }.isEmpty)
    }

    /// A follow-up the device's kept conversation can't hold rolls over
    /// first, on the device, and only an overflow there too hands the turn
    /// over, with the thread so far.
    @Test func aFollowUpHandsOverOnlyOnceTheRolloverOverflowsToo() async throws {
        let (engine, seam, _) = makeEngine(states: Self.deviceFirst)
        let device = seam.session(for: .onDevice)
        device.scripts([
            grounded("Rumours is on vinyl."),
            FakeSession.Script(error: AskError.contextTooLarge),
            FakeSession.Script(error: AskError.contextTooLarge)
        ])
        _ = await record(engine.ask("Which records are on vinyl?"))
        await engine.settledWarm()
        let cloud = seam.session(for: .privateCloud)
        cloud.script(grounded("Three of them."))
        let next = await record(engine.ask("How many of those are from the seventies?"))
        #expect(next.answer?.text == "Three of them.")
        #expect(next.restarts == [.onDevice, .privateCloud])
        #expect(next.tiers.last == .privateCloud)
        #expect(device.prompts.withLock { $0 }.count == 3)
        let handedOver = try #require(cloud.prompts.withLock { $0 }.first)
        #expect(handedOver.contains("Rumours is on vinyl."))
    }

    /// Nothing is handed on twice: an outage on Private Cloud Compute after a
    /// hand-over is the turn's error, and the device isn't asked again.
    @Test func anOutageAfterAHandOverIsTheTurnsError() async {
        let (engine, seam, _) = makeEngine(states: Self.deviceFirst)
        let device = seam.session(for: .onDevice)
        device.script(FakeSession.Script(error: AskError.contextTooLarge))
        seam.session(for: .privateCloud).script(FakeSession.Script(error: AskError.privateCloudUnreachable))
        let recording = await record(engine.ask("q"))
        #expect(recording.askError == .privateCloudUnreachable)
        #expect(recording.tiers == [.onDevice, .privateCloud])
        #expect(device.prompts.withLock { $0 }.count == 1)
    }

    /// With Private Cloud Compute out of reach, held, or out of quota, an
    /// overflow on the device is the turn's error, as it was.
    @Test func anOverflowWithNoServableCloudIsTheTurnsError() async {
        for cloud in [AskTierState.down(.privateCloud, .notEntitled), Self.spentCloud] {
            let (engine, seam, _) = makeEngine(states: [.serving(.onDevice), cloud])
            seam.session(for: .onDevice).script(FakeSession.Script(error: AskError.contextTooLarge))
            seam.session(for: .privateCloud).script(grounded("From the cloud."))
            let recording = await record(engine.ask("q"))
            #expect(recording.askError == .contextTooLarge, "\(cloud)")
            #expect(recording.restarts.isEmpty, "\(cloud)")
            #expect(recording.tiers == [.onDevice], "\(cloud)")
            #expect(seam.session(for: .privateCloud).prompts.withLock { $0 }.isEmpty, "\(cloud)")
        }
    }

    /// Only an overflow hands over. A refusal, an ungrounded answer, a photo
    /// the device's model can't take or a request it can't take are verdicts
    /// on the question or the request, which AskKit doesn't ask a second model
    /// to overrule.
    @Test func noOtherFailureOnTheDeviceHandsOver() async {
        let failures: [AskError] = [.refused, .photosNotSupported, .requestNotSupported, .couldNotAnswer, .couldNotReadData]
        for failure in failures {
            let (engine, seam, _) = makeEngine(states: Self.deviceFirst)
            seam.session(for: .onDevice).script(FakeSession.Script(error: failure))
            seam.session(for: .privateCloud).script(grounded("From the cloud."))
            let recording = await record(engine.ask("Which record is this?", mode: .conversation, images: [testPhoto()]))
            #expect(recording.askError == failure, "\(failure)")
            #expect(recording.restarts.isEmpty, "\(failure)")
            #expect(seam.session(for: .privateCloud).prompts.withLock { $0 }.isEmpty, "\(failure)")
        }
    }

    /// A hand-over takes back the prose the device drew only when Private
    /// Cloud Compute has the time to draw its own (`restartFloor`), as a
    /// hand-down does.
    @Test func anOverflowWithTooLittleTimeLeftKeepsWhatItDrew() async {
        let domain = FakeDomain()
        domain.deadlineOverride.set(.seconds(5))
        #expect(AskEngine<FakeDomain>.restartFloor > .seconds(5))
        let (engine, seam, log) = makeEngine(domain: domain, states: Self.deviceFirst)
        seam.session(for: .onDevice).script(FakeSession.Script(
            snapshots: [.answering("Kind of Blue is your")], error: AskError.contextTooLarge, toolCallsAfter: 1
        ))
        seam.session(for: .privateCloud).script(grounded("From the cloud."))
        let recording = await record(engine.ask("q"))
        #expect(recording.partials == ["Kind of Blue is your"])
        #expect(recording.restarts.isEmpty)
        #expect(recording.askError == .contextTooLarge)
        #expect(log.routings.withLock { $0 }.contains { $0.contains("too little time left to hand over") })
    }

    // MARK: - The predicate

    @Test func onlyAnOverflowHandsOverFromTheDeviceAndOnlyAnOutageHandsDownFromTheCloud() {
        let errors: [AskError] = [
            .modelUnavailable(.modelNotReady), .couldNotAnswer, .couldNotReadData, .ungrounded, .refused, .privateCloudUnreachable,
            .contextTooLarge, .photosNotSupported, .requestNotSupported, .quotaReached(resetDate: nil),
            .model(tag: "x"), .stopped
        ]
        for error in errors {
            #expect(askHandsOver(error, from: .onDevice) == (error == .contextTooLarge), "\(error)")
            #expect(askHandsOver(error, from: .privateCloud) == askIsTierOutage(error), "\(error)")
        }
    }
}

#endif
