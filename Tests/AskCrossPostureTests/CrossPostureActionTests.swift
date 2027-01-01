import AskActions
import AskActionsTesting
import AskCore
import Foundation
import Synchronization
import Testing

/// AskActions' public API from a target with none of its settings, and none of
/// it on the main actor: LibraryActions.swift calls it from there.
@Suite struct CrossPostureActionTests {
    /// An app's own id type.
    private struct ShelfID: AskThingID, Codable {
        let number: Int
        var thingID: String { String(number) }

        init(number: Int) { self.number = number }
        init?(thingID: String) {
            guard let number = Int(thingID) else { return nil }
            self.number = number
        }
    }

    private enum Order: Int, CaseIterable, Codable { case title, author }

    private struct Placing: Codable, Equatable {
        let shelf: Int
        let order: Order
    }

    /// A store behind a lock, which no actor owns.
    private final class Store: Sendable {
        let placing = Mutex(Placing(shelf: 1, order: .title))
    }

    private static func place(_ store: Store) -> AskAction<(ShelfID, Order), AskRewrite<Placing>> {
        AskAction(
            id: "place", title: "Place", detail: "Moves it.", guide: "move a book", systemImage: "books.vertical",
            isConfirmedFirst: true,
            needs: .all(
                .thing("shelf", named: "to").refusing { (shelf: ShelfID) in shelf.number > 9 ? "There are nine." : nil },
                .choice("order", Order.allCases) { "\($0)" }
            ),
            summary: { shelf, _ in "Place on \(shelf.number)" },
            button: { _, order in "Place by \(order)" },
            consequence: { shelf, _ in shelf.number == 1 ? nil : "Moves it to \(shelf.number)." },
            refusal: { input in input?.0.number == 0 ? "There is no shelf 0." : nil },
            change: { shelf, order in
                let after = Placing(shelf: shelf.number, order: order)
                let before = store.placing.withLock { placing in
                    defer { placing = after }
                    return placing
                }
                return before == after ? .unchanged("It's there.") : .changed("Placed.", undo: AskRewrite(before: before, after: after))
            },
            undo: { (placed: AskRewrite<Placing>) in store.placing.withLock { now in placed.putBack(over: now) { now = $0 } } }
        )
    }

    @Test func anActionIsReadRunAndUndoneOffTheMainActor() async throws {
        let store = Store(), place = Self.place(store)
        let list = AskActionList { place }
        let action = try #require(list["place"])
        #expect(list.actions.map(\.id) == ["place"])
        #expect(list.mistakes.isEmpty)
        #expect((action.title, action.detail, action.guide) == ("Place", "Moves it.", "move a book"))
        #expect((action.systemImage, action.isConfirmedFirst, action.needsApp) == ("books.vertical", true, false))
        #expect(action.opens == nil)
        #expect(action.needs.map(\.name) == ["to", "order"])
        #expect(action.needs.first?.kind == .thing("shelf"))
        #expect(action.needs.first?.isOptional == false)
        guard case .choice(let choices) = action.needs.last?.kind else { return #expect(Bool(false)) }
        #expect(choices.map(\.id) == ["0", "1"])
        #expect(choices.map(\.title) == ["title", "author"])

        // As code that fills in the needs by name writes one.
        let request = AskActionRequest(action: "place", values: ["to": .text("2"), "order": .text("1")])
        #expect(request == place.request(ShelfID(number: 2), .author))
        #expect(request.action == "place")
        #expect(place.input(of: request)?.1 == .author)
        #expect(await list.offered().count == 1)
        #expect(await list.summary(of: request) == "Place on 2")
        #expect(await list.button(of: request) == "Place by author")
        #expect(await list.consequence(of: request) == "Moves it to 2.")
        #expect(await list.consequence(of: place.request(ShelfID(number: 1), .author)) == "Moves it.")
        #expect(await list.refusal(of: place.request(ShelfID(number: 0), .title))?.reason == .refused)
        #expect(await place.refusal(knowing: ShelfID(number: 10))?.line == "There are nine.")
        #expect(await list.refusal(knowing: AskActionRequest(action: "place", values: ["to": .text("10")]))?.line == "There are nine.")

        let done = try await list.run(request)
        let undo = try #require(done.undo)
        #expect(done.line == "Placed.")
        #expect(undo.value.count <= AskActionUndo.maxBytes)
        #expect(await list.undo(AskActionUndo(action: undo.action, value: undo.value)) == .undone)
        #expect(store.placing.withLock(\.self) == Placing(shelf: 1, order: .title))
        #expect(await list.undo(undo).line?.isEmpty == false)
    }

    @Test func severalOfAListAreReadOffTheMainActor() throws {
        let action = AskAction<[Order], Never>(
            id: "orders", title: "Orders", systemImage: "list.bullet", needs: .choices("orders", Order.allCases) { "\($0)" }, opens: .page
        )
        guard case .choices(let choices) = action.needs.first?.kind else { return #expect(Bool(false)) }
        #expect(choices.map(\.title) == ["title", "author"])
        #expect(action.input(of: action.request([.author, .title])) == [.title, .author])
    }

    @Test func anActionGoesOnACard() async throws {
        let store = Store(), place = Self.place(store)
        let list = AskActionList { place }
        let card = try await list.proposal(for: place.request(ShelfID(number: 2), .author))
        let performed = try await list.perform(card)
        #expect(performed.hasUndo)
        #expect(card.actionLabel == "Place by author" && card.detail == "Moves it to 2.")
        #expect(AskPerformed.maxUndoBytes >= AskActionUndo.maxBytes)
        #expect(try await list.undo(performed, of: card) == nil)
        #expect(AskPerformed(AskActionDone("Seen.")).line == "Seen.")
        // The same for a request read from another payload.
        let request = place.request(ShelfID(number: 3), .title)
        #expect(try await list.undo(list.perform(request), of: request) == nil)
    }

    /// What a list to choose from needs of an action, built and read off the
    /// main actor: its section, the things to list, and where its form starts.
    @Test func aListToChooseFromIsBuiltOffTheMainActor() async throws {
        let store = Store(), shelves = [AskThing("1", "Top"), AskThing("2", "Top Left")]
        let one = AskNeed<String>.thing("shelf").listed { shelves }, several = AskNeed<[ShelfID]>.things("shelves", upTo: 3)
        let need = try #require(one.parts.first)
        #expect(need.canBeListed && !need.canBeFound)
        #expect(await need.things() == shelves)
        #expect(need.takes(.text("1")) && !need.takes(.flag(true)))
        #expect(await several.listed { shelves }.parts.first?.things() == shelves)
        let found = [one.found(among: { shelves }).parts.first, several.found(among: { shelves }).parts.first]
        #expect(found.allSatisfy { $0?.canBeFound == true && $0?.canBeListed == true })

        let place = Self.place(store).startingFrom { _ in store.placing.withLock(\.order) }
        let list = AskActionList { AskActionSection("Shelves") { place } }
        #expect(await list.valuesNow(for: AskActionRequest(action: "place", values: ["to": .text("2")])) == ["order": .text("0")])
        #expect(list.sections.map(\.title) == ["Shelves"] && list.sections.first?.actions.map(\.id) == ["place"])
        #expect(list.actions.first?.section == "Shelves")
        let hours = AskAction<AskHours, Never>(id: "hours", title: "Hours", systemImage: "moon", needs: .hours("quiet"), opens: .page)
            .startingFrom { AskHours("00:00-01:00") }
        #expect(await AskActionList { hours }.valuesNow(for: AskActionRequest(action: "hours")).keys.map(\.self) == ["quiet"])
        let three = AskAction<(String, String, Int), Never>(
            id: "three", title: "Three", systemImage: "3.circle",
            needs: .all(.thing("shelf"), .text("label"), .number("row", in: 1...9)), opens: .sheet
        ).startingFrom { shelf in (shelf, 2) }.offering("label") { shelf in [AskChoice(shelf, "Top")] }
        #expect(await AskActionList { three }.choicesNow(for: AskActionRequest(action: "three", values: ["shelf": .text("7")]))
            == ["label": [AskChoice("7", "Top")]])
        #expect(await AskActionList { three }.valuesNow(for: AskActionRequest(action: "three", values: ["shelf": .text("7")]))
            == ["label": .text("7"), "row": .number(2)])
    }

    /// What a form starts from once two values are chosen, and what is only
    /// suggested, in each shape a suggestion takes.
    @Test func whatAFormStartsFromIsReadOffTheMainActor() async {
        let edit = AskAction<(String, String, Int?), Never>(
            id: "edit", title: "Edit", systemImage: "pencil",
            needs: .all(.thing("shelf"), .text("side"), .optional(.number("row", in: 1...9))), opens: .sheet
        )
        let request = AskActionRequest(action: "edit", values: ["shelf": .text("7"), "side": .text("left")])
        #expect(await AskActionList { edit.startingFrom { (shelf: String, _: String) in Int(shelf) } }.valuesNow(for: request) == ["row": .number(7)])
        #expect(await AskActionList { edit.suggesting { (shelf: String, _: String) in Int(shelf) } }.valuesSuggested(for: request) == ["row": .number(7)])
        #expect(await AskActionList { edit.suggesting { (shelf: String) in (shelf, 2) } }.valuesSuggested(for: request)
            == ["side": .text("7"), "row": .number(2)])
        let place = Self.place(Store()).suggesting { _ in Order.allCases.first }
        #expect(await AskActionList { place }.valuesSuggested(for: AskActionRequest(action: "place", values: ["to": .text("2")])) == ["order": .text("0")])
        let hours = AskAction<AskHours, Never>(id: "hours", title: "Hours", systemImage: "moon", needs: .hours("quiet"), opens: .page)
            .suggesting { AskHours("00:00-01:00") }
        #expect(await AskActionList { hours }.valuesSuggested(for: AskActionRequest(action: "hours")).keys.map(\.self) == ["quiet"])
    }

    /// What a chat needs of an action, built and read off the main actor: how
    /// its things are found, what is asked for a value, and what it can't do.
    @Test func aChatsActionsAreBuiltOffTheMainActor() async {
        let shelves = [AskThing(ShelfID(number: 1), "Top", detail: "Hall"), AskThing("2", "Top Left")]
        let need = AskNeed<[ShelfID]>.things("shelf", upTo: 3).found { words in words.matches(among: shelves) }.asking("Which shelf?")
        #expect(need.parts.map(\.question) == ["Which shelf?"] && need.parts.first?.canBeFound == true)
        #expect(await need.parts.first?.things(for: AskThingWords("the top left", in: "Dust the top left")).map(\.id) == ["2"])
        #expect(shelves.first?.title == "Top" && shelves.first?.detail == "Hall" && shelves.first?.id == "1")
        #expect(AskNeed<ShelfID>.thing("shelf").found { _ in shelves }.parts.first?.canBeFound == true)
        #expect(AskNeed<Bool>.onOff().parts.first?.canBeFound == false)

        let words = AskThingWords("Top", in: "Dust Top")
        #expect(words.name == "Top" && words.request == "Dust Top" && words.matches(among: shelves).map(\.id) == ["1"])
        var called = AskCalledThing(shelves[0], others: ["Oak"], isWanted: false)
        (called.thing, called.others, called.isWanted) = (shelves[0], called.others + ["Hall"], true)
        #expect(Set([called, AskCalledThing(shelves[1])]).count == 2 && AskThingWords.telling(in: "the oak shelf") == ["shelf"])
        #expect(AskThingWords("the hall shelf", in: "Dust the hall shelf").matches(among: [called, AskCalledThing(shelves[1])]).map(\.id) == ["1"])
        let chat = AskChatActions(AskActionList { Self.place(Store()) }, uncovered: [AskUncoveredAction("sell", guide: "sell a shelf", line: "No.")])
        #expect(chat.list.actions.count == 1 && chat.uncovered.first?.id == "sell")
        #expect(chat.uncovered.first?.guide == "sell a shelf" && chat.uncovered.first?.line == "No.")
        let found = AskUncoveredAction.answeredInChat("find", guide: "find a shelf")
        #expect(found.id == "find" && found.guide == "find a shelf" && found.line == nil && found.isAnsweredInChat && chat.uncovered.first?.isAnsweredInChat == false)
        #expect(chat.readsOrders == .always)
        #expect(chat.words.actions.map(\.id) == ["place"])
        let named = Self.place(Store()).known(as: "put")
        let fewer = AskChatActions(chat.list, inWords: AskActionList { AskActionSection("Shelves", guide: "where a shelf goes") { named } })
        #expect(fewer.list.actions.map(\.name) == ["place"] && fewer.words.actions.map(\.name) == ["put"])
        #expect(fewer.words.sections.map(\.guide) == ["where a shelf goes"])
        #expect(named.id == "place" && AskActionList { named }.actions.map(\.name) == ["put"])
        let spoken = AskActionList { chat.list.actions.map { $0.known(as: "put", guide: "put a shelf somewhere") } }.actions.first
        #expect(spoken?.id == "place" && spoken?.name == "put" && spoken?.guide == "put a shelf somewhere")
        let page = AskAction<ShelfID, Never>(id: "page", title: "Open", systemImage: "book", needs: .thing("shelf"), opens: .page).openingOneItem()
        #expect(AskActionList { [page.erased.known(as: "open").openingOneItem()] }.mistakes.isEmpty)
        let some = AskChatActions(chat.list, readsOrders: .in("en", "de"))
        #expect(some.readsOrders == .in([Locale.Language(identifier: "en"), Locale.Language(identifier: "de")]) && some.readsOrders != .never)
        #expect(!some.goesAndLooks && !some.writesDown)
        let keeper = AskChatActions(chat.list, goesAndLooks: true, writesDown: true)
        #expect(keeper.goesAndLooks && keeper.writesDown)
        let titled = AskChatActions(AskActionList { Self.place(Store()).titled { "Put \($0) away" } }, readsTitles: true)
        #expect(titled.readsTitles && !keeper.readsTitles && titled.list.mistakes.isEmpty)
        #expect(AskChatActions(chat.list, readsSeveral: true).readsSeveral && !chat.readsSeveral)
    }

    /// What a request is held against beside a card's own title, for an action's
    /// value and for a switch.
    @Test func aTitleHasAPlaceForAValue() {
        let rest = AskAction<(String, Duration), Never>(
            id: "rest", title: "Rest", systemImage: "moon", needs: .all(.thing("shelf"), .length("for", in: .seconds(60) ... .seconds(3_600))), opens: .page
        )
        let sort = AskAction<Order, Never>(id: "sort", title: "Sort", systemImage: "arrow.up", needs: .choice("by", Order.allCases) { "\($0)" }, opens: .page)
        let lights = AskAction<Bool, Never>(id: "lights", title: "Lights", systemImage: "lightbulb", needs: .onOff(), opens: .page)
        let pick = AskSetting(id: "pick", title: "Daily Pick", isOn: { false }, set: { _ in }).titled(on: "Turn on the daily pick", off: "Turn it off")
        let list = AskActionList {
            rest.titled { "Rest \($0)" }.titled { "Rest \($0) for \($1)" }
            sort.titled { "Sort by \($0)" }.titled { "Order by \($0)" }
            lights.titled(on: "Lights on", off: "Lights off").titled(on: "Light it up", off: "Turn the lights off")
            pick.action
        }
        #expect(list.mistakes.isEmpty && list.actions.map(\.id) == ["rest", "sort", "lights", "pick"])
        #expect(AskActionList { lights.titled(on: "Lights on", off: "Lights off"); pick.titled(on: "lights on", off: "Dark").action }.mistakes.count == 1)
    }

    @Test func aSettingIsAnAction() async throws {
        let isOn = Mutex(false)
        let setting = AskSetting(
            id: "pick", title: "Daily Pick", isOn: { isOn.withLock(\.self) }, set: { on in isOn.withLock { $0 = on } })
        let action: AskAction<Bool, AskRewrite<Bool>> = setting.action
        let request = AskSettingRequest(setting: "pick", on: true).actionRequest
        #expect(request == action.request(true))
        let done = try await AskActionList { action }.run(request)
        #expect(isOn.withLock { $0 })
        #expect(done.undo != nil)
        let refused = AskActionList { action.refusing { on in on == true ? "Alerts are off." : nil } }
        #expect(await refused.refusal(of: request)?.line == "Alerts are off.")
        #expect(await refused.refusal(of: action.request(false)) == nil)
        #expect(AskActionFailure().reason == .failed)
    }

    @Test func everyKindOfNeedIsWrittenAndRead() async throws {
        let day = try #require(AskDay(year: 2027, month: 1, day: 3)), time = try #require(AskClockTime(hour: 7, minute: 30))
        #expect(AskDay(day.description) == day)
        #expect((day.year, day.month, day.day) == (2_027, 1, 3))
        #expect(day.start(in: .gmt).map { AskDay($0, in: .gmt) } == day)
        #expect((time.hour, time.minute, time.description) == (7, 30, "07:30"))
        let hours = AskHours(from: time, until: time)
        #expect(AskHours(hours.description) == hours)
        #expect(hours.from == hours.until)

        let need = AskNeed<((Bool, Int, Double), (AskDay, AskClockTime, AskHours), ([ShelfID], String?))>.all(
            .all(.onOff(), .number("count", in: 1...3), .number("size", in: 0...1)),
            .all(.day("day"), .time("time"), .hours("hours")),
            .all(.things("shelf", named: "shelves", upTo: 2), .optional(.text("note", upTo: 10)))
        )
        #expect(need.parts.map(\.kind) == [
            .onOff, .number(1...3, isWhole: true), .number(0...1, isWhole: false), .day, .time, .hours,
            .things("shelf", upTo: 2), .text(upTo: 10)
        ])
        let person = AskNeed<String>.line("owner", naming: "person", upTo: 10).parts.first
        #expect(person?.isOneLine == true && person?.kind == .text(upTo: 10) && person != AskNeed<String>.line("owner", upTo: 10).parts.first)
        let cleared = AskNeed<Int?>.optional(.number("count", in: 1...3), clearsWhenLeftOut: true).parts.first
        #expect(cleared?.isOptional == true && cleared != AskNeed<Int?>.optional(.number("count", in: 1...3)).parts.first)
        #expect(need.parts.last?.isOneLine == false && AskNeed<String>.line("name", upTo: 10).parts.first?.isOneLine == true)
        let lengths = AskNeed<(Duration, Duration, Bool)>.all(
            .length("for", in: .seconds(60)...(.seconds(3_600))), .length("every", oneOf: [.seconds(60)]), .onOff())
        #expect(lengths.parts.map(\.kind) == [.length(.seconds(60)...(.seconds(3_600))), .lengthChoice([.seconds(60)]), .onOff])
        let timer = AskAction(id: "timer", title: "Timer", systemImage: "timer", needs: lengths, opens: .sheet)
        #expect(await timer.refusal(knowing: .seconds(60)) == nil)
        #expect(timer.input(of: timer.request(.seconds(90), .seconds(60), true))?.0 == .seconds(90))
        #expect(AskActionProblem.Kind.refusedEarly != .noSample)

        let action = AskAction(id: "all", title: "All", systemImage: "star", needs: need, opens: .sheet)
        let request = action.request((true, 2, 0.5), (day, time, hours), ([ShelfID(number: 3)], nil))
        #expect(request.values["shelves"] == .list(["3"]))
        #expect(action.input(of: request)?.2.0 == [ShelfID(number: 3)])
        #expect(action.opens == .sheet)
    }

    @Test func aFailureIsTheAppsOrTheLibrarys() async {
        let action = AskAction(
            id: "write", title: "Write", systemImage: "pencil", needs: .nothing,
            change: { @concurrent _ in throw AskActionFailure("There's no room.") }, undo: { (_: Int) in .undone })
        let failure = await #expect(throws: AskActionFailure.self) { try await AskActionList { action }.run(action.request()) }
        #expect(failure?.reason == .failed)
        #expect(failure?.errorDescription == "There's no room.")
        #expect(name(.gone) == "gone")
    }

    private func name(_ outcome: AskUndoOutcome) -> String {
        switch outcome {
        case .undone: "undone"
        case .changedSince, .notSaved, .unknown: "other"
        case .gone: "gone"
        case .refused(let line): line
        @unknown default: "new"
        }
    }

    @Test func theTestKitTriesASheetsWork() async {
        let store = Store()
        let sheet = AskAction(
            id: "sheet", title: "Sort", systemImage: "books.vertical", needs: .nothing, opens: .sheet,
            undo: { (placed: AskRewrite<Placing>) in store.placing.withLock { now in placed.putBack(over: now) { now = $0 } } })
        let after = Placing(shelf: 1, order: .author)
        let problems = await AskActionList { sheet; Self.place(store) }.problems(
            with: [
                AskActionSample(sheet.request()) {
                    store.placing.withLock { $0 = after }
                    return sheet.done("Sorted.", undo: AskRewrite(before: Placing(shelf: 1, order: .title), after: after))
                } changedSince: {
                    store.placing.withLock { $0 = Placing(shelf: 9, order: .title) }
                }
            ],
            reading: { store.placing.withLock(\.self) }
        )
        #expect(problems.map(\.kind) == [.noSample])
        #expect(problems.first?.action == "place")
        #expect(problems.first?.description.isEmpty == false)
    }
}
