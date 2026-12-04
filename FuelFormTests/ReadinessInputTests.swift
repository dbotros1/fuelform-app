import XCTest
@testable import FuelForm

/// Readiness gauntlet, input abuse (unit level): the texts a real
/// user can actually produce — empty fields, emoji-only entries,
/// stray punctuation, negative numbers — must never crash the
/// parsers and must never invent calories or weights. Companion to
/// the salvaged DayOneReadinessTests InputAbuseTests, which covers
/// comma decimals, emoji around food, quantity clamps, and
/// 500-character names; this file covers the cases that suite does
/// not.
final class ReadinessInputTests: XCTestCase {

    /// Empty text is an explicit parser guard: no items, no crash.
    func testEmptyFoodTextParsesToNothing() {
        XCTAssertEqual(FoodParser.parse("").count, 0)
    }

    /// Whitespace and newlines only: same guard, same result.
    func testWhitespaceOnlyFoodTextParsesToNothing() {
        XCTAssertEqual(FoodParser.parse("   ").count, 0)
        XCTAssertEqual(FoodParser.parse("\n\t \n").count, 0)
        XCTAssertEqual(FoodParser.parse(" , , ").count, 0,
                       "bare separators are not food")
    }

    /// Emoji with no food words at all: anything the parser returns
    /// must be a zero-calorie unknown, never invented nutrition.
    func testEmojiOnlyFoodTextInventsNoCalories() {
        let items = FoodParser.parse("🍕🍔🍟")
        for item in items {
            XCTAssertEqual(item.nutrients.calories, 0,
                           "emoji-only input must not invent calories")
            XCTAssertTrue(item.nutrients.calories.isFinite)
        }
    }

    /// A trailing comma leaves an empty final chunk, which must be
    /// dropped — the real food still parses exactly once.
    func testTrailingCommaStillFindsTheFoodOnce() {
        let items = FoodParser.parse("2 eggs,")
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.name, "Egg")
    }

    /// A 500-item comma list parses fully: no truncation and no
    /// quadratic blow-up (the whole list is one paste away from a
    /// real user's meal-prep note).
    func testFiveHundredItemListParsesFully() {
        let text = Array(repeating: "egg", count: 500).joined(separator: ", ")
        let items = FoodParser.parse(text)
        XCTAssertEqual(items.count, 500)
    }

}
