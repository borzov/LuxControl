@MainActor
public final class MenuSession {
    public struct Presentation: Equatable, Sendable {
        public var displays: [Display]
        public var selectedStableKey: String
        public var pendingStableKey: String?
        public var brightnessPercent: Int
        public var showsBrightnessPercent: Bool
        public var boostEnabled: Bool
        public var isRefreshing: Bool
        public var lastError: String?
        public var brightnessControlEnabled: Bool
        public var boostControlEnabled: Bool

        public init(
            displays: [Display],
            selectedStableKey: String,
            pendingStableKey: String?,
            brightnessPercent: Int,
            showsBrightnessPercent: Bool,
            boostEnabled: Bool,
            isRefreshing: Bool,
            lastError: String?,
            brightnessControlEnabled: Bool,
            boostControlEnabled: Bool
        ) {
            self.displays = displays
            self.selectedStableKey = selectedStableKey
            self.pendingStableKey = pendingStableKey
            self.brightnessPercent = brightnessPercent
            self.showsBrightnessPercent = showsBrightnessPercent
            self.boostEnabled = boostEnabled
            self.isRefreshing = isRefreshing
            self.lastError = lastError
            self.brightnessControlEnabled = brightnessControlEnabled
            self.boostControlEnabled = boostControlEnabled
        }
    }

    public private(set) var presentation: Presentation
    /// Called on the main actor after every presentation change, sync or async.
    public var onPresentationChange: (@MainActor (Presentation) -> Void)?

    private let model: BrightnessModel
    private let debounce: Duration
    private let sleep: @Sendable (Duration) async -> Void

    private var isMenuVisible = false
    /// Stays set so a refresh cannot yank the slider until editing ends.
    /// A live write that finishes while the menu is already hidden clears it
    /// without copying the snapshot.
    private var brightnessDirty = false
    /// Stays set for the life of the boost write so refresh cannot yank the toggle.
    private var boostDirty = false
    private var refreshFollowUpNeeded = false
    private var refreshGeneration = 0
    private var selectGeneration = 0
    private var brightnessGeneration = 0
    private var boostGeneration = 0
    private var refreshTask: Task<Void, Never>?
    private var selectTask: Task<Void, Never>?
    private var brightnessWriteTask: Task<Void, Never>?
    private var boostWriteTask: Task<Void, Never>?
    private var nextTaskID = 0
    private var trackedTasks: [Int: Task<Void, Never>] = [:]

    public init(
        model: BrightnessModel,
        debounce: Duration = .milliseconds(60),
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.model = model
        self.debounce = debounce
        self.sleep = sleep
        presentation = Presentation(
            displays: [],
            selectedStableKey: "",
            pendingStableKey: nil,
            brightnessPercent: 50,
            showsBrightnessPercent: true,
            boostEnabled: false,
            isRefreshing: false,
            lastError: nil,
            brightnessControlEnabled: false,
            boostControlEnabled: false
        )
    }

    public func menuAppeared() {
        isMenuVisible = true
        startRefresh()
    }

    public func menuDisappeared() {
        isMenuVisible = false
        refreshFollowUpNeeded = false
        refreshGeneration += 1
        refreshTask?.cancel()
        refreshTask = nil
        selectGeneration += 1
        selectTask?.cancel()
        selectTask = nil

        var next = presentation
        next.pendingStableKey = nil
        next.isRefreshing = false
        next.showsBrightnessPercent = true
        let displayed = next.displays.first { $0.stableKey == next.selectedStableKey }
        let availability = controlAvailability(pendingKey: nil, displayed: displayed)
        next.brightnessControlEnabled = availability.brightness
        next.boostControlEnabled = availability.boost
        publish(next)
    }

    public func displaysChanged() {
        startRefresh()
    }

    public func select(stableKey: String) {
        mutate { presentation in
            presentation.pendingStableKey = stableKey
            presentation.showsBrightnessPercent = false
            presentation.brightnessControlEnabled = false
            presentation.boostControlEnabled = false
        }
        selectTask?.cancel()
        selectGeneration += 1
        let generation = selectGeneration
        let task = makeTask {
            guard !Task.isCancelled, generation == self.selectGeneration else {
                return
            }
            await self.model.selectDisplay(stableKey: stableKey)
            guard self.isMenuVisible, !Task.isCancelled, generation == self.selectGeneration else {
                return
            }
            await self.applyModelSnapshot()
            if generation == self.selectGeneration {
                self.selectTask = nil
            }
        }
        selectTask = task
    }

    public func setBoostEnabled(_ enabled: Bool) {
        boostDirty = true
        mutate { $0.boostEnabled = enabled }
        let stableKey = presentation.selectedStableKey
        boostWriteTask?.cancel()
        boostGeneration += 1
        let generation = boostGeneration
        let task = makeTask {
            guard !Task.isCancelled, generation == self.boostGeneration else {
                return
            }
            await self.writeBoost(enabled, stableKey: stableKey)
            guard !Task.isCancelled, generation == self.boostGeneration else {
                return
            }
            // Clear before copying so a failed write can snap the toggle back.
            // The live brightness path deliberately does not snap back.
            self.boostDirty = false
            guard self.isMenuVisible else {
                return
            }
            await self.applyModelSnapshot()
            if generation == self.boostGeneration {
                self.boostWriteTask = nil
            }
        }
        boostWriteTask = task
    }

    public func setBrightnessLive(_ percent: Double) {
        let rounded = Int(percent.rounded())
        let stableKey = presentation.selectedStableKey
        mutate { presentation in
            presentation.brightnessPercent = rounded
            if presentation.pendingStableKey == nil {
                presentation.showsBrightnessPercent = true
            }
        }
        // An empty selection cannot start a write. Marking dirty here would
        // pin the displayed percent against later reconciles.
        guard !stableKey.isEmpty else {
            return
        }

        brightnessDirty = true
        brightnessWriteTask?.cancel()
        brightnessGeneration += 1
        let generation = brightnessGeneration
        let task = makeTask {
            await self.sleep(self.debounce)
            guard !Task.isCancelled, generation == self.brightnessGeneration else {
                return
            }
            await self.writeBrightness(rounded, stableKey: stableKey)
            guard !Task.isCancelled, generation == self.brightnessGeneration else {
                return
            }
            if !self.isMenuVisible {
                // The gesture is over. Do not copy the snapshot; the optimistic
                // percent stays until the menu is opened again.
                self.brightnessDirty = false
                return
            }
            // Leave the optimistic percent on screen until editing ends.
            if generation == self.brightnessGeneration {
                self.brightnessWriteTask = nil
            }
        }
        brightnessWriteTask = task
    }

    public func brightnessEditingChanged(isEditing: Bool) {
        guard !isEditing else {
            brightnessDirty = true
            return
        }

        brightnessWriteTask?.cancel()
        brightnessGeneration += 1
        let generation = brightnessGeneration
        let percent = presentation.brightnessPercent
        let stableKey = presentation.selectedStableKey
        let task = makeTask {
            guard !Task.isCancelled, generation == self.brightnessGeneration else {
                return
            }
            await self.writeBrightness(percent, stableKey: stableKey)
            guard !Task.isCancelled, generation == self.brightnessGeneration else {
                return
            }
            if !self.isMenuVisible {
                // The write already ran. Skip the snapshot copy and drop dirty
                // so a later visible refresh is allowed to replace the percent.
                self.brightnessDirty = false
                return
            }
            self.brightnessDirty = false
            await self.applyModelSnapshot()
            if generation == self.brightnessGeneration {
                self.brightnessWriteTask = nil
            }
        }
        brightnessWriteTask = task
    }

    public func reconcileFromModel() async {
        let snapshot = await model.snapshot
        apply(snapshot)
    }

    /// Waits until gesture tasks started so far have finished. Internal, for tests and for a caller that must know the queue is idle. Not a second policy API.
    func settle() async {
        let started = Array(trackedTasks.values)
        for task in started {
            await task.value
        }
    }

    private func startRefresh() {
        if refreshTask != nil {
            refreshFollowUpNeeded = true
            return
        }

        refreshGeneration += 1
        let generation = refreshGeneration
        refreshTask = makeTask {
            await self.runRefreshQueue(generation: generation)
        }
    }

    private func runRefreshQueue(generation: Int) async {
        defer { self.finishRefreshSlot(generation: generation) }
        while isMenuVisible && !Task.isCancelled {
            refreshFollowUpNeeded = false
            mutate { $0.isRefreshing = true }
            guard isMenuVisible, !Task.isCancelled else {
                return
            }
            await model.refreshDisplays()
            guard isMenuVisible, !Task.isCancelled else {
                return
            }
            await applyModelSnapshot()
            guard refreshFollowUpNeeded, isMenuVisible, !Task.isCancelled else {
                return
            }
        }
    }

    private func finishRefreshSlot(generation: Int) {
        guard generation == refreshGeneration else {
            return
        }
        refreshTask = nil
        guard isMenuVisible else {
            return
        }
        // The loop may have already decided to return before a follow-up was
        // requested. Starting here avoids dropping that one refresh.
        if refreshFollowUpNeeded {
            refreshFollowUpNeeded = false
            startRefresh()
            return
        }
        mutate { $0.isRefreshing = false }
    }

    private func applyModelSnapshot() async {
        let snapshot = await model.snapshot
        guard isMenuVisible, !Task.isCancelled else {
            return
        }
        apply(snapshot)
    }

    private func apply(_ snapshot: BrightnessSnapshot) {
        var selected = presentation.selectedStableKey
        var pending = presentation.pendingStableKey

        if pending == nil {
            let selectionStillPresent = !selected.isEmpty
                && snapshot.displays.contains { $0.stableKey == selected }
            if !selectionStillPresent {
                selected = snapshot.selectedDisplay?.stableKey ?? ""
            }
        }

        if let pendingKey = pending,
           snapshot.selectedDisplay?.stableKey == pendingKey,
           snapshot.states[pendingKey] != nil {
            selected = pendingKey
            pending = nil
        }

        let displayed = snapshot.displays.first { $0.stableKey == (pending ?? selected) }
            ?? snapshot.selectedDisplay
        let availability = controlAvailability(pendingKey: pending, displayed: displayed)
        var brightnessPercent = presentation.brightnessPercent
        var boostEnabled = presentation.boostEnabled
        if let displayed, let state = snapshot.states[displayed.stableKey] {
            if !brightnessDirty {
                brightnessPercent = state.brightness.percent
            }
            if !boostDirty {
                boostEnabled = state.boostEnabled
            }
        } else {
            if !brightnessDirty {
                brightnessPercent = 50
            }
            if !boostDirty {
                boostEnabled = false
            }
        }

        publish(Presentation(
            displays: snapshot.displays,
            selectedStableKey: selected,
            pendingStableKey: pending,
            brightnessPercent: brightnessPercent,
            showsBrightnessPercent: pending == nil,
            boostEnabled: boostEnabled,
            isRefreshing: presentation.isRefreshing,
            lastError: snapshot.lastError,
            brightnessControlEnabled: availability.brightness,
            boostControlEnabled: availability.boost
        ))
    }

    private func writeBrightness(_ percent: Int, stableKey: String) async {
        guard !stableKey.isEmpty else {
            return
        }
        do {
            try await model.setBrightness(BrightnessValue(percent: percent), forStableKey: stableKey)
        } catch {
            // BrightnessModel records command failures on its snapshot.
        }
    }

    private func writeBoost(_ enabled: Bool, stableKey: String) async {
        guard !stableKey.isEmpty else {
            return
        }
        do {
            try await model.setBoostEnabled(enabled, forStableKey: stableKey)
        } catch {
            // BrightnessModel records command failures on its snapshot.
        }
    }

    private func controlAvailability(
        pendingKey: String?,
        displayed: Display?
    ) -> (brightness: Bool, boost: Bool) {
        if pendingKey != nil {
            return (false, false)
        }
        switch displayed?.supportLevel {
        case .full:
            return (true, true)
        case .brightnessOnly:
            return (true, false)
        case .detectOnly, .unsupported, nil:
            return (false, false)
        }
    }

    private func mutate(_ body: (inout Presentation) -> Void) {
        var next = presentation
        body(&next)
        publish(next)
    }

    private func publish(_ next: Presentation) {
        guard next != presentation else {
            return
        }
        presentation = next
        onPresentationChange?(next)
    }

    private func makeTask(_ body: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        nextTaskID += 1
        let id = nextTaskID
        let task = Task { @MainActor in
            defer { self.trackedTasks[id] = nil }
            await body()
        }
        trackedTasks[id] = task
        return task
    }
}
