import XCTest
@testable import FuelForm

final class WorkoutParserTests: XCTestCase {

    // MARK: - Strength parsing

    func testBenchThreeSetsFromSpec() {
        let result = WorkoutParser.parse("bench 185x8, 185x8, 205x5")
        XCTAssertEqual(result.exercises.count, 1)
        let exercise = result.exercises[0]
        XCTAssertEqual(exercise.name, "Bench Press")
        XCTAssertFalse(exercise.isCardio)
        XCTAssertEqual(exercise.sets.count, 3)
        // 185 lb = 83.91 kg, 205 lb = 92.99 kg
        XCTAssertEqual(exercise.sets[0].weightKg ?? -1, 83.91, accuracy: 0.01)
        XCTAssertEqual(exercise.sets[0].reps, 8)
        XCTAssertEqual(exercise.sets[1].weightKg ?? -1, 83.91, accuracy: 0.01)
        XCTAssertEqual(exercise.sets[1].reps, 8)
        XCTAssertEqual(exercise.sets[2].weightKg ?? -1, 92.99, accuracy: 0.01)
        XCTAssertEqual(exercise.sets[2].reps, 5)
    }

    func testBareWeightsDefaultToPounds() {
        let result = WorkoutParser.parse("squat 100x5")
        XCTAssertEqual(result.exercises.first?.sets.first?.weightKg ?? -1, 45.36, accuracy: 0.01)
    }

    func testKilogramInputUnit() {
        let result = WorkoutParser.parse("squat 100x5", inputUnit: .kg)
        XCTAssertEqual(result.exercises.count, 1)
        XCTAssertEqual(result.exercises[0].name, "Squat")
        XCTAssertEqual(result.exercises[0].sets.first?.weightKg ?? -1, 100, accuracy: 0.001)
        XCTAssertEqual(result.exercises[0].sets.first?.reps, 5)
    }

    func testExplicitKgInTextOverridesDefault() {
        let result = WorkoutParser.parse("deadlift 140kg x 3")
        XCTAssertEqual(result.exercises.first?.sets.first?.weightKg ?? -1, 140, accuracy: 0.001)
        XCTAssertEqual(result.exercises.first?.sets.first?.reps, 3)
    }

    func testSetsSeparatedByThen() {
        let result = WorkoutParser.parse("bench 185x8 then 185x8 then 205x5")
        XCTAssertEqual(result.exercises.count, 1)
        XCTAssertEqual(result.exercises[0].sets.count, 3)
    }

    func testMultipleExercisesSeparatedBySemicolon() {
        let result = WorkoutParser.parse("bench 185x8; squat 225x5")
        XCTAssertEqual(result.exercises.count, 2)
        XCTAssertEqual(result.exercises[0].name, "Bench Press")
        XCTAssertEqual(result.exercises[1].name, "Squat")
        XCTAssertEqual(result.exercises[1].sets.first?.weightKg ?? -1, 102.06, accuracy: 0.01)
    }

    func testMultipleExercisesSeparatedByNewline() {
        let result = WorkoutParser.parse("bench 185x8\ndeadlift 405x3")
        XCTAssertEqual(result.exercises.count, 2)
        XCTAssertEqual(result.exercises[1].name, "Deadlift")
        XCTAssertEqual(result.exercises[1].sets.first?.reps, 3)
    }

    func testMultipleExercisesSeparatedByThen() {
        let result = WorkoutParser.parse("bench 185x8 then squat 225x5")
        XCTAssertEqual(result.exercises.count, 2)
        XCTAssertEqual(result.exercises[0].name, "Bench Press")
        XCTAssertEqual(result.exercises[1].name, "Squat")
    }

    // MARK: - Aliases and names

    func testExerciseAliases() {
        XCTAssertEqual(WorkoutParser.parse("ohp 95x8").exercises.first?.name, "Overhead Press")
        XCTAssertEqual(WorkoutParser.parse("overhead press 95x8").exercises.first?.name, "Overhead Press")
        XCTAssertEqual(WorkoutParser.parse("row 135x10").exercises.first?.name, "Barbell Row")
        XCTAssertEqual(WorkoutParser.parse("pullup x10").exercises.first?.name, "Pull-Up")
        XCTAssertEqual(WorkoutParser.parse("pull-up x10").exercises.first?.name, "Pull-Up")
        XCTAssertEqual(WorkoutParser.parse("curl 30x12").exercises.first?.name, "Bicep Curl")
        XCTAssertEqual(WorkoutParser.parse("deadlift 405x3").exercises.first?.name, "Deadlift")
    }

    func testUnknownExerciseNameIsTitleCased() {
        let result = WorkoutParser.parse("incline press 50x10")
        XCTAssertEqual(result.exercises.first?.name, "Incline Press")
        XCTAssertEqual(result.exercises.first?.sets.first?.reps, 10)
    }

    func testBodyweightSetHasRepsAndNoWeight() {
        let result = WorkoutParser.parse("pullup x10")
        let set = result.exercises.first?.sets.first
        XCTAssertEqual(set?.reps, 10)
        XCTAssertNil(set?.weightKg)
    }

    // MARK: - RPE

    func testRPEWithAtSign() {
        let result = WorkoutParser.parse("bench 185x8 @8")
        XCTAssertEqual(result.exercises.first?.sets.first?.rpe ?? -1, 8, accuracy: 0.001)
    }

    func testRPEWithWord() {
        let result = WorkoutParser.parse("deadlift 405x3 rpe 9")
        XCTAssertEqual(result.exercises.first?.sets.first?.rpe ?? -1, 9, accuracy: 0.001)
        XCTAssertEqual(result.exercises.first?.sets.first?.reps, 3)
    }

    // MARK: - Cardio

    func testRanMilesAndMinutes() {
        let result = WorkoutParser.parse("ran 3 miles 27 min")
        XCTAssertEqual(result.exercises.count, 1)
        let exercise = result.exercises[0]
        XCTAssertEqual(exercise.name, "Running")
        XCTAssertTrue(exercise.isCardio)
        XCTAssertEqual(exercise.sets.count, 1)
        // 3 miles = 4.828032 km; 27 min = 1620 s
        XCTAssertEqual(exercise.sets[0].distanceKm ?? -1, 4.828, accuracy: 0.001)
        XCTAssertEqual(exercise.sets[0].durationSec ?? -1, 1620, accuracy: 0.001)
        XCTAssertEqual(result.totalDurationSec ?? -1, 1620, accuracy: 0.001)
    }

    func testRan5kInClockTime() {
        let result = WorkoutParser.parse("ran 5k in 24:30")
        let exercise = result.exercises.first
        XCTAssertEqual(exercise?.name, "Running")
        XCTAssertEqual(exercise?.sets.first?.distanceKm ?? -1, 5, accuracy: 0.001)
        // 24:30 = 24*60 + 30 = 1470 s
        XCTAssertEqual(exercise?.sets.first?.durationSec ?? -1, 1470, accuracy: 0.001)
    }

    func testCyclingMilesAndMinutes() {
        let result = WorkoutParser.parse("cycled 10 miles in 40 min")
        let exercise = result.exercises.first
        XCTAssertEqual(exercise?.name, "Cycling")
        XCTAssertEqual(exercise?.isCardio, true)
        // 10 miles = 16.09344 km; 40 min = 2400 s
        XCTAssertEqual(exercise?.sets.first?.distanceKm ?? -1, 16.093, accuracy: 0.001)
        XCTAssertEqual(exercise?.sets.first?.durationSec ?? -1, 2400, accuracy: 0.001)
    }

    func testSwimDurationOnly() {
        let result = WorkoutParser.parse("swim 30 min")
        let exercise = result.exercises.first
        XCTAssertEqual(exercise?.name, "Swimming")
        XCTAssertEqual(exercise?.sets.first?.durationSec ?? -1, 1800, accuracy: 0.001)
        XCTAssertNil(exercise?.sets.first?.distanceKm)
    }

    func testRunKilometersAndHourMinuteSecondTime() {
        let result = WorkoutParser.parse("run 10 km in 1:02:30")
        let exercise = result.exercises.first
        XCTAssertEqual(exercise?.sets.first?.distanceKm ?? -1, 10, accuracy: 0.001)
        // 1:02:30 = 3600 + 120 + 30 = 3750 s
        XCTAssertEqual(exercise?.sets.first?.durationSec ?? -1, 3750, accuracy: 0.001)
    }

    // MARK: - Break-it cases

    func testGarbageWordsProduceNoSets() {
        let result = WorkoutParser.parse("bench lots")
        XCTAssertTrue(result.exercises.isEmpty)
        XCTAssertFalse(result.unparsedRemainder.isEmpty)
    }

    func testEmptyStringProducesEmptyWorkout() {
        let result = WorkoutParser.parse("")
        XCTAssertTrue(result.exercises.isEmpty)
        XCTAssertEqual(result.unparsedRemainder, "")
        XCTAssertNil(result.totalDurationSec)
    }

    func testEmojiOnlyProducesNoExercises() {
        let result = WorkoutParser.parse("🔥🔥")
        XCTAssertTrue(result.exercises.isEmpty)
    }

    func testNegativeWeightIsRejected() {
        let result = WorkoutParser.parse("bench -185x8")
        XCTAssertTrue(result.exercises.isEmpty)
        for exercise in result.exercises {
            for set in exercise.sets {
                XCTAssertGreaterThanOrEqual(set.weightKg ?? 0, 0)
            }
        }
    }

    func testAbsurdWeightIsRejected() {
        let result = WorkoutParser.parse("bench 99999x8")
        XCTAssertTrue(result.exercises.isEmpty)
        for exercise in result.exercises {
            for set in exercise.sets {
                XCTAssertLessThanOrEqual(set.weightKg ?? 0, 2000)
            }
        }
    }

    func testAbsurdRepsAreRejected() {
        let result = WorkoutParser.parse("bench 185x99999")
        XCTAssertTrue(result.exercises.isEmpty)
    }

    func testZeroMileRunProducesNoDistanceSet() {
        let result = WorkoutParser.parse("ran 0 miles")
        XCTAssertTrue(result.exercises.isEmpty)
    }

    func testMixedValidAndGarbageKeepsValidExercise() {
        let result = WorkoutParser.parse("bench 185x8, lots")
        XCTAssertEqual(result.exercises.count, 1)
        XCTAssertEqual(result.exercises[0].sets.count, 1)
        XCTAssertFalse(result.unparsedRemainder.isEmpty)
    }
}
