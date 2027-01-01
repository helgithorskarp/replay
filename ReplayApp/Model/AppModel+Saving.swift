import Foundation
import os
import ReplayCore

/// What is written to disk, and when.
///
/// Two files with two rhythms. What the reader did is small and cannot be made
/// again, so it is written at once. The index is tens of megabytes this phone
/// made itself, so it is written when the work behind it has moved on.
extension AppModel {
    // MARK: What the reader did

    /// Writes the reader's part within a moment. Calls while one is waiting are
    /// the same call, so a fast thumb writes a few times a second and never
    /// puts the write off.
    func saveReaderSoon() {
        guard pendingReaderSave == nil else { return }
        pendingReaderSave = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            self.pendingReaderSave = nil
            await self.saveReader()
        }
    }

    @discardableResult
    func saveReader() async -> Bool {
        guard stateLoaded else { return false }
        #if DEBUG
        guard !holdsTestState else { return true }
        #endif
        let part = ReaderPart(of: persisted)
        return await noting(theIndex: false) { try await persistence.saveReader(part) }
    }

    // MARK: Everything

    /// Leaving the app, and anything that must be on disk now.
    func checkpointNow() async {
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        await savePersisted()
    }

    /// The index waits longer the bigger it is, so that a run of small changes,
    /// a photograph missing on every page of a flight, say, writes it once and
    /// not once each. What the reader did does not wait, and leaving the app
    /// saves everything at once.
    func saveSoon(afterSeconds delay: Double = 0.5) {
        saveReaderSoon()
        let delay = max(delay, 10 * lastSaveSeconds)
        pendingSaveTask?.cancel()
        pendingSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.pendingSaveTask = nil
            await self.savePersisted()
        }
    }

    /// The one place the index is saved. A failed save throws nothing, so as not to
    /// take a scan down, but it is recorded, and so is the recovery: otherwise a
    /// full disk would be silent and the next launch would read everything again.
    @discardableResult
    func savePersisted() async -> Bool {
        // What was never read is not known to be empty. Saving it would put
        // nothing in the place of everything.
        guard stateLoaded else { return false }
        #if DEBUG
        guard !holdsTestState else { return true }
        #endif
        guard indexNeedsSaving else { return await saveReader() }
        let inDoubt = picturesInDoubt.unsettled
        if inDoubt != persisted.checkpoint.inDoubt ?? [] {
            persisted.checkpoint.inDoubt = inDoubt.isEmpty ? nil : inDoubt
        }
        // Cleared first: a change made while this is being written needs the
        // next save, not this one.
        indexNeedsSaving = false
        indexIsBeingSaved = true
        let start = ContinuousClock.now
        let saved = await noting(theIndex: true) {
            try await persistence.save(HandedOver(persisted), asItsOwn: passRunningReason != nil)
        }
        lastSaveSeconds = start.duration(to: .now) / .seconds(1)
        indexIsBeingSaved = false
        if !saved { indexNeedsSaving = true }
        return saved
    }

    private func noting(
        theIndex: Bool, _ write: () async throws -> Void
    ) async -> Bool {
        do {
            try await write()
            // The small file nearly always fits. That says nothing about the
            // index still waiting for room. And the index may fit where the journal of a
            // pass does not: that pass would be stopped, and begun again, without end.
            if storageIsFull, theIndex || !(indexNeedsSaving || indexIsBeingSaved),
               await persistence.hasRoomForTheJournal() {
                storageIsFull = false
                await FirstOpenTrace.shared.mark("save.recovered")
            }
            return true
        } catch {
            let outOfRoom = Self.isOutOfRoom(error)
            if outOfRoom != storageIsFull { storageIsFull = outOfRoom }
            await FirstOpenTrace.shared.mark(
                "save.failed",
                ["full": outOfRoom ? 1 : 0],
                text: ["error": String(describing: error)]
            )
            return false
        }
    }

    /// Whether a save failed for want of room, from either side of the write:
    /// the floor refusing before it commits, or the volume refusing part-way,
    /// which is still possible when something else takes the room in between.
    nonisolated static func isOutOfRoom(_ error: Error) -> Bool {
        if case PersistenceError.insufficientStorage = error { return true }
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, error.code == NSFileWriteOutOfSpaceError {
            return true
        }
        if error.domain == NSPOSIXErrorDomain, error.code == Int(ENOSPC) { return true }
        guard let cause = error.userInfo[NSUnderlyingErrorKey] as? Error else { return false }
        return isOutOfRoom(cause)
    }

    // MARK: Pace

    /// The scan stands still while the phone is dangerously hot. Looked at
    /// again every few seconds; a pass that is cancelled goes on and unwinds.
    /// - Parameter isEnough: whatever it stands still for does not need it any more.
    func coolDownIfNeeded(until isEnough: () -> Bool = { false }) async {
        guard PhoneState.heat == .critical else { return }
        isCoolingDown = true
        updateWaitLine()
        defer {
            isCoolingDown = false
            // The rest was not spent reading, and must not be counted as if.
            waitEstimate.interrupted()
            updateWaitLine()
        }
        await FirstOpenTrace.shared.mark("scan.cooling")
        var asked = 0
        while asked % 20 != 0 || PhoneState.heat == .critical,
              !isEnough(), !Task.isCancelled {
            // Standing still on purpose is not a scan that hangs.
            notePassHeartbeat()
            try? await Task.sleep(for: .milliseconds(250))
            asked += 1
        }
    }

    /// The system wants memory back. Everything here is fetched again when it
    /// is needed; photographs on screen are held by their views.
    func giveMemoryBack() {
        photoLibrary.stopFetchingAhead()
        photoLibrary.invalidateAssetCache()
        DisplayImageCache.shared.purge()
        Task { await exchangePrints(of: 1) }
    }
}

extension AppPersistence {
    /// Writing a large index takes seconds, and a scan goes on meanwhile. If the writer
    /// held the tables of the scan, its next photograph would copy them all under the
    /// reader's thumb. So they are copied first, here, where nobody waits and where one
    /// save cannot overtake another.
    func save(_ handed: HandedOver<PersistedReplayState>, asItsOwn: Bool) throws {
        var state = handed.take()
        if asItsOwn { state.ownItsTables() }
        try save(state)
    }
}

/// Something for one other task, of which this one keeps nothing.
final class HandedOver<Value: Sendable>: Sendable {
    private let value: OSAllocatedUnfairLock<Value?>

    init(_ value: Value) { self.value = OSAllocatedUnfairLock(initialState: value) }

    /// Once.
    func take() -> Value {
        value.withLock { value in
            defer { value = nil }
            return value!
        }
    }
}

extension PersistedReplayState {
    /// The tables a scan writes into.
    mutating func ownItsTables() {
        assets.becomeOwn()
        signals.becomeOwn()
        cropHints.becomeOwn()
        ioFailureReasons.becomeOwn()
        checkpoint.scoredAssetIDs.becomeOwn()
        checkpoint.copies?.becomeOwn()
    }
}

/// A table that is handed on shares its room with the one it came from until either
/// is written to, and then all of it is copied there and then. These copy it at once,
/// where nobody waits.
extension Dictionary {
    mutating func becomeOwn() {
        guard let (key, value) = first else { return }
        self[key] = value
    }
}

extension Array {
    mutating func becomeOwn() {
        guard let first else { return }
        self[0] = first
    }
}

extension Set {
    mutating func becomeOwn() {
        guard let first else { return }
        remove(first)
        insert(first)
    }
}
