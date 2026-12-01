import UIKit
import XCTest
@testable import GymChecklist

final class ExpandedFeatureTests: XCTestCase {
    func testClearedProfileEncodesNullsThatReplacePreviouslySavedValues() throws {
        let owner = UserID(rawValue: "owner")
        let original = UserSettings(
            userID: owner, appearance: .dark, weightUnit: .pounds,
            profile: UserProfile(
                sex: .female, dateOfBirth: LocalDate(year: 1990, month: 1, day: 2), heightCentimeters: 180
            )
        )
        let cleared = UserSettings(userID: owner, appearance: .dark, weightUnit: .pounds)
        let encoder = JSONEncoder()
        var stored = try XCTUnwrap(try JSONSerialization.jsonObject(
            with: encoder.encode(FirestoreUserSettingsDocument(settings: original))
        ) as? [String: Any])
        let update = try XCTUnwrap(try JSONSerialization.jsonObject(
            with: encoder.encode(FirestoreUserSettingsDocument(settings: cleared))
        ) as? [String: Any])
        for key in ["sex", "dateOfBirth", "heightCentimeters"] {
            XCTAssertTrue(update[key] is NSNull, "Cleared \(key) must be present in a merged write")
        }
        stored.merge(update) { _, newValue in newValue }
        let reread = try JSONDecoder().decode(
            FirestoreUserSettingsDocument.self, from: JSONSerialization.data(withJSONObject: stored)
        )
        XCTAssertEqual(reread.settings(userID: owner), cleared)
    }

    @MainActor
    func testTodayPlanEditsRetainExplicitTypesAtZeroAndAfterCompletion() throws {
        let date = LocalDate(year: 2026, month: 9, day: 4)
        let repository = InMemoryWorkoutRepository(userID: UserID(rawValue: "owner"))
        var workout = repository.createEmptyWorkout(on: date, at: .distantPast).workout
        let exerciseID = WorkoutExerciseID()
        let weighted = WorkoutSet(order: 0, reps: 8, weight: 0, type: .weighted)
        let timed = WorkoutSet(order: 1, timeSeconds: 45, type: .timed)
        workout.exercises = [WorkoutExercise(
            id: exerciseID, exerciseID: SystemExerciseCatalog.all[0].id,
            customName: nil, order: 0, isSkipped: false, sets: [weighted, timed]
        )]
        try repository.save(workout)
        let model = WorkoutViewModel(repository: repository, initialDate: date, currentDate: date)

        try model.editTodaySet(weighted.id, in: exerciseID, on: date, reps: 8, weight: 0, timeSeconds: 0)
        try model.editTodaySet(timed.id, in: exerciseID, on: date, reps: 0, weight: 0, timeSeconds: 0)
        let atZero = try XCTUnwrap(repository.workout(on: date)?.exercises.first?.sets)
        XCTAssertEqual(atZero.map(\.type), [.weighted, .timed])
        try model.editTodaySet(weighted.id, in: exerciseID, on: date, reps: 8, weight: 60, timeSeconds: 0)
        try model.editTodaySet(timed.id, in: exerciseID, on: date, reps: 0, weight: 0, timeSeconds: 30)
        try model.toggleCompletion(of: timed.id, in: exerciseID, on: date)
        try model.editTodaySet(timed.id, in: exerciseID, on: date, reps: 0, weight: 0, timeSeconds: 0)
        let updated = try XCTUnwrap(repository.workout(on: date)?.exercises.first?.sets)
        XCTAssertEqual(updated[0].weight, 60)
        XCTAssertEqual(updated[0].type, .weighted)
        XCTAssertEqual(updated[1].type, .timed)
        XCTAssertEqual(updated[1].actualType, .timed)
        XCTAssertEqual(updated[1].timeSeconds, 30)
        XCTAssertEqual(updated[1].actualTimeSeconds, 0)
        XCTAssertTrue(updated[1].isCompleted)
    }

    func testWeightedDisplayOmitsZeroAndFormatsValuesBeyondIntegerRange() {
        for unit in [WeightUnit.kilograms, .pounds] {
            XCTAssertEqual(SetDisplayFormatter(unit: unit).string(
                reps: 8, weightInKilograms: 0, timeSeconds: 0, type: .weighted
            ), "8 reps")
        }
        XCTAssertEqual(SetDisplayFormatter(unit: .kilograms).string(
            reps: 8, weightInKilograms: 1e20, timeSeconds: 0, type: .weighted
        ), "8 reps × 100000000000000000000 kg")
        XCTAssertTrue(SetDisplayFormatter(unit: .pounds).string(
            reps: 8, weightInKilograms: 1e20, timeSeconds: 0, type: .weighted
        ).hasSuffix(" lb"))
    }

    func testProfileCalculatesBMIOnlyWhenHeightAndWeightExist() {
        let profile = UserProfile(heightCentimeters: 180)
        XCTAssertNil(profile.bmi(weightInKilograms: nil))
        XCTAssertEqual(profile.bmi(weightInKilograms: 81) ?? 0, 25, accuracy: 0.000_1)
        XCTAssertNil(UserProfile(heightCentimeters: .leastNonzeroMagnitude).bmi(weightInKilograms: 81))
    }

    @MainActor
    func testBodyWeightHistoryUsesLocalDateForCurrentWeightAndKeepsFutureEntriesOutOfBMI() throws {
        let owner = UserID(rawValue: "owner")
        let repository = InMemoryBodyWeightRepository(userID: owner)
        let backfilledOlderDate = BodyWeightMeasurement(
            userID: owner, localDate: LocalDate(year: 2026, month: 9, day: 1),
            weightInKilograms: 81, measuredAt: .distantFuture, updatedAt: .distantFuture
        )
        let newerMeasurementDate = BodyWeightMeasurement(
            userID: owner, localDate: LocalDate(year: 2026, month: 9, day: 2),
            weightInKilograms: 80, measuredAt: .distantPast, updatedAt: .distantPast
        )
        try repository.save(backfilledOlderDate)
        try repository.save(newerMeasurementDate)
        XCTAssertEqual(repository.measurements.map(\.id), [newerMeasurementDate.id, backfilledOlderDate.id])

        let settingsRepository = InMemoryUserSettingsRepository(
            userID: owner,
            settings: UserSettings(userID: owner, profile: UserProfile(heightCentimeters: 180))
        )
        let viewModel = SettingsViewModel(
            repository: settingsRepository,
            bodyWeightRepository: repository,
            currentDate: LocalDate(year: 2026, month: 9, day: 2)
        )
        XCTAssertEqual(viewModel.currentWeightInKilograms, 80)
        XCTAssertEqual(viewModel.bmi ?? 0, 24.691_358, accuracy: 0.000_001)

        let sameDateLaterMeasurement = BodyWeightMeasurement(
            userID: owner, localDate: LocalDate(year: 2026, month: 9, day: 2),
            weightInKilograms: 79.5, measuredAt: .distantFuture, updatedAt: .distantFuture
        )
        try repository.save(sameDateLaterMeasurement)
        XCTAssertEqual(repository.measurements.first?.id, sameDateLaterMeasurement.id)
        XCTAssertEqual(viewModel.currentWeightInKilograms, 79.5)
        try repository.deleteMeasurement(id: sameDateLaterMeasurement.id)
        XCTAssertEqual(viewModel.currentWeightInKilograms, 80)

        let future = BodyWeightMeasurement(
            userID: owner, localDate: LocalDate(year: 2026, month: 9, day: 3),
            weightInKilograms: 79, measuredAt: .distantPast, updatedAt: .distantPast
        )
        try repository.save(future)
        XCTAssertEqual(repository.measurements.first?.id, future.id)
        XCTAssertEqual(viewModel.currentWeightInKilograms, 80)
        viewModel.refreshCurrentDate(LocalDate(year: 2026, month: 9, day: 3))
        XCTAssertEqual(viewModel.currentWeightInKilograms, 79)
        XCTAssertEqual(viewModel.bmi ?? 0, 24.382_716, accuracy: 0.000_001)
        XCTAssertThrowsError(try repository.save(BodyWeightMeasurement(
            userID: UserID(rawValue: "other"), localDate: backfilledOlderDate.localDate,
            weightInKilograms: 80, measuredAt: Date(), updatedAt: Date()
        )))
    }

    func testBodyWeightSnapshotPreservesCachedMeasurementWhenItsDocumentIsUnreadable() {
        let owner = UserID(rawValue: "owner")
        let cached = BodyWeightMeasurement(
            id: BodyWeightMeasurementID(rawValue: UUID(uuidString: "00000000-0000-4000-8000-000000000010")!),
            userID: owner, localDate: LocalDate(year: 2026, month: 9, day: 2),
            weightInKilograms: 80, measuredAt: .distantPast, updatedAt: .distantPast
        )
        let fresh = BodyWeightMeasurement(
            id: BodyWeightMeasurementID(rawValue: UUID(uuidString: "00000000-0000-4000-8000-000000000011")!),
            userID: owner, localDate: LocalDate(year: 2026, month: 9, day: 3),
            weightInKilograms: 79, measuredAt: .distantFuture, updatedAt: .distantFuture
        )
        let snapshot = FirestoreBodyWeightSnapshotDecoder.decode([
            FirestoreBodyWeightSnapshotEntry(documentID: cached.id.rawValue.uuidString, payload: nil),
            FirestoreBodyWeightSnapshotEntry(
                documentID: fresh.id.rawValue.uuidString,
                payload: FirestoreBodyWeightMeasurementDocument(measurement: fresh)
            )
        ], userID: owner)

        XCTAssertEqual(snapshot.measurementsPreservingCachedEntries([cached]), [fresh, cached])
    }

    // GYM-22: a server-rejected body-weight write must be diagnosable from logs.
    func testRejectedBodyWeightWriteIsLoggedWithFirestoreCodeAndMessage() {
        let diagnostics = FirestoreDiagnostics()
        var received: [(FirestoreDiagnosticEvent, Bool)] = []
        diagnostics.install { received.append(($0, $1)) }
        let permissionDenied = NSError(
            domain: "FIRFirestoreErrorDomain", code: 7,
            userInfo: [NSLocalizedDescriptionKey: "Missing or insufficient permissions."]
        )
        let documentID = "0F8FAD5B-D9CB-469F-A165-70867728950E"

        diagnostics.recordIfFailed(nil, operation: .write, collection: "bodyWeightMeasurements", documentID: documentID)
        diagnostics.recordIfFailed(permissionDenied, operation: .write, collection: "bodyWeightMeasurements", documentID: documentID)
        diagnostics.recordIfFailed(permissionDenied, operation: .write, collection: "bodyWeightMeasurements", documentID: documentID)

        XCTAssertEqual(received.count, 2, "Every rejected write is logged; successful writes are not")
        XCTAssertEqual(received.map { $0.1 }, [true, false], "Crashlytics gets each distinct failure once")
        let event = received[0].0
        XCTAssertEqual(event.operation, .write)
        XCTAssertEqual(event.collection, "bodyWeightMeasurements")
        XCTAssertEqual(event.documentID, documentID)
        XCTAssertEqual(event.errorCode, 7)
        XCTAssertEqual(event.errorCodeName, "permissionDenied")
        XCTAssertEqual(event.message, "Missing or insufficient permissions.")
        XCTAssertTrue(event.logLine.contains("code=permissionDenied"))
        XCTAssertTrue(event.logLine.contains("collection=bodyWeightMeasurements"))
        XCTAssertEqual(event.crashlyticsError.domain, "GymChecklist.Firestore.write.permissionDenied")
        XCTAssertEqual(event.crashlyticsError.code, 7)
    }

    func testRepeatedListenerAndDecodeFailuresAreReportedOncePerLaunch() {
        let diagnostics = FirestoreDiagnostics()
        var received: [FirestoreDiagnosticEvent] = []
        diagnostics.install { event, _ in received.append(event) }
        let unavailable = NSError(domain: "FIRFirestoreErrorDomain", code: 14, userInfo: nil)
        let decoding = DecodingError.keyNotFound(
            AnyCodingKeyForTests("measuredAt"),
            .init(codingPath: [], debugDescription: "No value associated with key measuredAt")
        )

        for _ in 0..<3 {
            diagnostics.record(FirestoreDiagnosticEvent(operation: .listen, collection: "workouts", documentID: nil, error: unavailable))
            diagnostics.record(FirestoreDiagnosticEvent(operation: .decode, collection: "bodyWeightMeasurements", documentID: "A", error: decoding))
            diagnostics.record(FirestoreDiagnosticEvent(
                operation: .decode, collection: "workouts", documentID: "2026-11-18",
                error: FirestoreMappingError.domainValidationFailed
            ))
        }

        XCTAssertEqual(received.map(\.errorCodeName), ["unavailable", "decodingError", "domainValidationFailed"])
        XCTAssertTrue(received[1].message.contains("measuredAt"))
    }

    @MainActor
    func testBodyWeightHistoryFailureIsShownAndRetryReconnectsTheListener() {
        let userID = UserID(rawValue: "owner")
        let bodyWeightRepository = FailureReportingBodyWeightRepository(userID: userID)
        let viewModel = SettingsViewModel(
            repository: FailureReportingSettingsRepository(userID: userID),
            bodyWeightRepository: bodyWeightRepository,
            currentDate: LocalDate(year: 2026, month: 10, day: 15)
        )

        bodyWeightRepository.emit(.historyUnavailable)

        XCTAssertEqual(viewModel.persistenceIssue?.title, "Body weight history isn’t up to date")
        viewModel.retryPersistenceIssue()
        XCTAssertEqual(bodyWeightRepository.restartListeningCount, 1)
        XCTAssertNil(viewModel.persistenceIssue)
    }

    @MainActor
    func testRejectedBodyWeightSaveShowsRetryableIssueAndKeepsEntryForRetry() throws {
        let userID = UserID(rawValue: "owner")
        let bodyWeightRepository = FailureReportingBodyWeightRepository(userID: userID)
        let viewModel = SettingsViewModel(
            repository: FailureReportingSettingsRepository(userID: userID),
            bodyWeightRepository: bodyWeightRepository,
            currentDate: LocalDate(year: 2026, month: 10, day: 15)
        )
        let measurement = BodyWeightMeasurement(
            id: BodyWeightMeasurementID(), userID: userID, localDate: LocalDate(year: 2026, month: 10, day: 15),
            weightInKilograms: 80, measuredAt: .distantPast, updatedAt: .distantPast
        )

        try viewModel.saveMeasurement(measurement)
        bodyWeightRepository.emit(.saveRejected(measurement))

        XCTAssertEqual(viewModel.persistenceIssue?.title, "Body weight wasn’t saved")
        XCTAssertEqual(viewModel.persistenceIssue?.retryTitle, "Retry Save")
        viewModel.retryPersistenceIssue()
        XCTAssertEqual(bodyWeightRepository.savedMeasurements, [measurement, measurement])
        XCTAssertEqual(viewModel.measurements, [measurement])
    }

    func testCustomExerciseSnapshotPreservesCachedExerciseWhenItsDocumentIsUnreadable() throws {
        let owner = UserID(rawValue: "owner")
        let cached = Exercise(
            id: ExerciseID(rawValue: UUID(uuidString: "00000000-0000-4000-8000-000000000014")!),
            name: "Cached custom", category: nil, isSystem: false, createdByUserID: owner
        )
        let fresh = Exercise(
            id: ExerciseID(rawValue: UUID(uuidString: "00000000-0000-4000-8000-000000000015")!),
            name: "Fresh custom", category: nil, isSystem: false, createdByUserID: owner
        )
        let snapshot = FirestoreCustomExerciseSnapshotDecoder.decode([
            FirestoreCustomExerciseSnapshotEntry(documentID: cached.id.rawValue.uuidString, payload: nil),
            FirestoreCustomExerciseSnapshotEntry(
                documentID: fresh.id.rawValue.uuidString,
                payload: try FirestoreCustomExerciseDocument(exercise: fresh)
            )
        ], userID: owner)

        XCTAssertEqual(snapshot.discardedExerciseIDs, Set([cached.id]))
        XCTAssertEqual(snapshot.exercisesPreservingCachedEntries([cached]), [fresh, cached])
    }

    func testLegacyMixedSetRoundTripsWithoutDiscardingPlanOrActualValues() throws {
        let document = FirestoreWorkoutSetDocument(
            id: "00000000-0000-4000-8000-000000000001", order: 0,
            reps: 8, weight: 60, timeSeconds: 45, type: nil,
            isCompleted: true, actualReps: 7, actualWeight: 65, actualTimeSeconds: 50,
            actualType: nil, completedAt: .distantPast
        )

        let legacy = try document.workoutSet()
        XCTAssertEqual(legacy.type, .legacyMixed)
        XCTAssertEqual(legacy.reps, 8)
        XCTAssertEqual(legacy.weight, 60)
        XCTAssertEqual(legacy.timeSeconds, 45)
        XCTAssertEqual(legacy.actualType, .legacyMixed)
        XCTAssertEqual(legacy.actualReps, 7)
        XCTAssertEqual(legacy.actualWeight, 65)
        XCTAssertEqual(legacy.actualTimeSeconds, 50)
        XCTAssertEqual(legacy.displayedType, .legacyMixed)

        let persisted = FirestoreWorkoutSetDocument(set: legacy)
        XCTAssertEqual(persisted.type, .legacyMixed)
        XCTAssertEqual(persisted.actualType, .legacyMixed)
        let reread = try persisted.workoutSet()
        XCTAssertEqual(reread.reps, 8)
        XCTAssertEqual(reread.weight, 60)
        XCTAssertEqual(reread.timeSeconds, 45)
        XCTAssertEqual(reread.actualReps, 7)
        XCTAssertEqual(reread.actualWeight, 65)
        XCTAssertEqual(reread.actualTimeSeconds, 50)
        XCTAssertEqual(reread.type, .legacyMixed)
        XCTAssertEqual(reread.actualType, .legacyMixed)
    }

    func testLegacyTimedPlaceholdersInferTimedWhileMeaningfulRepTimeValuesRemainMixed() throws {
        let legacyPlaceholder = FirestoreWorkoutSetDocument(
            id: "00000000-0000-4000-8000-000000000002", order: 0,
            reps: 1, weight: 0, timeSeconds: 45, type: nil,
            isCompleted: true, actualReps: 1, actualWeight: 0, actualTimeSeconds: 50,
            actualType: nil, completedAt: .distantPast
        )

        let decodedPlaceholder = try legacyPlaceholder.workoutSet()
        XCTAssertEqual(decodedPlaceholder.type, .timed)
        XCTAssertEqual(decodedPlaceholder.actualType, .timed)
        XCTAssertEqual(decodedPlaceholder.reps, 1)
        XCTAssertEqual(decodedPlaceholder.actualReps, 1)
        XCTAssertEqual(SetDisplayFormatter(unit: .kilograms).string(
            reps: decodedPlaceholder.displayedReps,
            weightInKilograms: decodedPlaceholder.displayedWeight,
            timeSeconds: decodedPlaceholder.displayedTimeSeconds,
            type: decodedPlaceholder.displayedType
        ), "50 sec")
        XCTAssertEqual(FirestoreWorkoutSetDocument(set: decodedPlaceholder).type, .timed)

        XCTAssertEqual(WorkoutSet(order: 0, reps: 0, weight: 0, timeSeconds: 45).type, .timed)
        let repAndTime = WorkoutSet(order: 0, reps: 8, weight: 0, timeSeconds: 45)
        XCTAssertEqual(repAndTime.type, .legacyMixed)
        XCTAssertEqual(SetDisplayFormatter(unit: .kilograms).string(
            reps: repAndTime.reps, weightInKilograms: repAndTime.weight,
            timeSeconds: repAndTime.timeSeconds, type: repAndTime.type
        ), "8 reps × 45 sec")

        let encoded = try JSONEncoder().encode(WorkoutSet(
            id: WorkoutSetID(rawValue: UUID(uuidString: "00000000-0000-4000-8000-000000000003")!),
            order: 0, reps: 0, weight: 0, timeSeconds: 45, type: .timed
        ))
        var payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        payload.removeValue(forKey: "type")
        payload["reps"] = 1
        let codablePlaceholder = try JSONDecoder().decode(
            WorkoutSet.self, from: JSONSerialization.data(withJSONObject: payload)
        )
        XCTAssertEqual(codablePlaceholder.type, .timed)
        XCTAssertEqual(codablePlaceholder.reps, 1)
    }

    // GYM-24: the first set of a new exercise is weighted so weight can be entered.
    @MainActor
    func testFirstSetOfNewExerciseIsWeightedAndLaterSetsCopyTheType() throws {
        let owner = UserID(rawValue: "owner")
        let date = LocalDate(year: 2026, month: 9, day: 4)
        let repository = InMemoryWorkoutRepository(userID: owner)
        _ = repository.createEmptyWorkout(on: date, at: .distantPast)
        let viewModel = WorkoutViewModel(
            repository: repository, initialDate: date, currentDate: date, calendar: mondayCalendar()
        )
        try viewModel.addExercise(SystemExerciseCatalog.all[0], to: date)
        let exerciseID = try XCTUnwrap(repository.workout(on: date)?.exercises.first?.id)

        try viewModel.addSet(to: exerciseID, on: date)
        let first = try XCTUnwrap(repository.workout(on: date)?.exercises.first?.sets.first)
        XCTAssertEqual(first.type, .weighted)

        try viewModel.setExerciseType(.timed, for: exerciseID, on: date)
        try viewModel.addSet(to: exerciseID, on: date)
        let sets = try XCTUnwrap(repository.workout(on: date)?.exercises.first?.sets)
        XCTAssertEqual(sets.map(\.type), [.timed, .timed])
    }

    // PR #30 review: a type change and edited values are saved in one write,
    // so invalid values leave every set of the exercise unchanged.
    @MainActor
    func testTypeChangeWithInvalidValuesLeavesExerciseUnchanged() throws {
        let date = LocalDate(year: 2026, month: 9, day: 4)
        let repository = InMemoryWorkoutRepository(userID: UserID(rawValue: "owner"))
        var workout = repository.createEmptyWorkout(on: date, at: .distantPast).workout
        let exerciseID = WorkoutExerciseID()
        workout.exercises = [WorkoutExercise(
            id: exerciseID, exerciseID: SystemExerciseCatalog.all[0].id, customName: nil, order: 0, isSkipped: false,
            sets: [WorkoutSet(order: 0, reps: 8, weight: 60, type: .weighted), WorkoutSet(order: 1, reps: 8, weight: 60, type: .weighted)]
        )]
        try repository.save(workout)
        let viewModel = WorkoutViewModel(repository: repository, initialDate: date, currentDate: date)
        let before = repository.workout(on: date)
        let setID = try XCTUnwrap(before?.exercises.first?.sets.first?.id)

        XCTAssertThrowsError(try viewModel.editSet(
            setID, in: exerciseID, on: date, reps: -1, weight: 0, timeSeconds: 0,
            type: .repsOnly, appliesTypeToExercise: true
        ))
        XCTAssertEqual(repository.workout(on: date), before)

        try viewModel.editSet(
            setID, in: exerciseID, on: date, reps: 10, weight: 0, timeSeconds: 0,
            type: .repsOnly, appliesTypeToExercise: true
        )
        let sets = try XCTUnwrap(repository.workout(on: date)?.exercises.first?.sets)
        XCTAssertEqual(sets.map(\.type), [.repsOnly, .repsOnly])
        XCTAssertEqual(sets.map(\.weight), [0, 0])
        XCTAssertEqual(sets.first?.reps, 10)
    }

    // GYM-37: failed listeners are re-attached with back-off or on foreground.
    func testListenerRestartBacksOffAndCapsAtOneMinute() {
        XCTAssertEqual((0..<8).map(FirestoreListenerRestarter.delay(forAttempt:)), [2, 4, 8, 16, 32, 60, 60, 60])
    }

    @MainActor
    func testFailedListenerRestartsOnceWhenTheAppReturnsToForeground() async {
        let restarted = expectation(description: "listener restarted")
        restarted.assertForOverFulfill = true
        var restartCount = 0
        let restarter = FirestoreListenerRestarter {
            restartCount += 1
            restarted.fulfill()
        }
        restarter.listenerFailed()
        restarter.listenerFailed()
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        await fulfillment(of: [restarted], timeout: 2)
        XCTAssertEqual(restartCount, 1)
        restarter.cancel()
    }

    // GYM-8: sign-out clears the local cache only once no offline write is waiting.
    func testUnconfirmedWritesAreDetectedUntilTheJournalIsEmpty() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("UnconfirmedWrites.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let user = UserID(rawValue: "owner")
        XCTAssertFalse(PendingMutationJournalStorage.hasUnconfirmedWrites(userID: user, directoryURL: directory))

        var journal = DurablePendingMutationJournal<String, String>(
            storageKey: PendingMutationJournalStorage.key(scope: "settings", userID: user),
            directoryURL: directory
        )
        var tracker = ScopedDocumentMutationTracker<String, String>()
        let ticket = tracker.begin(key: "default", baseline: .missing, attempted: .value("dark"))
        journal.record(ticket, attempted: .value("dark"))
        XCTAssertTrue(PendingMutationJournalStorage.hasUnconfirmedWrites(userID: user, directoryURL: directory))
        XCTAssertFalse(PendingMutationJournalStorage.hasUnconfirmedWrites(
            userID: UserID(rawValue: "someone-else"), directoryURL: directory
        ))
        // The Firestore cache is shared, so another account's sign-out must see these writes too.
        XCTAssertTrue(PendingMutationJournalStorage.hasUnconfirmedWritesForAnyAccount(directoryURL: directory))

        journal.complete(ticket, result: .accepted)
        XCTAssertFalse(PendingMutationJournalStorage.hasUnconfirmedWrites(userID: user, directoryURL: directory))
        XCTAssertFalse(PendingMutationJournalStorage.hasUnconfirmedWritesForAnyAccount(directoryURL: directory))
    }

    // GYM-29: weights are formatted without grouping and survive a no-edit round trip.
    func testDecimalInputTextRoundTripsWithoutGroupingOrDrift() throws {
        let english = Locale(identifier: "en_US")
        let russian = Locale(identifier: "ru_RU")
        XCTAssertEqual(DecimalInputText.text(for: 1000, locale: english), "1000")
        XCTAssertEqual(DecimalInputText.text(for: 1000, locale: russian), "1000")
        XCTAssertEqual(DecimalInputText.text(for: 0), "")
        XCTAssertEqual(DecimalInputText.value(from: DecimalInputText.text(for: 1000, locale: english)), 1000)
        XCTAssertEqual(DecimalInputText.value(from: DecimalInputText.text(for: 1000.5, locale: russian)), 1000.5)
        XCTAssertEqual(DecimalInputText.value(from: "1 000,5"), 1000.5)
        XCTAssertEqual(DecimalInputText.value(from: ""), 0)
        XCTAssertNil(DecimalInputText.value(from: "1.000,5"))
        XCTAssertNil(DecimalInputText.value(from: "abc"))

        // 20 kg shows as 44.09 lb; saving that unchanged text must keep exactly 20 kg.
        let shown = DecimalInputText.text(for: WeightUnit.pounds.displayWeight(fromCanonicalKilograms: 20))
        XCTAssertEqual(
            DecimalInputText.canonicalKilograms(from: shown, initialText: shown, initialKilograms: 20, unit: .pounds),
            20
        )
        let edited = try XCTUnwrap(DecimalInputText.canonicalKilograms(
            from: "100", initialText: shown, initialKilograms: 20, unit: .pounds
        ))
        XCTAssertEqual(edited, WeightUnit.pounds.canonicalKilograms(fromDisplayWeight: 100), accuracy: 0.000_001)
    }

    @MainActor
    func testLegacyMixedCodableCopyRepeatAndAddSetKeepRawValuesUntilAnExplicitTypeIsChosen() throws {
        let legacyID = WorkoutSetID(rawValue: UUID(uuidString: "00000000-0000-4000-8000-000000000011")!)
        let legacy = WorkoutSet(
            id: legacyID, order: 0, reps: 8, weight: 60, timeSeconds: 45, type: .legacyMixed
        )
        let encoded = try JSONEncoder().encode(legacy)
        var payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        payload.removeValue(forKey: "type")
        let legacyJSON = try JSONSerialization.data(withJSONObject: payload)
        let decoded = try JSONDecoder().decode(WorkoutSet.self, from: legacyJSON)
        XCTAssertEqual(decoded.type, .legacyMixed)
        XCTAssertEqual(decoded.reps, 8)
        XCTAssertEqual(decoded.weight, 60)
        XCTAssertEqual(decoded.timeSeconds, 45)

        let owner = UserID(rawValue: "owner")
        let sourceDate = LocalDate(year: 2026, month: 9, day: 4)
        let copyDate = LocalDate(year: 2026, month: 9, day: 5)
        let repository = InMemoryWorkoutRepository(userID: owner)
        var source = repository.createEmptyWorkout(on: sourceDate, at: .distantPast).workout
        let exerciseID = WorkoutExerciseID(rawValue: UUID(uuidString: "00000000-0000-4000-8000-000000000012")!)
        source.exercises = [WorkoutExercise(
            id: exerciseID, exerciseID: SystemExerciseCatalog.all[0].id, customName: nil,
            order: 0, isSkipped: false, sets: [decoded]
        )]
        try repository.save(source)
        let viewModel = WorkoutViewModel(
            repository: repository, initialDate: sourceDate, currentDate: sourceDate,
            calendar: mondayCalendar()
        )

        try viewModel.copyWorkout(from: sourceDate, to: copyDate)
        let copiedExercise = try XCTUnwrap(repository.workout(on: copyDate)?.exercises.first)
        let copied = try XCTUnwrap(copiedExercise.sets.first)
        XCTAssertEqual(copied.type, .legacyMixed)
        XCTAssertEqual(copied.reps, 8)
        XCTAssertEqual(copied.weight, 60)
        XCTAssertEqual(copied.timeSeconds, 45)

        let repeated = try viewModel.repeatWorkout(
            from: sourceDate,
            through: LocalDate(year: 2026, month: 9, day: 11),
            cadence: WorkoutRepeatCadence(intervalWeeks: 1)
        )
        let repeatedDate = try XCTUnwrap(repeated.createdDates.first)
        let repeatedSet = try XCTUnwrap(repository.workout(on: repeatedDate)?.exercises.first?.sets.first)
        XCTAssertEqual(repeatedSet.type, .legacyMixed)
        XCTAssertEqual(repeatedSet.reps, 8)
        XCTAssertEqual(repeatedSet.weight, 60)
        XCTAssertEqual(repeatedSet.timeSeconds, 45)

        try viewModel.addSet(to: copiedExercise.id, on: copyDate)
        let added = try XCTUnwrap(repository.workout(on: copyDate)?.exercises.first?.sets.last)
        XCTAssertEqual(added.type, .legacyMixed)
        XCTAssertEqual(added.reps, 8)
        XCTAssertEqual(added.weight, 60)
        XCTAssertEqual(added.timeSeconds, 45)

        // Existing mixed sets survive copy/repeat, but an individual set may
        // not change to a conflicting type while its siblings remain mixed.
        let beforeRejectedEdit = repository.workout(on: copyDate)
        XCTAssertThrowsError(try viewModel.editSet(
            added.id, in: copiedExercise.id, on: copyDate,
            reps: 10, weight: 70, timeSeconds: 30, type: .weighted
        )) { error in
            XCTAssertEqual(error as? ProgramPlanningError, .inconsistentSetType)
        }
        XCTAssertEqual(repository.workout(on: copyDate), beforeRejectedEdit)
    }

    func testSetTypesHideIrrelevantMetricsAndFormatterUsesOnlyTheChosenType() {
        XCTAssertEqual(WorkoutSetType.editableCases, [.weighted, .repsOnly, .timed])
        let timed = WorkoutSet(order: 0, reps: 10, weight: 30, timeSeconds: 45, type: .timed)
        XCTAssertEqual(timed.reps, 0)
        XCTAssertEqual(timed.weight, 0)
        XCTAssertEqual(SetDisplayFormatter(unit: .kilograms).string(
            reps: timed.reps, weightInKilograms: timed.weight, timeSeconds: timed.timeSeconds, type: timed.type
        ), "45 sec")

        let repsOnly = WorkoutSet(order: 0, reps: 12, weight: 50, timeSeconds: 20, type: .repsOnly)
        XCTAssertEqual(repsOnly.weight, 0)
        XCTAssertEqual(repsOnly.timeSeconds, 0)
        XCTAssertEqual(SetDisplayFormatter(unit: .kilograms).string(
            reps: repsOnly.reps, weightInKilograms: repsOnly.weight, timeSeconds: repsOnly.timeSeconds, type: repsOnly.type
        ), "12 reps")
    }

    // GYM-28: an empty workout cannot be repeated and nothing is created.
    @MainActor
    func testRepeatRejectsWorkoutWithoutSets() throws {
        let source = LocalDate(year: 2026, month: 9, day: 4)
        let repository = InMemoryWorkoutRepository(userID: UserID(rawValue: "owner"))
        _ = repository.createEmptyWorkout(on: source, at: .distantPast)
        let model = WorkoutViewModel(repository: repository, initialDate: source, currentDate: source)
        XCTAssertFalse(WorkoutViewModel.hasPlannedSets(try XCTUnwrap(repository.workout(on: source))))
        XCTAssertThrowsError(try model.repeatWorkout(
            from: source, through: LocalDate(year: 2026, month: 10, day: 2)
        )) { error in
            XCTAssertEqual(error as? ProgramPlanningError, .copySourceHasNoSets(source))
        }
        XCTAssertEqual(repository.workouts.count, 1)
    }

    @MainActor
    func testRepeatCadenceUsesTheRequestedWeekInterval() throws {
        let owner = UserID(rawValue: "owner")
        let source = LocalDate(year: 2026, month: 9, day: 4)
        let repository = InMemoryWorkoutRepository(userID: owner)
        try seedRepeatableWorkout(repository, on: source)
        let model = WorkoutViewModel(repository: repository, initialDate: source, currentDate: source)
        let result = try model.repeatWorkout(
            from: source,
            through: LocalDate(year: 2026, month: 10, day: 2),
            cadence: WorkoutRepeatCadence(intervalWeeks: 2)
        )
        XCTAssertEqual(result.createdDates, [
            LocalDate(year: 2026, month: 9, day: 18),
            LocalDate(year: 2026, month: 10, day: 2)
        ])
    }

    func testMonthGridUsesLocalDatesAndContainsSixFullWeeks() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Copenhagen")!
        let selected = LocalDate(year: 2026, month: 9, day: 4)
        let state = ProgramCalendarState(selectedDate: selected, currentDate: selected, calendar: calendar)
        let dates = state.monthDates(containing: selected)
        XCTAssertEqual(dates.count, 42)
        XCTAssertTrue(dates.contains(selected))
        XCTAssertEqual(dates.first?.day, 31)
        XCTAssertEqual(state.weekDates.first, LocalDate(year: 2026, month: 8, day: 31))
        XCTAssertEqual(state.weekDates.map(\.day), [31, 1, 2, 3, 4, 5, 6])
    }

    func testWeekAndMonthUseTheSameMondayFirstLocalDateSelection() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        var state = ProgramCalendarState(
            selectedDate: LocalDate(year: 2026, month: 9, day: 4),
            currentDate: LocalDate(year: 2026, month: 9, day: 4), calendar: calendar
        )
        let outsideMonth = LocalDate(year: 2026, month: 8, day: 31)
        XCTAssertTrue(state.monthDates(containing: state.selectedDate).contains(outsideMonth))
        state.select(outsideMonth)
        XCTAssertEqual(state.selectedDate, outsideMonth)
        XCTAssertEqual(state.weekDates.first, outsideMonth)
        state.moveWeek(by: 1)
        XCTAssertEqual(state.selectedDate, LocalDate(year: 2026, month: 9, day: 7))
        XCTAssertEqual(state.weekDates.first, LocalDate(year: 2026, month: 9, day: 7))
    }

    private func mondayCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Copenhagen")!
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }
}

final class PersistenceMutationTrackingTests: XCTestCase {
    private let firstDate = LocalDate(year: 2026, month: 10, day: 15)
    private let secondDate = LocalDate(year: 2026, month: 10, day: 16)

    func testRejectedMutationIsNotHiddenBySuccessfulWriteToAnotherDocument() {
        var tracker = ScopedDocumentMutationTracker<LocalDate, String>()
        let first = tracker.begin(key: firstDate, baseline: .value("first-server"), attempted: .value("first-local"))
        let second = tracker.begin(key: secondDate, baseline: .value("second-server"), attempted: .value("second-local"))

        XCTAssertEqual(tracker.complete(second, result: .accepted), .accepted)
        XCTAssertEqual(
            tracker.complete(first, result: .rejected),
            .rejected(restore: .value("first-server"), attempted: .value("first-local"))
        )
    }

    func testLatestRejectedMutationOnSameDocumentRestoresLastAcceptedValue() {
        var tracker = ScopedDocumentMutationTracker<LocalDate, String>()
        let first = tracker.begin(key: firstDate, baseline: .value("server"), attempted: .value("first"))
        let second = tracker.begin(key: firstDate, baseline: .value("first"), attempted: .value("second"))

        XCTAssertEqual(tracker.complete(first, result: .accepted), .accepted)
        XCTAssertEqual(
            tracker.complete(second, result: .rejected),
            .rejected(restore: .value("first"), attempted: .value("second"))
        )
    }

    func testOlderRejectedMutationIsSupersededByNewerFullDocumentWrite() {
        var tracker = ScopedDocumentMutationTracker<LocalDate, String>()
        let first = tracker.begin(key: firstDate, baseline: .value("server"), attempted: .value("first"))
        let second = tracker.begin(key: firstDate, baseline: .value("first"), attempted: .value("second"))

        XCTAssertEqual(tracker.complete(first, result: .rejected), .superseded)
        XCTAssertEqual(tracker.complete(second, result: .accepted), .accepted)
    }

    func testOlderRejectedMutationRemainsSupersededWhenNewerWriteFinishedFirst() {
        var tracker = ScopedDocumentMutationTracker<LocalDate, String>()
        let first = tracker.begin(key: firstDate, baseline: .value("server"), attempted: .value("first"))
        let second = tracker.begin(key: firstDate, baseline: .value("first"), attempted: .value("second"))

        XCTAssertEqual(tracker.complete(second, result: .accepted), .accepted)
        XCTAssertEqual(tracker.complete(first, result: .rejected), .superseded)
        XCTAssertFalse(tracker.hasPendingMutation(for: firstDate))
    }

    func testNewestRejectionRestoresOlderPendingFullDocument() {
        var tracker = ScopedDocumentMutationTracker<LocalDate, String>()
        let first = tracker.begin(key: firstDate, baseline: .value("server"), attempted: .value("first"))
        let second = tracker.begin(key: firstDate, baseline: .value("first"), attempted: .value("second"))

        XCTAssertEqual(
            tracker.complete(second, result: .rejected),
            .rejected(restore: .value("first"), attempted: .value("second"))
        )
        XCTAssertEqual(tracker.complete(first, result: .accepted), .accepted)
        XCTAssertFalse(tracker.hasPendingMutation(for: firstDate))
    }

    func testNewestRejectionRestoresNewerAcceptedValueBeforeOlderPendingValue() {
        var tracker = ScopedDocumentMutationTracker<LocalDate, String>()
        let first = tracker.begin(key: firstDate, baseline: .value("server"), attempted: .value("first"))
        let second = tracker.begin(key: firstDate, baseline: .value("first"), attempted: .value("second"))
        let third = tracker.begin(key: firstDate, baseline: .value("second"), attempted: .value("third"))

        XCTAssertEqual(tracker.complete(second, result: .accepted), .accepted)
        XCTAssertEqual(
            tracker.complete(third, result: .rejected),
            .rejected(restore: .value("second"), attempted: .value("third"))
        )
        XCTAssertEqual(tracker.complete(first, result: .accepted), .accepted)
    }

    func testRejectedDeleteRestoresDocument() {
        var tracker = ScopedDocumentMutationTracker<LocalDate, String>()
        let deletion = tracker.begin(key: firstDate, baseline: .value("server"), attempted: .missing)

        XCTAssertEqual(
            tracker.complete(deletion, result: .rejected),
            .rejected(restore: .value("server"), attempted: .missing)
        )
    }

    func testRestartedOfflineWriteIsAcceptedWhenStableSnapshotMatches() {
        withPendingMutationJournal { directoryURL, storageKey in
            var mutations = ScopedDocumentMutationTracker<LocalDate, String>()
            let ticket = mutations.begin(key: firstDate, baseline: .value("server"), attempted: .value("offline-change"))
            var journal = DurablePendingMutationJournal<LocalDate, String>(storageKey: storageKey, directoryURL: directoryURL)
            journal.record(ticket, attempted: .value("offline-change"))

            var restarted = DurablePendingMutationJournal<LocalDate, String>(storageKey: storageKey, directoryURL: directoryURL)
            XCTAssertTrue(restarted.reconcileRestarted(stableValues: [firstDate: "offline-change"]).isEmpty)
        }
    }

    func testRestartedOfflineWorkoutIsAcceptedWhenServerTruncatedTimestampsToMicroseconds() {
        withPendingMutationJournal { directoryURL, storageKey in
            let userID = UserID(rawValue: "sync-user")
            // Sub-microsecond fractions are lost by Firestore Timestamp storage.
            let precise = Date(timeIntervalSince1970: 1_790_000_000.123456789)
            let truncated = Date(timeIntervalSince1970: (precise.timeIntervalSince1970 * 1_000_000).rounded(.down) / 1_000_000)
            func workout(at date: Date) throws -> Workout {
                Workout(
                    id: WorkoutID(rawValue: UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!),
                    userID: userID,
                    localDate: firstDate,
                    exercises: [WorkoutExercise(
                        id: WorkoutExerciseID(rawValue: UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!),
                        exerciseID: ExerciseID(rawValue: UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!),
                        customName: nil,
                        order: 0,
                        isSkipped: false,
                        sets: [try WorkoutSet(
                            id: WorkoutSetID(rawValue: UUID(uuidString: "00000000-0000-0000-0000-0000000000D1")!),
                            order: 0, reps: 8, weight: 55.5, timeSeconds: 0, type: .weighted,
                            isCompleted: true, actualReps: 8, actualWeight: 55.5, actualTimeSeconds: 0,
                            actualType: .weighted, completedAt: date
                        )]
                    )],
                    createdAt: date,
                    updatedAt: date
                )
            }
            do {
                let attempted = try workout(at: precise)
                let stable = try workout(at: truncated)
                XCTAssertNotEqual(attempted, stable, "Precondition: the round trip is not bit-identical")

                var mutations = ScopedDocumentMutationTracker<LocalDate, Workout>()
                let ticket = mutations.begin(key: firstDate, baseline: .missing, attempted: .value(attempted))
                var journal = DurablePendingMutationJournal<LocalDate, Workout>(storageKey: storageKey, directoryURL: directoryURL)
                journal.record(ticket, attempted: .value(attempted))

                var restarted = DurablePendingMutationJournal<LocalDate, Workout>(storageKey: storageKey, directoryURL: directoryURL)
                XCTAssertTrue(restarted.reconcileRestarted(stableValues: [firstDate: stable]).isEmpty)
            } catch {
                XCTFail("Could not build workout fixture: \(error)")
            }
        }
    }

    func testSyncEquivalenceStillDetectsRealChangesAndLargeTimestampDifferences() {
        let base = Date(timeIntervalSince1970: 1_790_000_000)
        let first = BodyWeightMeasurement(
            userID: UserID(rawValue: "sync-user"), localDate: firstDate,
            weightInKilograms: 80, measuredAt: base, updatedAt: base
        )
        var changedWeight = first
        changedWeight.weightInKilograms = 81
        var changedTime = first
        changedTime.updatedAt = base.addingTimeInterval(1)
        var microsecondShift = first
        microsecondShift.updatedAt = base.addingTimeInterval(0.000_000_9)

        XCTAssertTrue(SyncEquivalence.isEquivalent(first, microsecondShift))
        XCTAssertFalse(SyncEquivalence.isEquivalent(first, changedWeight))
        XCTAssertFalse(SyncEquivalence.isEquivalent(first, changedTime))
        XCTAssertFalse(SyncEquivalence.isEquivalentDocument(PersistedDocument.value(first), .missing))
        XCTAssertTrue(SyncEquivalence.isEquivalentDocument(PersistedDocument<BodyWeightMeasurement>.missing, .missing))
    }

    func testRestartedOfflineWriteRemainsUnconfirmedAcrossLaunchesWhenStableSnapshotDiffers() {
        withPendingMutationJournal { directoryURL, storageKey in
            var mutations = ScopedDocumentMutationTracker<LocalDate, String>()
            let ticket = mutations.begin(key: firstDate, baseline: .value("server"), attempted: .value("offline-change"))
            var journal = DurablePendingMutationJournal<LocalDate, String>(storageKey: storageKey, directoryURL: directoryURL)
            journal.record(ticket, attempted: .value("offline-change"))

            var restarted = DurablePendingMutationJournal<LocalDate, String>(storageKey: storageKey, directoryURL: directoryURL)
            XCTAssertEqual(
                restarted.reconcileRestarted(stableValues: [firstDate: "server"]),
                [.init(key: firstDate, attempted: .value("offline-change"), stable: .value("server"))]
            )
            XCTAssertTrue(restarted.reconcileRestarted(stableValues: [firstDate: "server"]).isEmpty)
            var nextLaunch = DurablePendingMutationJournal<LocalDate, String>(storageKey: storageKey, directoryURL: directoryURL)
            XCTAssertEqual(
                nextLaunch.reconcileRestarted(stableValues: [firstDate: "server"]),
                [.init(key: firstDate, attempted: .value("offline-change"), stable: .value("server"))]
            )
        }
    }

    func testRestartedRejectedDeleteRetainsTombstoneForRecovery() {
        withPendingMutationJournal { directoryURL, storageKey in
            var mutations = ScopedDocumentMutationTracker<LocalDate, String>()
            let ticket = mutations.begin(key: firstDate, baseline: .value("server"), attempted: .missing)
            var journal = DurablePendingMutationJournal<LocalDate, String>(storageKey: storageKey, directoryURL: directoryURL)
            journal.record(ticket, attempted: .missing)

            var restarted = DurablePendingMutationJournal<LocalDate, String>(storageKey: storageKey, directoryURL: directoryURL)
            XCTAssertEqual(
                restarted.reconcileRestarted(stableValues: [firstDate: "server"]),
                [.init(key: firstDate, attempted: .missing, stable: .value("server"))]
            )
        }
    }

    func testAcceptedNewerJournalEntryRemovesOlderUnresolvedIntent() {
        withPendingMutationJournal { directoryURL, storageKey in
            var mutations = ScopedDocumentMutationTracker<LocalDate, String>()
            let first = mutations.begin(key: firstDate, baseline: .value("server"), attempted: .value("first"))
            let second = mutations.begin(key: firstDate, baseline: .value("first"), attempted: .value("second"))
            var journal = DurablePendingMutationJournal<LocalDate, String>(storageKey: storageKey, directoryURL: directoryURL)
            journal.record(first, attempted: .value("first"))
            journal.record(second, attempted: .value("second"))
            journal.complete(second, result: .accepted)

            var restarted = DurablePendingMutationJournal<LocalDate, String>(storageKey: storageKey, directoryURL: directoryURL)
            XCTAssertTrue(restarted.reconcileRestarted(stableValues: [firstDate: "second"]).isEmpty)
        }
    }

    @MainActor
    func testPersistenceFailurePublishedBeforeObservationIsReplayed() {
        let broadcaster = PersistenceFailureBroadcaster<String>()
        broadcaster.publish("permission denied")
        var received: [String] = []

        let observation = broadcaster.observe { received.append($0) }

        XCTAssertEqual(received, ["permission denied"])
        observation.cancel()
    }

    func testAccountDeletionPurgesEveryUserScopedPendingJournal() {
        withPendingMutationJournal { directoryURL, _ in
            let userID = UserID(rawValue: "deleted-user")
            for scope in PendingMutationJournalStorage.scopes {
                var mutations = ScopedDocumentMutationTracker<LocalDate, String>()
                let ticket = mutations.begin(key: firstDate, baseline: .value("server"), attempted: .value(scope))
                var journal = DurablePendingMutationJournal<LocalDate, String>(
                    storageKey: PendingMutationJournalStorage.key(scope: scope, userID: userID),
                    directoryURL: directoryURL
                )
                journal.record(ticket, attempted: .value(scope))
            }

            PendingMutationJournalStorage.purge(userID: userID, directoryURL: directoryURL)

            for scope in PendingMutationJournalStorage.scopes {
                var restarted = DurablePendingMutationJournal<LocalDate, String>(
                    storageKey: PendingMutationJournalStorage.key(scope: scope, userID: userID),
                    directoryURL: directoryURL
                )
                XCTAssertTrue(restarted.reconcileRestarted(stableValues: [firstDate: "server"]).isEmpty)
            }
        }
    }

    func testRetryStartsFromRestoredValueAndCanCommit() {
        var tracker = ScopedDocumentMutationTracker<LocalDate, String>()
        let rejected = tracker.begin(key: firstDate, baseline: .value("server"), attempted: .value("change"))
        XCTAssertEqual(
            tracker.complete(rejected, result: .rejected),
            .rejected(restore: .value("server"), attempted: .value("change"))
        )

        let retry = tracker.begin(key: firstDate, baseline: .value("server"), attempted: .value("change"))
        XCTAssertEqual(tracker.complete(retry, result: .accepted), .accepted)
        XCTAssertFalse(tracker.hasPendingMutation(for: firstDate))
    }

    func testRejectedPreferencesWriteRestoresConfirmedSettings() {
        let userID = UserID(rawValue: "owner")
        let confirmed = UserSettings(userID: userID, appearance: .system, weightUnit: .kilograms)
        let attempted = UserSettings(userID: userID, appearance: .dark, weightUnit: .pounds)
        var tracker = ScopedDocumentMutationTracker<String, UserSettings>()
        let ticket = tracker.begin(key: "default", baseline: .value(confirmed), attempted: .value(attempted))

        XCTAssertEqual(
            tracker.complete(ticket, result: .rejected),
            .rejected(restore: .value(confirmed), attempted: .value(attempted))
        )
    }

    func testRejectedCustomExerciseWriteRestoresConfirmedExercise() {
        let userID = UserID(rawValue: "owner")
        let id = ExerciseID()
        let confirmed = Exercise(id: id, name: "Press", category: nil, isSystem: false, createdByUserID: userID)
        let attempted = Exercise(id: id, name: "Chest Press", category: nil, isSystem: false, createdByUserID: userID)
        var tracker = ScopedDocumentMutationTracker<ExerciseID, Exercise>()
        let ticket = tracker.begin(key: id, baseline: .value(confirmed), attempted: .value(attempted))

        XCTAssertEqual(
            tracker.complete(ticket, result: .rejected),
            .rejected(restore: .value(confirmed), attempted: .value(attempted))
        )
    }

    func testRejectedBodyWeightWriteRestoresConfirmedMeasurement() {
        let userID = UserID(rawValue: "owner")
        let id = BodyWeightMeasurementID()
        let confirmed = BodyWeightMeasurement(
            id: id, userID: userID, localDate: firstDate, weightInKilograms: 80,
            measuredAt: .distantPast, updatedAt: .distantPast
        )
        let attempted = BodyWeightMeasurement(
            id: id, userID: userID, localDate: firstDate, weightInKilograms: 79,
            measuredAt: .distantPast, updatedAt: .distantFuture
        )
        var tracker = ScopedDocumentMutationTracker<BodyWeightMeasurementID, BodyWeightMeasurement>()
        let ticket = tracker.begin(key: id, baseline: .value(confirmed), attempted: .value(attempted))

        XCTAssertEqual(
            tracker.complete(ticket, result: .rejected),
            .rejected(restore: .value(confirmed), attempted: .value(attempted))
        )
    }

    func testRejectedWorkoutCompletionRestoresConfirmedVisualState() throws {
        let userID = UserID(rawValue: "owner")
        var confirmedSet = WorkoutSet(order: 0, reps: 8)
        let confirmed = Workout(
            id: WorkoutID(), userID: userID, localDate: firstDate,
            exercises: [WorkoutExercise(
                id: WorkoutExerciseID(), exerciseID: SystemExerciseCatalog.all[0].id,
                customName: nil, order: 0, isSkipped: false,
                sets: [confirmedSet]
            )],
            createdAt: .distantPast,
            updatedAt: .distantPast
        )
        confirmedSet.complete(at: .distantPast)
        var attempted = confirmed
        attempted.exercises[0].sets[0] = confirmedSet
        var tracker = ScopedDocumentMutationTracker<LocalDate, Workout>()
        let ticket = tracker.begin(key: firstDate, baseline: .value(confirmed), attempted: .value(attempted))

        let completion = tracker.complete(ticket, result: .rejected)
        guard case let .rejected(.value(restored), .value(retryValue)) = completion else {
            return XCTFail("Expected rejected workout mutation")
        }
        XCTAssertEqual(restored.completionStatus, .planned)
        XCTAssertEqual(retryValue.completionStatus, .completed)
    }

    @MainActor
    func testWorkoutFailureKeepsConfirmedVisualStateAndRetriesAttemptedCompletion() throws {
        let userID = UserID(rawValue: "owner")
        let repository = FailureReportingWorkoutRepository(userID: userID)
        var confirmedSet = WorkoutSet(order: 0, reps: 8)
        let confirmed = Workout(
            id: WorkoutID(), userID: userID, localDate: firstDate,
            exercises: [WorkoutExercise(
                id: WorkoutExerciseID(), exerciseID: SystemExerciseCatalog.all[0].id,
                customName: nil, order: 0, isSkipped: false, sets: [confirmedSet]
            )],
            createdAt: .distantPast, updatedAt: .distantPast
        )
        try repository.save(confirmed)
        let viewModel = WorkoutViewModel(repository: repository, initialDate: firstDate, currentDate: firstDate)
        confirmedSet.complete(at: .distantPast)
        var attempted = confirmed
        attempted.exercises[0].sets[0] = confirmedSet

        repository.emit(.saveRejected(attempted))

        XCTAssertEqual(viewModel.workouts.first?.completionStatus, .planned)
        XCTAssertEqual(viewModel.persistenceIssue?.title, "Workout change wasn’t saved")
        viewModel.retryPersistenceIssue()
        XCTAssertEqual(repository.savedWorkouts.last, attempted)
        XCTAssertEqual(viewModel.workouts.first?.completionStatus, .completed)
    }

    @MainActor
    func testIndependentWorkoutFailuresRemainQueuedUntilHandled() throws {
        let userID = UserID(rawValue: "owner")
        let repository = FailureReportingWorkoutRepository(userID: userID)
        let first = Workout(
            id: WorkoutID(), userID: userID, localDate: firstDate, exercises: [],
            createdAt: .distantPast, updatedAt: .distantPast
        )
        let second = Workout(
            id: WorkoutID(), userID: userID, localDate: secondDate, exercises: [],
            createdAt: .distantPast, updatedAt: .distantPast
        )
        let viewModel = WorkoutViewModel(repository: repository, initialDate: firstDate, currentDate: firstDate)

        repository.emit(.saveRejected(first))
        let firstIssueID = try XCTUnwrap(viewModel.persistenceIssue?.id)
        repository.emit(.saveRejected(second))
        XCTAssertEqual(viewModel.persistenceIssue?.id, firstIssueID)

        viewModel.retryPersistenceIssue()
        XCTAssertEqual(repository.savedWorkouts.last, first)
        XCTAssertNotNil(viewModel.persistenceIssue)
        viewModel.retryPersistenceIssue()
        XCTAssertEqual(repository.savedWorkouts.last, second)
        XCTAssertNil(viewModel.persistenceIssue)
    }

    @MainActor
    func testRepeatedFailuresForOneWorkoutShowOneIssueThatRetriesNewestIntent() throws {
        let userID = UserID(rawValue: "owner")
        let repository = FailureReportingWorkoutRepository(userID: userID)
        let older = Workout(
            id: WorkoutID(), userID: userID, localDate: firstDate, exercises: [],
            createdAt: .distantPast, updatedAt: Date(timeIntervalSince1970: 100)
        )
        var newer = older
        newer.updatedAt = Date(timeIntervalSince1970: 200)
        let other = Workout(
            id: WorkoutID(), userID: userID, localDate: secondDate, exercises: [],
            createdAt: .distantPast, updatedAt: .distantPast
        )
        let viewModel = WorkoutViewModel(repository: repository, initialDate: firstDate, currentDate: firstDate)

        repository.emit(.saveRejected(older))
        let firstIssueID = try XCTUnwrap(viewModel.persistenceIssue?.id)
        repository.emit(.saveRejected(other))
        repository.emit(.saveRejected(newer))
        XCTAssertEqual(viewModel.persistenceIssue?.id, firstIssueID, "Same-document failures keep one stable banner")

        viewModel.retryPersistenceIssue()
        XCTAssertEqual(repository.savedWorkouts.last, newer)
        viewModel.retryPersistenceIssue()
        XCTAssertEqual(repository.savedWorkouts.last, other)
        XCTAssertNil(viewModel.persistenceIssue, "Only one issue per document is queued")
    }

    @MainActor
    func testRetryAfterRejectionKeepsEditsMadeAfterTheRejection() throws {
        let userID = UserID(rawValue: "owner")
        let repository = FailureReportingWorkoutRepository(userID: userID)
        let rejected = Workout(
            id: WorkoutID(), userID: userID, localDate: firstDate, exercises: [],
            createdAt: .distantPast, updatedAt: Date(timeIntervalSince1970: 100)
        )
        var editedAfterRejection = rejected
        editedAfterRejection.exercises = [WorkoutExercise(
            id: WorkoutExerciseID(), exerciseID: SystemExerciseCatalog.all[0].id,
            customName: nil, order: 0, isSkipped: false, sets: [WorkoutSet(order: 0, reps: 5)]
        )]
        editedAfterRejection.updatedAt = Date(timeIntervalSince1970: 300)
        let viewModel = WorkoutViewModel(repository: repository, initialDate: firstDate, currentDate: firstDate)

        repository.emit(.saveRejected(rejected))
        try repository.save(editedAfterRejection)
        viewModel.retryPersistenceIssue()

        XCTAssertEqual(repository.savedWorkouts.last, editedAfterRejection)
        XCTAssertEqual(viewModel.workout(on: firstDate)?.exercises.count, 1)
    }

    @MainActor
    func testRetryDeleteOfAlreadyRemovedWorkoutDoesNotRequeueIssue() {
        let userID = UserID(rawValue: "owner")
        let repository = FailureReportingWorkoutRepository(userID: userID)
        let removed = Workout(
            id: WorkoutID(), userID: userID, localDate: firstDate, exercises: [],
            createdAt: .distantPast, updatedAt: .distantPast
        )
        let viewModel = WorkoutViewModel(repository: repository, initialDate: firstDate, currentDate: firstDate)

        repository.emit(.deleteRejected(removed))
        viewModel.retryPersistenceIssue()

        XCTAssertNil(viewModel.persistenceIssue)
    }

    @MainActor
    func testSettingsPersistenceFailureUsesRecoveryIssueAndRetriesValidValue() {
        let userID = UserID(rawValue: "owner")
        let repository = FailureReportingSettingsRepository(userID: userID)
        let viewModel = SettingsViewModel(repository: repository)
        var attempted = repository.settings
        attempted.appearance = .dark

        repository.emit(.saveRejected(attempted))

        XCTAssertEqual(viewModel.persistenceIssue?.title, "Settings weren’t saved")
        viewModel.retryPersistenceIssue()
        XCTAssertEqual(repository.savedSettings.last, attempted)
    }

    @MainActor
    func testCustomExercisePersistenceFailureRetriesExactExercise() {
        let userID = UserID(rawValue: "owner")
        let workoutRepository = FailureReportingWorkoutRepository(userID: userID)
        let exerciseRepository = FailureReportingCustomExerciseRepository(userID: userID)
        let viewModel = WorkoutViewModel(
            repository: workoutRepository,
            initialDate: firstDate,
            currentDate: firstDate,
            customExerciseRepository: exerciseRepository
        )
        let exercise = Exercise(
            id: ExerciseID(), name: "Cable Press", category: nil,
            isSystem: false, createdByUserID: userID
        )

        exerciseRepository.emit(.saveRejected(exercise))

        XCTAssertEqual(viewModel.persistenceIssue?.title, "Exercise wasn’t saved")
        viewModel.retryPersistenceIssue()
        XCTAssertEqual(exerciseRepository.savedExercises.last, exercise)
    }

    @MainActor
    func testBodyWeightPersistenceFailureRetriesExactMeasurement() {
        let userID = UserID(rawValue: "owner")
        let settingsRepository = FailureReportingSettingsRepository(userID: userID)
        let bodyWeightRepository = FailureReportingBodyWeightRepository(userID: userID)
        let viewModel = SettingsViewModel(
            repository: settingsRepository,
            bodyWeightRepository: bodyWeightRepository,
            currentDate: firstDate
        )
        let measurement = BodyWeightMeasurement(
            id: BodyWeightMeasurementID(), userID: userID, localDate: firstDate,
            weightInKilograms: 79, measuredAt: .distantPast, updatedAt: .distantPast
        )

        bodyWeightRepository.emit(.saveRejected(measurement))

        XCTAssertEqual(viewModel.persistenceIssue?.title, "Body weight wasn’t saved")
        viewModel.retryPersistenceIssue()
        XCTAssertEqual(bodyWeightRepository.savedMeasurements.last, measurement)
    }

    private func withPendingMutationJournal(
        _ body: (URL, String) -> Void
    ) {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PersistenceMutationTrackingTests.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directoryURL) }
        body(directoryURL, "pending")
    }
}

@MainActor
private final class FailureReportingWorkoutRepository: WorkoutRepository {
    private let base: InMemoryWorkoutRepository
    private let failures = PersistenceFailureBroadcaster<WorkoutPersistenceFailure>()
    private(set) var savedWorkouts: [Workout] = []

    init(userID: UserID) { base = InMemoryWorkoutRepository(userID: userID) }
    var userID: UserID { base.userID }
    var workouts: [Workout] { base.workouts }
    func observeWorkouts(_ observer: @escaping @MainActor ([Workout], WorkoutLoadState) -> Void) -> WorkoutObservation {
        base.observeWorkouts(observer)
    }
    func observePersistenceFailures(_ observer: @escaping @MainActor (WorkoutPersistenceFailure) -> Void) -> PersistenceFailureObservation {
        failures.observe(observer)
    }
    func workout(on date: LocalDate) -> Workout? { base.workout(on: date) }
    func createEmptyWorkout(on date: LocalDate, at timestamp: Date) -> WorkoutCreationResult {
        base.createEmptyWorkout(on: date, at: timestamp)
    }
    func save(_ workout: Workout) throws {
        savedWorkouts.append(workout)
        try base.save(workout)
    }
    func deleteWorkout(on date: LocalDate) throws { try base.deleteWorkout(on: date) }
    func emit(_ failure: WorkoutPersistenceFailure) { failures.publish(failure) }
}

@MainActor
private final class FailureReportingSettingsRepository: UserSettingsRepository {
    private let base: InMemoryUserSettingsRepository
    private let failures = PersistenceFailureBroadcaster<UserSettingsPersistenceFailure>()
    private(set) var savedSettings: [UserSettings] = []

    init(userID: UserID) { base = InMemoryUserSettingsRepository(userID: userID) }
    var userID: UserID { base.userID }
    var settings: UserSettings { base.settings }
    func observeSettings(_ observer: @escaping @MainActor (UserSettings) -> Void) -> UserSettingsObservation {
        base.observeSettings(observer)
    }
    func observePersistenceFailures(_ observer: @escaping @MainActor (UserSettingsPersistenceFailure) -> Void) -> PersistenceFailureObservation {
        failures.observe(observer)
    }
    func save(_ settings: UserSettings) throws {
        savedSettings.append(settings)
        try base.save(settings)
    }
    func saveAppearance(_ appearance: Appearance) throws {
        var updated = settings
        updated.appearance = appearance
        try save(updated)
    }
    func saveWeightUnit(_ weightUnit: WeightUnit) throws {
        var updated = settings
        updated.weightUnit = weightUnit
        try save(updated)
    }
    func emit(_ failure: UserSettingsPersistenceFailure) { failures.publish(failure) }
}

@MainActor
private final class FailureReportingCustomExerciseRepository: CustomExerciseRepository {
    private let base: InMemoryCustomExerciseRepository
    private let failures = PersistenceFailureBroadcaster<CustomExercisePersistenceFailure>()
    private(set) var savedExercises: [Exercise] = []

    init(userID: UserID) { base = InMemoryCustomExerciseRepository(userID: userID) }
    var userID: UserID { base.userID }
    var customExercises: [Exercise] { base.customExercises }
    func observeCustomExercises(_ observer: @escaping @MainActor ([Exercise]) -> Void) -> CustomExerciseObservation {
        base.observeCustomExercises(observer)
    }
    func observePersistenceFailures(_ observer: @escaping @MainActor (CustomExercisePersistenceFailure) -> Void) -> PersistenceFailureObservation {
        failures.observe(observer)
    }
    func save(_ exercise: Exercise) throws {
        savedExercises.append(exercise)
        try base.save(exercise)
    }
    func deleteCustomExercise(id: ExerciseID) throws { try base.deleteCustomExercise(id: id) }
    func emit(_ failure: CustomExercisePersistenceFailure) { failures.publish(failure) }
}

@MainActor
private final class FailureReportingBodyWeightRepository: BodyWeightRepository {
    private let base: InMemoryBodyWeightRepository
    private let failures = PersistenceFailureBroadcaster<BodyWeightPersistenceFailure>()
    private(set) var savedMeasurements: [BodyWeightMeasurement] = []

    init(userID: UserID) { base = InMemoryBodyWeightRepository(userID: userID) }
    var userID: UserID { base.userID }
    var measurements: [BodyWeightMeasurement] { base.measurements }
    func observeMeasurements(_ observer: @escaping @MainActor ([BodyWeightMeasurement]) -> Void) -> BodyWeightObservation {
        base.observeMeasurements(observer)
    }
    func observePersistenceFailures(_ observer: @escaping @MainActor (BodyWeightPersistenceFailure) -> Void) -> PersistenceFailureObservation {
        failures.observe(observer)
    }
    func save(_ measurement: BodyWeightMeasurement) throws {
        savedMeasurements.append(measurement)
        try base.save(measurement)
    }
    private(set) var restartListeningCount = 0
    func deleteMeasurement(id: BodyWeightMeasurementID) throws {
        try base.deleteMeasurement(id: id)
    }
    func restartListening() { restartListeningCount += 1 }
    func emit(_ failure: BodyWeightPersistenceFailure) { failures.publish(failure) }
}

private struct AnyCodingKeyForTests: CodingKey {
    let stringValue: String
    let intValue: Int? = nil
    init(_ stringValue: String) { self.stringValue = stringValue }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

/// A workout with one planned set; Repeat refuses an empty source (GYM-28).
@MainActor
private func seedRepeatableWorkout(_ repository: InMemoryWorkoutRepository, on date: LocalDate) throws {
    var workout = repository.createEmptyWorkout(on: date, at: .distantPast).workout
    workout.exercises = [WorkoutExercise(
        id: WorkoutExerciseID(), exerciseID: SystemExerciseCatalog.all[0].id, customName: nil,
        order: 0, isSkipped: false, sets: [WorkoutSet(order: 0, reps: 8)]
    )]
    try repository.save(workout)
}

// GYM-13: the shared optimistic store that backs every Firestore repository.
@MainActor
final class OptimisticDocumentStoreTests: XCTestCase {
    private struct SendFailed: Error {}

    private var restored: [(String, PersistedDocument<String>)] = []
    private var reported: [String] = []

    private func makeStore() -> OptimisticDocumentStore<String, String> {
        OptimisticDocumentStore<String, String>(
            collection: "tests",
            journalScope: "settings",
            userID: nil,
            restore: { [weak self] key, snapshot in self?.restored.append((key, snapshot)) },
            report: { [weak self] failure in
                switch failure {
                case let .saveRejected(value): self?.reported.append("saveRejected:\(value)")
                case let .deleteRejected(value): self?.reported.append("deleteRejected:\(value)")
                case let .deleteRejectedWithoutLocalCopy(key): self?.reported.append("deleteWithoutCopy:\(key)")
                case let .saveUnconfirmedAfterRestart(value): self?.reported.append("saveUnconfirmed:\(value)")
                case let .deleteUnconfirmedAfterRestart(value): self?.reported.append("deleteUnconfirmed:\(value)")
                }
            }
        )
    }

    func testRejectedSaveRestoresBaselineAndReportsAttemptedValue() {
        let store = makeStore()
        let ticket = store.begin(key: "a", baseline: .value("server"), attempted: .value("local"))
        store.complete(ticket, error: SendFailed())
        XCTAssertEqual(restored.map(\.0), ["a"])
        XCTAssertEqual(restored.map(\.1), [.value("server")])
        XCTAssertEqual(reported, ["saveRejected:local"])
    }

    func testRejectedDeleteReportsRemovedValueOrMissingLocalCopy() {
        let store = makeStore()
        store.complete(store.begin(key: "a", baseline: .value("kept"), attempted: .missing), error: SendFailed())
        store.complete(store.begin(key: "b", baseline: .missing, attempted: .missing), error: SendFailed())
        XCTAssertEqual(reported, ["deleteRejected:kept", "deleteWithoutCopy:b"])
    }

    func testAcceptedAndSupersededWritesNeitherRestoreNorReport() {
        let store = makeStore()
        let first = store.begin(key: "a", baseline: .value("server"), attempted: .value("first"))
        let second = store.begin(key: "a", baseline: .value("first"), attempted: .value("second"))
        store.complete(first, error: SendFailed())
        store.complete(second, error: nil)
        XCTAssertTrue(restored.isEmpty)
        XCTAssertTrue(reported.isEmpty)
    }

    func testWriteThatThrowsBeforeSendingRollsBackWithoutReporting() {
        let store = makeStore()
        let ticket = store.begin(key: "a", baseline: .missing, attempted: .value("local"))
        XCTAssertThrowsError(try store.write(ticket, documentID: "a") { _ in throw SendFailed() })
        XCTAssertEqual(restored.map(\.1), [.missing])
        XCTAssertTrue(reported.isEmpty)
    }

    // GYM-50 review: a Hebrew, Buddhist or Japanese system calendar must not
    // crash LocalDate (Hebrew month 13) or shift the stored year.
    func testLocalDateUsesGregorianDatesWhateverTheSystemCalendar() throws {
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Moscow"))
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = timeZone
        let instant = try XCTUnwrap(gregorian.date(from: DateComponents(year: 2026, month: 9, day: 1, hour: 12)))

        for identifier in [Calendar.Identifier.hebrew, .buddhist, .japanese, .islamicUmmAlQura] {
            var system = Calendar(identifier: identifier)
            system.timeZone = timeZone
            let date = LocalDate(date: instant, calendar: system)
            XCTAssertEqual(date, LocalDate(year: 2026, month: 9, day: 1), "\(identifier)")
            let roundTrip = try XCTUnwrap(date.date(in: system))
            XCTAssertEqual(LocalDate(date: roundTrip, calendar: gregorian), date, "\(identifier)")
            XCTAssertEqual(date.adding(weeks: 1, calendar: system), LocalDate(year: 2026, month: 9, day: 8), "\(identifier)")
            XCTAssertEqual(date.adding(months: 1, calendar: system), LocalDate(year: 2026, month: 10, day: 1), "\(identifier)")
        }
    }

    func testProgramWeekIsMondayToSundayWithANonGregorianSystemCalendar() {
        var hebrew = Calendar(identifier: .hebrew)
        hebrew.timeZone = TimeZone(secondsFromGMT: 3 * 3600)!
        let state = ProgramCalendarState(selectedDate: LocalDate(year: 2026, month: 9, day: 3), calendar: hebrew)
        XCTAssertEqual(state.weekDates.first, LocalDate(year: 2026, month: 8, day: 31))
        XCTAssertEqual(state.weekDates.last, LocalDate(year: 2026, month: 9, day: 6))
        XCTAssertEqual(state.calendar.identifier, .gregorian)
    }
}

// GYM-60: a Repeat series can be deleted, updated or moved in one action;
// started, completed and past workouts stay in history.
@MainActor
final class WorkoutSeriesTests: XCTestCase {
    private let owner = UserID(rawValue: "owner")
    private let today = LocalDate(year: 2026, month: 9, day: 4)
    private var weeks: [LocalDate] {
        (1...4).map { LocalDate(year: 2026, month: 9, day: 4).adding(weeks: $0, calendar: Self.calendar)! }
    }

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    private func makeSeries() throws -> (InMemoryWorkoutRepository, WorkoutViewModel) {
        let repository = InMemoryWorkoutRepository(userID: owner)
        try seedRepeatableWorkout(repository, on: today)
        let model = WorkoutViewModel(
            repository: repository, initialDate: today, currentDate: today, calendar: Self.calendar
        )
        let result = try model.repeatWorkout(from: today, through: weeks[3])
        XCTAssertEqual(result.createdDates, weeks)
        return (repository, model)
    }

    private func markStarted(_ date: LocalDate, in repository: InMemoryWorkoutRepository) throws {
        var workout = try XCTUnwrap(repository.workout(on: date))
        workout.exercises[0].sets[0].complete(at: .distantPast)
        try repository.save(workout)
    }

    func testSingleWorkoutHasNoSeries() throws {
        let repository = InMemoryWorkoutRepository(userID: owner)
        try seedRepeatableWorkout(repository, on: today)
        let model = WorkoutViewModel(repository: repository, initialDate: today, currentDate: today, calendar: Self.calendar)
        XCTAssertNil(model.seriesInfo(on: today))
        XCTAssertThrowsError(try model.deleteSeriesWorkouts(from: today)) { error in
            XCTAssertEqual(error as? ProgramPlanningError, .workoutNotInSeries(today))
        }
    }

    func testSeriesInfoCountsUpcomingPlannedWorkouts() throws {
        let (repository, model) = try makeSeries()
        try markStarted(weeks[1], in: repository)
        let info = try XCTUnwrap(model.seriesInfo(on: weeks[0]))
        XCTAssertEqual(info.workoutCount, 5)
        XCTAssertEqual(info.upcomingCount, 4)
    }

    func testDeleteThisAndFutureKeepsStartedWorkoutsAndEarlierOnes() throws {
        let (repository, model) = try makeSeries()
        try markStarted(weeks[1], in: repository)

        let result = try model.deleteSeriesWorkouts(from: weeks[0])

        XCTAssertEqual(result.changedDates, [weeks[0], weeks[2], weeks[3]])
        XCTAssertEqual(result.keptDates, [weeks[1]])
        XCTAssertNotNil(repository.workout(on: today))
        XCTAssertNotNil(repository.workout(on: weeks[1]))
        XCTAssertNil(repository.workout(on: weeks[0]))
        XCTAssertNil(repository.workout(on: weeks[3]))
        XCTAssertEqual(model.workouts.count, 2)
    }

    func testDeleteSeriesNeverTouchesPastWorkouts() throws {
        let (repository, _) = try makeSeries()
        // A week later the source day is history.
        let later = WorkoutViewModel(
            repository: repository, initialDate: weeks[0], currentDate: weeks[0], calendar: Self.calendar
        )
        let result = try later.deleteSeriesWorkouts(from: today)
        XCTAssertEqual(result.keptDates, [today])
        XCTAssertEqual(result.changedDates, weeks)
        XCTAssertNotNil(repository.workout(on: today))
    }

    func testApplyPlanUpdatesLaterPlannedWorkoutsOnly() throws {
        let (repository, model) = try makeSeries()
        try markStarted(weeks[1], in: repository)
        var edited = try XCTUnwrap(repository.workout(on: weeks[0]))
        edited.exercises[0].sets = [WorkoutSet(order: 0, reps: 12), WorkoutSet(order: 1, reps: 10)]
        try repository.save(edited)
        let startedBefore = repository.workout(on: weeks[1])
        let sourceBefore = repository.workout(on: today)

        let result = try model.applyPlanToSeries(from: weeks[0])

        XCTAssertEqual(result.changedDates, [weeks[2], weeks[3]])
        XCTAssertEqual(result.keptDates, [weeks[1]])
        for date in [weeks[2], weeks[3]] {
            let workout = try XCTUnwrap(repository.workout(on: date))
            XCTAssertEqual(workout.exercises.first?.sets.map(\.reps), [12, 10])
            XCTAssertNotNil(workout.seriesID)
        }
        XCTAssertEqual(repository.workout(on: weeks[1]), startedBefore)
        XCTAssertEqual(repository.workout(on: today), sourceBefore)
    }

    func testMoveSeriesShiftsPlannedWorkoutsAndSkipsOccupiedDays() throws {
        let (repository, model) = try makeSeries()
        let blocked = try XCTUnwrap(weeks[2].adding(days: 2, calendar: Self.calendar))
        _ = repository.createEmptyWorkout(on: blocked, at: .distantPast)
        model.select(weeks[0])
        let seriesID = try XCTUnwrap(repository.workout(on: weeks[0])?.seriesID)

        // The series is on Fridays; Sunday is two days later in the same week.
        let result = try model.moveSeries(from: weeks[0], toWeekday: 1)

        let moved = [weeks[0], weeks[1], weeks[3]].map { $0.adding(days: 2, calendar: Self.calendar)! }
        XCTAssertEqual(result.changedDates, moved)
        XCTAssertEqual(result.keptDates, [weeks[2]])
        for date in moved {
            XCTAssertEqual(repository.workout(on: date)?.seriesID, seriesID)
            XCTAssertEqual(repository.workout(on: date)?.exercises.first?.sets.first?.reps, 8)
        }
        XCTAssertNil(repository.workout(on: weeks[0]))
        XCTAssertNotNil(repository.workout(on: weeks[2]))
        XCTAssertNotNil(repository.workout(on: today))
        XCTAssertEqual(model.selectedDate, moved[0])
    }

    func testMoveSeriesRejectsAnInvalidWeekday() throws {
        let (_, model) = try makeSeries()
        for weekday in [0, 8] {
            XCTAssertThrowsError(try model.moveSeries(from: today, toWeekday: weekday)) { error in
                XCTAssertEqual(error as? ProgramPlanningError, .invalidSeriesMove)
            }
        }
    }

    // Review: after a partial move, each workout goes to the chosen day of
    // its own week, not by the anchor's offset.
    func testMoveSeriesTargetsTheChosenWeekdayOfEachWorkoutsWeek() throws {
        let (repository, model) = try makeSeries()
        let blocked = try XCTUnwrap(weeks[2].adding(days: 2, calendar: Self.calendar))
        _ = repository.createEmptyWorkout(on: blocked, at: .distantPast)
        _ = try model.moveSeries(from: weeks[0], toWeekday: 1)
        try repository.deleteWorkout(on: blocked)
        // weeks[2] stayed on Friday; the others are on Sunday.
        let sunday = try XCTUnwrap(weeks[0].adding(days: 2, calendar: Self.calendar))

        let result = try model.moveSeries(from: sunday, toWeekday: 2)

        let mondays = [weeks[0], weeks[1], weeks[2], weeks[3]].map { $0.adding(days: -4, calendar: Self.calendar)! }
        XCTAssertEqual(result.changedDates, mondays)
        for monday in mondays {
            XCTAssertNotNil(repository.workout(on: monday))
        }
    }

    // Review: completed sets inside a skipped exercise still count as history.
    func testSeriesActionsKeepWorkoutsWithSkippedOrCompletedExercises() throws {
        let (repository, model) = try makeSeries()
        var workout = try XCTUnwrap(repository.workout(on: weeks[1]))
        workout.exercises[0].sets[0].complete(at: .distantPast)
        workout.exercises[0].isSkipped = true
        workout.exercises.append(WorkoutExercise(
            id: WorkoutExerciseID(), exerciseID: SystemExerciseCatalog.all[1].id, customName: nil,
            order: 1, isSkipped: false, sets: [WorkoutSet(order: 0, reps: 5)]
        ))
        try repository.save(workout)
        XCTAssertEqual(workout.completionStatus, .planned)

        let result = try model.deleteSeriesWorkouts(from: weeks[0])

        XCTAssertEqual(result.keptDates, [weeks[1]])
        XCTAssertEqual(repository.workout(on: weeks[1]), workout)
    }

    func testFirestoreMappingKeepsTheSeriesLabel() throws {
        let seriesID = WorkoutSeriesID()
        let workout = Workout(
            id: WorkoutID(), userID: owner, localDate: today, exercises: [],
            createdAt: .distantPast, updatedAt: .distantPast, seriesID: seriesID
        )
        let document = FirestoreWorkoutDocument(workout: workout)
        XCTAssertEqual(document.seriesId, seriesID.rawValue.uuidString)
        XCTAssertEqual(try document.workout(userID: owner, documentDate: today, exercises: []).seriesID, seriesID)

        var single = workout
        single.seriesID = nil
        XCTAssertNil(FirestoreWorkoutDocument(workout: single).seriesId)

        let malformed = FirestoreWorkoutDocument(
            id: workout.id.rawValue.uuidString, localDate: today.description,
            createdAt: .distantPast, updatedAt: .distantPast, seriesId: "series-1"
        )
        XCTAssertNil(try malformed.workout(userID: owner, documentDate: today, exercises: []).seriesID)
    }
}
