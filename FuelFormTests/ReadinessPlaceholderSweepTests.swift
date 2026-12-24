import XCTest
@testable import FuelForm

final class ReadinessPlaceholderSweepTests: XCTestCase {

    private let markers = ["lorem ipsum", "coming soon", "placeholder text", "sample text"]

    func testBundledTextResourcesContainNoPlaceholders() throws {
        let bundle = Bundle.main
        var checked = 0
        for ext in ["md", "json", "strings", "txt"] {
            let urls = bundle.urls(forResourcesWithExtension: ext, subdirectory: nil) ?? []
            for url in urls {
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                checked += 1
                let lowered = text.lowercased()
                for marker in markers {
                    XCTAssertFalse(lowered.contains(marker),
                                   "\(url.lastPathComponent) ships placeholder marker '\(marker)'")
                }
            }
        }
        XCTAssertGreaterThan(checked, 0,
                             "the sweep must actually find bundled text resources, otherwise it proves nothing")
    }

    func testExerciseDatasetIsRealAndSubstantial() {
        let all = ExerciseDatabase.shared.all
        XCTAssertGreaterThan(all.count, 100,
                             "the shipped dataset should hold hundreds of exercises, got \(all.count)")
        for exercise in all {
            XCTAssertFalse(exercise.name.trimmingCharacters(in: .whitespaces).isEmpty,
                           "every exercise needs a real name")
            XCTAssertFalse(exercise.name.lowercased().contains("lorem"),
                           "exercise names must not be placeholder text")
        }
    }
}
