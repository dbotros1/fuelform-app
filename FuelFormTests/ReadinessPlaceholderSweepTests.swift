import XCTest
@testable import FuelForm

/// Readiness gauntlet, placeholder sweep: nothing a user or App
/// Review can read may ship with placeholder text. This test walks
/// every text resource actually bundled into the app (markdown,
/// JSON, strings) and fails if any carries the classic markers.
/// The legal documents get a stricter marker list in the salvaged
/// LegalDocumentTests; this sweep is the wide net over the whole
/// bundle. A matching grep over the full source tree (all targets,
/// including Watch and widgets) was run by hand for the launch
/// report and found zero hits; this test keeps the shipped bundle
/// honest on every CI run.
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

    /// The bundled exercise dataset must load, be substantial, and
    /// carry real names — a stub or sample dataset would pass a
    /// naive load check, so assert on size and content shape.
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
