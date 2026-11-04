import Foundation
import Testing
@testable import LuxControlCore

@Suite("Menu session")
@MainActor
struct MenuSessionTests {
    @Test("initial presentation disables controls before any refresh")
    func initialPresentationDisablesControls() {
        let harness = Harness(displays: [display(id: 1, name: "Full", supportLevel: .full)])
        let presentation = harness.session.presentation

        #expect(presentation.displays.isEmpty)
        #expect(presentation.selectedStableKey == "")
        #expect(presentation.pendingStableKey == nil)
        #expect(presentation.brightnessPercent == 50)
        #expect(presentation.showsBrightnessPercent)
        #expect(presentation.boostEnabled == false)
        #expect(presentation.isRefreshing == false)
        #expect(presentation.lastError == nil)
        #expect(presentation.brightnessControlEnabled == false)
        #expect(presentation.boostControlEnabled == false)
    }

    @Test("menuAppeared shows the discovered display and enables controls by support level")
    func menuAppearedShowsDisplayAndEnablesControlsBySupportLevel() async {
        let brightnessOnly = display(id: 2, name: "Brightness", supportLevel: .brightnessOnly)
        let full = display(id: 3, name: "Full", supportLevel: .full)
        let harness = Harness(
            displays: [brightnessOnly, full],
            states: [
                brightnessOnly.stableKey: .init(brightness: .init(percent: 37), boostEnabled: false),
                full.stableKey: .init(brightness: .init(percent: 82), boostEnabled: true),
            ]
        )

        harness.session.menuAppeared()
        await harness.session.settle()
        let brightnessOnlyPresentation = harness.session.presentation

        #expect(brightnessOnlyPresentation.displays == [brightnessOnly, full])
        #expect(brightnessOnlyPresentation.selectedStableKey == brightnessOnly.stableKey)
        #expect(brightnessOnlyPresentation.pendingStableKey == nil)
        #expect(brightnessOnlyPresentation.brightnessPercent == 37)
        #expect(brightnessOnlyPresentation.showsBrightnessPercent)
        #expect(brightnessOnlyPresentation.boostEnabled == false)
        #expect(brightnessOnlyPresentation.isRefreshing == false)
        #expect(brightnessOnlyPresentation.lastError == nil)
        #expect(brightnessOnlyPresentation.brightnessControlEnabled)
        #expect(brightnessOnlyPresentation.boostControlEnabled == false)

        harness.session.select(stableKey: full.stableKey)
        await harness.session.settle()
        let fullPresentation = harness.session.presentation

        #expect(fullPresentation.selectedStableKey == full.stableKey)
        #expect(fullPresentation.pendingStableKey == nil)
        #expect(fullPresentation.brightnessPercent == 82)
        #expect(fullPresentation.boostEnabled)
        #expect(fullPresentation.showsBrightnessPercent)
        #expect(fullPresentation.brightnessControlEnabled)
        #expect(fullPresentation.boostControlEnabled)
    }

    @Test("select sets pending before the model task finishes, then commits when state exists")
    func selectSetsPendingUntilModelSelectionHasState() async {
        let first = display(id: 4, name: "First", supportLevel: .full)
        let second = display(id: 5, name: "Second", supportLevel: .full)
        let harness = Harness(
            displays: [first, second],
            states: [
                first.stableKey: .init(brightness: .init(percent: 21), boostEnabled: false),
                second.stableKey: .init(brightness: .init(percent: 78), boostEnabled: true),
            ]
        )
        harness.session.menuAppeared()
        await harness.session.settle()

        harness.session.select(stableKey: second.stableKey)
        #expect(harness.session.presentation.pendingStableKey == second.stableKey)
        #expect(harness.session.presentation.selectedStableKey == first.stableKey)
        #expect(harness.session.presentation.showsBrightnessPercent == false)
        #expect(harness.session.presentation.brightnessControlEnabled == false)
        #expect(harness.session.presentation.boostControlEnabled == false)

        await harness.session.settle()
        let presentation = harness.session.presentation

        #expect(presentation.pendingStableKey == nil)
        #expect(presentation.selectedStableKey == second.stableKey)
        #expect(presentation.brightnessPercent == 78)
        #expect(presentation.boostEnabled)
        #expect(presentation.showsBrightnessPercent)
        #expect(presentation.brightnessControlEnabled)
        #expect(presentation.boostControlEnabled)
        #expect(await harness.model.snapshot.selectedDisplay == second)
    }

    @Test("rapid live brightness writes debounce to one write of the later rounded percent")
    func rapidLiveBrightnessWritesDebounceToLaterPercent() async {
        let full = display(id: 6, name: "Full", supportLevel: .full)
        let harness = Harness(
            displays: [full],
            states: [full.stableKey: .init(brightness: .init(percent: 10), boostEnabled: false)]
        )
        harness.session.menuAppeared()
        await harness.session.settle()

        harness.session.setBrightnessLive(19.6)
        #expect(harness.session.presentation.brightnessPercent == 20)
        harness.session.setBrightnessLive(41.2)
        #expect(harness.session.presentation.brightnessPercent == 41)
        #expect(await harness.sleep.waitUntilCount(2))

        await harness.sleep.resumeAll()
        await harness.session.settle()

        #expect(await harness.controller.brightnessWrites == [41])
        #expect(harness.session.presentation.brightnessPercent == 41)
    }

    @Test("refresh while a live brightness gesture is dirty keeps the optimistic percent")
    func refreshWhileBrightnessDirtyKeepsOptimisticPercent() async {
        let full = display(id: 7, name: "Full", supportLevel: .full)
        let harness = Harness(
            displays: [full],
            states: [full.stableKey: .init(brightness: .init(percent: 36), boostEnabled: false)]
        )
        harness.session.menuAppeared()
        await harness.session.settle()
        #expect(await harness.controller.discoverCount == 1)

        harness.session.setBrightnessLive(70)
        #expect(harness.session.presentation.brightnessPercent == 70)
        await harness.controller.setStoredState(
            .init(brightness: .init(percent: 19), boostEnabled: true),
            for: full.id
        )
        harness.session.displaysChanged()
        #expect(await waitUntil {
            await harness.controller.discoverCount >= 2 && harness.session.presentation.isRefreshing == false
        })

        let duringGesture = harness.session.presentation
        #expect(duringGesture.brightnessPercent == 70)
        #expect(duringGesture.boostEnabled)
        #expect(await harness.controller.brightnessWrites.isEmpty)
        #expect(await harness.controller.discoverCount == 2)

        #expect(await harness.sleep.waitUntilCount(1))
        await harness.sleep.resumeAll()
        await harness.session.settle()

        #expect(await harness.controller.brightnessWrites == [70])
        #expect(harness.session.presentation.brightnessPercent == 70)
    }

    @Test("ending a brightness edit cancels the debounce and writes the optimistic percent once")
    func endingBrightnessEditCancelsDebounceAndWritesOnce() async {
        let full = display(id: 8, name: "Full", supportLevel: .full)
        let harness = Harness(
            displays: [full],
            states: [full.stableKey: .init(brightness: .init(percent: 12), boostEnabled: false)]
        )
        harness.session.menuAppeared()
        await harness.session.settle()

        harness.session.setBrightnessLive(33.4)
        #expect(harness.session.presentation.brightnessPercent == 33)
        #expect(await harness.sleep.waitUntilCount(1))
        harness.session.brightnessEditingChanged(isEditing: false)

        await harness.sleep.resumeAll()
        await harness.session.settle()
        let presentation = harness.session.presentation
        let snapshot = await harness.model.snapshot

        #expect(await harness.controller.brightnessWrites == [33])
        #expect(presentation.brightnessPercent == snapshot.states[full.stableKey]?.brightness.percent)
        #expect(presentation.brightnessPercent == 33)
        #expect(presentation.boostEnabled == snapshot.states[full.stableKey]?.boostEnabled)
        #expect(presentation.displays == snapshot.displays)
        #expect(presentation.selectedStableKey == full.stableKey)
        #expect(presentation.lastError == snapshot.lastError)
    }

    @Test("hiding the menu does not cancel a pending brightness write or copy the snapshot")
    func hidingMenuDuringDebounceStillWritesWithoutCopyingSnapshot() async {
        let full = display(id: 9, name: "Full", supportLevel: .full)
        let harness = Harness(
            displays: [full],
            states: [full.stableKey: .init(brightness: .init(percent: 40), boostEnabled: false)]
        )
        harness.session.menuAppeared()
        await harness.session.settle()

        harness.session.setBrightnessLive(55)
        #expect(harness.session.presentation.brightnessPercent == 55)
        harness.session.menuDisappeared()
        #expect(await harness.sleep.waitUntilCount(1))
        try? await harness.model.setBoostEnabled(true, forStableKey: full.stableKey)

        await harness.sleep.resumeAll()
        await harness.session.settle()
        let presentation = harness.session.presentation

        #expect(await harness.controller.brightnessWrites == [55])
        #expect(presentation.brightnessPercent == 55)
        #expect(presentation.boostEnabled == false)
        #expect(await harness.model.snapshot.states[full.stableKey]?.boostEnabled == true)
        #expect(presentation.displays == [full])
        #expect(presentation.selectedStableKey == full.stableKey)
    }

    @Test("setBrightnessLive with an empty selection does not stick the slider dirty")
    func setBrightnessLiveWithEmptySelectionDoesNotStickDirty() async throws {
        let full = display(id: 14, name: "Full", supportLevel: .full)
        let harness = Harness(
            displays: [full],
            states: [full.stableKey: .init(brightness: .init(percent: 36), boostEnabled: false)]
        )

        harness.session.setBrightnessLive(70)
        await harness.session.settle()

        #expect(await harness.controller.brightnessWrites.isEmpty)

        await harness.model.refreshDisplays()
        try await harness.model.setBrightness(.init(percent: 41), forStableKey: full.stableKey)
        await harness.session.reconcileFromModel()

        #expect(harness.session.presentation.brightnessPercent == 41)
        #expect(await harness.controller.brightnessWrites == [41])
    }

    @Test("reopening the menu after a hidden brightness write shows the model value")
    func reopeningMenuAfterHiddenBrightnessWriteShowsModelValue() async throws {
        let full = display(id: 15, name: "Full", supportLevel: .full)
        let harness = Harness(
            displays: [full],
            states: [full.stableKey: .init(brightness: .init(percent: 40), boostEnabled: false)]
        )
        harness.session.menuAppeared()
        await harness.session.settle()

        harness.session.setBrightnessLive(55)
        #expect(harness.session.presentation.brightnessPercent == 55)
        harness.session.menuDisappeared()
        #expect(await harness.sleep.waitUntilCount(1))
        try? await harness.model.setBoostEnabled(true, forStableKey: full.stableKey)

        await harness.sleep.resumeAll()
        await harness.session.settle()
        let hidden = harness.session.presentation

        #expect(await harness.controller.brightnessWrites == [55])
        #expect(hidden.brightnessPercent == 55)
        #expect(hidden.boostEnabled == false)

        try await harness.model.setBrightness(.init(percent: 18), forStableKey: full.stableKey)
        harness.session.menuAppeared()
        await harness.session.settle()

        #expect(harness.session.presentation.brightnessPercent == 18)
    }

    @Test("displaysChanged requested as the refresh slot ends still runs one follow-up")
    func displaysChangedAsRefreshSlotEndsStillRunsOneFollowUp() async {
        let full = display(id: 16, name: "Full", supportLevel: .full)
        let harness = Harness(displays: [full])
        await harness.discover.arm()
        var requestedFollowUp = false
        harness.session.onPresentationChange = { presentation in
            guard !requestedFollowUp, presentation.isRefreshing, !presentation.displays.isEmpty else {
                return
            }
            requestedFollowUp = true
            harness.session.displaysChanged()
        }

        harness.session.menuAppeared()
        #expect(await harness.discover.waitUntilCount(1))
        #expect(await harness.controller.discoverCount == 1)

        await harness.discover.resumeAll()
        #expect(await harness.discover.waitUntilCount(1))
        #expect(await harness.controller.discoverCount == 2)

        await harness.discover.resumeAll()
        await harness.session.settle()

        #expect(await harness.controller.discoverCount == 2)
        #expect(!harness.session.presentation.isRefreshing)
    }

    @Test("displaysChanged during a refresh runs exactly one follow-up refresh")
    func displaysChangedDuringRefreshRunsOneFollowUp() async {
        let full = display(id: 10, name: "Full", supportLevel: .full)
        let harness = Harness(displays: [full])
        await harness.discover.arm()

        harness.session.menuAppeared()
        #expect(await harness.discover.waitUntilCount(1))
        #expect(await harness.controller.discoverCount == 1)

        harness.session.displaysChanged()
        harness.session.displaysChanged()
        await Task.yield()
        #expect(await harness.controller.discoverCount == 1)
        #expect(await harness.discover.count == 1)

        await harness.discover.resumeAll()
        #expect(await harness.discover.waitUntilCount(1))
        #expect(await harness.controller.discoverCount == 2)

        await harness.discover.resumeAll()
        await harness.session.settle()

        #expect(await harness.controller.discoverCount == 2)
        #expect(harness.session.presentation.isRefreshing == false)
    }

    @Test("displaysChanged while the menu is hidden does not refresh")
    func displaysChangedWhileHiddenDoesNotRefresh() async {
        let full = display(id: 11, name: "Full", supportLevel: .full)
        let harness = Harness(displays: [full])

        harness.session.displaysChanged()
        await harness.session.settle()

        #expect(await harness.controller.discoverCount == 0)
        #expect(harness.session.presentation.displays.isEmpty)
    }

    @Test("failed boost write snaps the optimistic toggle back while the menu is visible")
    func failedBoostWriteSnapsBackWhileMenuVisible() async {
        let full = display(id: 12, name: "Full", supportLevel: .full)
        let harness = Harness(
            displays: [full],
            states: [full.stableKey: .init(brightness: .init(percent: 44), boostEnabled: false)]
        )
        await harness.controller.setBoostError(BoostWriteError())
        await harness.boost.arm()
        harness.session.menuAppeared()
        await harness.session.settle()

        harness.session.setBoostEnabled(true)
        #expect(harness.session.presentation.boostEnabled)
        #expect(await harness.boost.waitUntilCount(1))
        #expect(harness.session.presentation.boostEnabled)

        await harness.boost.resumeAll()
        await harness.session.settle()
        let presentation = harness.session.presentation

        #expect(await harness.controller.boostWrites == [true])
        #expect(presentation.boostEnabled == false)
        #expect(presentation.lastError != nil)
        #expect(await harness.model.snapshot.states[full.stableKey]?.boostEnabled == false)
    }

    @Test("reconcile copies model brightness unless a live gesture is dirty")
    func reconcileCopiesModelBrightnessUnlessGestureIsDirty() async throws {
        let full = display(id: 13, name: "Full", supportLevel: .full)
        let harness = Harness(
            displays: [full],
            states: [full.stableKey: .init(brightness: .init(percent: 30), boostEnabled: false)]
        )
        harness.session.menuAppeared()
        await harness.session.settle()

        try await harness.model.setBrightness(.init(percent: 64), forStableKey: full.stableKey)
        await harness.session.reconcileFromModel()
        #expect(harness.session.presentation.brightnessPercent == 64)

        harness.session.setBrightnessLive(22)
        #expect(harness.session.presentation.brightnessPercent == 22)
        #expect(await harness.sleep.waitUntilCount(1))
        try await harness.model.setBrightness(.init(percent: 81), forStableKey: full.stableKey)
        await harness.session.reconcileFromModel()

        #expect(harness.session.presentation.brightnessPercent == 22)

        await harness.sleep.resumeAll()
        await harness.session.settle()

        #expect(await harness.controller.brightnessWrites == [64, 81, 22])
        #expect(harness.session.presentation.brightnessPercent == 22)

        try await harness.model.setBrightness(.init(percent: 47), forStableKey: full.stableKey)
        await harness.session.reconcileFromModel()
        #expect(harness.session.presentation.brightnessPercent == 22)
    }
}

@MainActor
private struct Harness {
    let controller: MenuSessionDisplayFake
    let model: BrightnessModel
    let session: MenuSession
    let sleep: SuspendValve
    let discover: SuspendValve
    let boost: SuspendValve

    init(displays: [Display], states: [String: DisplayState] = [:]) {
        let sleep = SuspendValve(armed: true)
        let discover = SuspendValve(armed: false)
        let boost = SuspendValve(armed: false)
        let controller = MenuSessionDisplayFake(
            displays: displays,
            states: states,
            discover: discover,
            boost: boost
        )
        let model = BrightnessModel(controller: controller)
        self.controller = controller
        self.model = model
        self.sleep = sleep
        self.discover = discover
        self.boost = boost
        self.session = MenuSession(model: model, sleep: { _ in
            await sleep.suspend()
        })
    }
}

private actor MenuSessionDisplayFake: DisplayControlling {
    private var displays: [Display]
    private var states: [String: DisplayState]
    private var brightnessWritePercents: [Int] = []
    private var boostWriteValues: [Bool] = []
    private var discoverCalls = 0
    private var boostError: (any Error)?
    private let discoverValve: SuspendValve
    private let boostValve: SuspendValve

    init(
        displays: [Display],
        states: [String: DisplayState],
        discover: SuspendValve,
        boost: SuspendValve
    ) {
        self.displays = displays
        self.states = states
        self.discoverValve = discover
        self.boostValve = boost
    }

    var discoverCount: Int {
        discoverCalls
    }

    var brightnessWrites: [Int] {
        brightnessWritePercents
    }

    var boostWrites: [Bool] {
        boostWriteValues
    }

    func discover() async -> [Display] {
        discoverCalls += 1
        let discovered = displays
        await discoverValve.suspend()
        return discovered
    }

    func readState(for display: DisplayID) async -> DisplayState {
        states[stableKey(for: display)] ?? .init(brightness: .init(percent: 50), boostEnabled: false)
    }

    func setBrightness(_ value: BrightnessValue, for display: DisplayID) async throws {
        brightnessWritePercents.append(value.percent)
        let key = stableKey(for: display)
        let current = states[key] ?? .init(brightness: .init(percent: 50), boostEnabled: false)
        states[key] = .init(brightness: value, boostEnabled: current.boostEnabled)
    }

    func setBoostEnabled(_ enabled: Bool, for display: DisplayID) async throws {
        boostWriteValues.append(enabled)
        let error = boostError
        await boostValve.suspend()
        if let error {
            throw error
        }
        let key = stableKey(for: display)
        let current = states[key] ?? .init(brightness: .init(percent: 50), boostEnabled: false)
        states[key] = .init(brightness: current.brightness, boostEnabled: enabled)
    }

    func setStoredState(_ state: DisplayState, for display: DisplayID) {
        states[stableKey(for: display)] = state
    }

    func setBoostError(_ error: any Error) {
        boostError = error
    }

    private func stableKey(for display: DisplayID) -> String {
        switch display {
        case .directDisplayID(let displayID):
            return "cg-\(displayID)"
        }
    }
}

/// Holds injected sleeps until `resumeAll`. A disarmed valve returns immediately.
private actor SuspendValve {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var armed: Bool

    init(armed: Bool) {
        self.armed = armed
    }

    var count: Int {
        waiters.count
    }

    func arm() {
        armed = true
    }

    func suspend() async {
        guard armed else {
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func resumeAll() {
        let pending = waiters
        waiters.removeAll()
        for waiter in pending {
            waiter.resume()
        }
    }

    func waitUntilCount(_ expected: Int, timeout: Duration = .seconds(2)) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while count < expected {
            if clock.now >= deadline {
                return false
            }
            // A real suspension lets the caller enqueue itself on this actor.
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }
}

private struct BoostWriteError: Error, LocalizedError, Sendable {
    var errorDescription: String? {
        "boost failed"
    }
}

private func display(id: UInt32, name: String, supportLevel: DisplaySupportLevel) -> Display {
    Display(
        id: .directDisplayID(id),
        name: name,
        isBuiltin: false,
        supportLevel: supportLevel
    )
}

@MainActor
private func waitUntil(
    timeout: Duration = .seconds(2),
    _ condition: @MainActor () async -> Bool
) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while await !condition() {
        if clock.now >= deadline {
            return false
        }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}
