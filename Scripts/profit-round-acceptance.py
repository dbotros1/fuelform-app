#!/usr/bin/env python3
"""
FuelForm Profit Round Acceptance Suite.
Run BEFORE and AFTER implementation to prove every requirement true/false.
"""
import json
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PASS = 0
FAIL = 0


def check(name: str, condition: bool, detail: str = ""):
    global PASS, FAIL
    if condition:
        PASS += 1
        print(f"PASS: {name}")
    else:
        FAIL += 1
        print(f"FAIL: {name}" + (f" — {detail}" if detail else ""))


def read_text(rel: str) -> str:
    p = ROOT / rel
    return p.read_text(encoding="utf-8") if p.exists() else ""


def extract_string_literals(swift_src: str) -> list[str]:
    # Strip comments first
    no_block = re.sub(r"/\*.*?\*/", "", swift_src, flags=re.S)
    no_line = re.sub(r"//.*", "", no_block)
    return re.findall(r'"((?:[^"\\]|\\.)*)"', no_line)


EMOJI_RE = re.compile(
    "[\U0001F300-\U0001FAFF\U00002600-\U000027BF\U0001F1E0-\U0001F1FF]"
)


def main():
    # 1. Photo meal logging with grams as stored truth
    estimator_path = ROOT / "FuelForm/Core/MealPhotoEstimator.swift"
    estimator_src = read_text("FuelForm/Core/MealPhotoEstimator.swift")
    nutrition_src = read_text("FuelForm/Views/NutritionViews.swift")
    check(
        "1a. MealPhotoEstimator exists with on-device Vision estimation",
        estimator_path.exists()
        and "VNClassifyImageRequest" in estimator_src
        and "public struct PhotoMealEstimateItem" in estimator_src,
        "Missing FuelForm/Core/MealPhotoEstimator.swift or VNClassifyImageRequest",
    )
    check(
        "1b. PhotoMealEstimateItem uses grams as stored truth and derives nutrients",
        "public var grams: Double" in estimator_src
        and "public let per100g: NutrientSet" in estimator_src
        and "per100g * (grams / 100.0)" in estimator_src
        and "e.servings = grams / 100.0" in estimator_src,
        "Grams must be canonical stored truth driving nutrients and FoodEntry.servings",
    )
    check(
        "1c. PhotoLogView estimates automatically from photo and allows adjusting grams",
        "MealPhotoEstimator.estimate(from:" in nutrition_src
        and "FuelForm does not guess from the photo" not in nutrition_src
        and "Amount in grams" in nutrition_src,
        "PhotoLogView must estimate from meal photo and let user adjust grams",
    )
    check(
        "1d. Manual logging, barcode scanner, food search, and text parser remain intact",
        "struct FoodSearchView" in nutrition_src
        and "struct BarcodeScannerView" in nutrition_src
        and "struct QuickAddView" in read_text("FuelForm/Views/LogView.swift")
        and 'Button("Estimate")' in nutrition_src
        and 'Button("Save estimate")' in nutrition_src,
        "Existing logging flows must remain intact",
    )

    # 2. Road to value + post-value paywall
    today_src = read_text("FuelForm/Views/TodayView.swift")
    paywall_src = read_text("FuelForm/Views/PaywallView.swift")
    onboarding_src = read_text("FuelForm/Views/OnboardingView.swift")
    check(
        "2a. Onboarding never presents paywall at the door",
        "presentPaywall" not in onboarding_src,
        "Onboarding must not show paywall",
    )
    check(
        "2b. ValueMomentPaywallGate enforces first meal + deficit before value prompt",
        "public enum ValueMomentPaywallGate" in read_text("FuelForm/Core/ProEntitlement.swift")
        and "shouldShowValuePrompt" in read_text("FuelForm/Core/ProEntitlement.swift")
        and "ValueMomentPaywallGate.shouldShowValuePrompt" in today_src,
        "ValueMomentPaywallGate must gate the Today value-moment paywall prompt",
    )
    check(
        "2c. Today shows first-meal prompt for new users before paywall",
        "Log your first meal" in today_src,
        "TodayView should guide brand-new users to log their first meal",
    )
    pro_ent_src = read_text("FuelForm/Core/ProEntitlement.swift")
    check(
        "2d. Paywall leads with free trial and marks Yearly as Best value",
        "PaywallPresentationSpec" in pro_ent_src
        and '"Best value"' in pro_ent_src
        and "yearlyBadgeText" in paywall_src
        and "trialLeadLine" in paywall_src
        and "day free trial" in pro_ent_src,
        "Paywall must lead with 14-day free trial and Best value on Yearly",
    )

    # 3. WHOOP reachable in <= 2 taps from Today without changing WHOOP connection
    check(
        "3a. TodayView has direct Connect WHOOP entry (<= 2 taps)",
        "Connect WHOOP" in today_src
        and "WhoopConnectView(profile: profile)" in today_src
        and "TodayNavigationContract" in read_text("FuelForm/Core/ProEntitlement.swift"),
        "TodayView must provide direct Connect WHOOP navigation",
    )
    whoop_diff = subprocess.run(
        ["git", "diff", "origin/cursor/walt-usability-reliability-4ef4", "--",
         "FuelForm/Core/WhoopAuth.swift", "FuelForm/Core/WhoopAPI.swift", "FuelForm/Core/WhoopConfig.swift"],
        cwd=ROOT, capture_output=True, text=True
    )
    check(
        "3b. WHOOP connection internals untouched (0 diff)",
        whoop_diff.returncode == 0 and whoop_diff.stdout.strip() == "",
        "WhoopAuth/WhoopAPI/WhoopConfig must not be modified",
    )

    # 4. Simple in-app funnel counting using only existing in-app tools
    analytics_src = read_text("FuelForm/Core/Analytics.swift")
    check(
        "4a. FunnelCounter counts all four funnel milestones in-app via UserDefaults",
        "public final class FunnelCounter" in analytics_src
        and "first_meal_logged" in analytics_src
        and "paywall_seen" in analytics_src
        and "trial_started" in analytics_src
        and "paid" in analytics_src
        and "FunnelCounter.shared.record(event)" in analytics_src,
        "FunnelCounter must track first_meal_logged, paywall_seen, trial_started, paid in Analytics.swift",
    )

    # 5. Deficit engine rules untouched
    deficit_diff = subprocess.run(
        ["git", "diff", "origin/cursor/walt-usability-reliability-4ef4", "--",
         "FuelForm/Core/DeficitEngine.swift", "FuelForm/Core/Reconciliation.swift", "FuelForm/Core/Dedupe.swift"],
        cwd=ROOT, capture_output=True, text=True
    )
    check(
        "5a. DeficitEngine, Reconciliation, and Dedupe untouched (0 diff)",
        deficit_diff.returncode == 0 and deficit_diff.stdout.strip() == "",
        "Deficit engine files must remain untouched",
    )

    # 6. Prices untouched ($2.99/mo, $29.99/yr, 14-day free trial)
    storekit = json.loads(read_text("FuelForm/FuelForm.storekit"))
    subs = {
        s["productID"]: s
        for g in storekit.get("subscriptionGroups", [])
        for s in g.get("subscriptions", [])
    }
    m = subs.get("com.fuelformapp.app.pro.monthly", {})
    y = subs.get("com.fuelformapp.app.pro.yearly", {})
    check(
        "6a. StoreKit prices and 14-day trial untouched ($2.99/mo, $29.99/yr, P14D)",
        m.get("displayPrice") == "2.99"
        and y.get("displayPrice") == "29.99"
        and m.get("introductoryOffer", {}).get("subscriptionPeriod") == "P14D"
        and y.get("introductoryOffer", {}).get("subscriptionPeriod") == "P14D",
        f"Unexpected StoreKit config: monthly={m.get('displayPrice')}, yearly={y.get('displayPrice')}",
    )

    # 7. Zero exclamation marks and zero emojis in all new/modified FuelForm app copy
    changed = subprocess.run(
        ["git", "status", "--porcelain", "FuelForm/"],
        cwd=ROOT, capture_output=True, text=True
    )
    app_files = []
    for line in changed.stdout.splitlines():
        if len(line) > 3:
            rel = line[3:].strip()
            if rel.endswith(".swift"):
                app_files.append(rel)
    bang_hits = []
    emoji_hits = []
    for rel in app_files:
        src = read_text(rel)
        for lit in extract_string_literals(src):
            if "!" in lit:
                bang_hits.append(f"{rel}: {lit}")
            if EMOJI_RE.search(lit):
                emoji_hits.append(f"{rel}: {lit}")
    check(
        "7a. Zero exclamation marks in modified/new FuelForm app string literals",
        len(bang_hits) == 0,
        f"Found '!': {bang_hits[:5]}",
    )
    check(
        "7b. Zero emojis in modified/new FuelForm app string literals",
        len(emoji_hits) == 0,
        f"Found emojis: {emoji_hits[:5]}",
    )

    # 8. Existing App Store readiness script passes
    readiness = subprocess.run(
        [sys.executable, str(ROOT / "Scripts/appstore-readiness.py"), str(ROOT)],
        capture_output=True, text=True
    )
    check(
        "8a. Scripts/appstore-readiness.py passes",
        readiness.returncode == 0 and "ALL CHECKS PASSED" in readiness.stdout,
        readiness.stdout + readiness.stderr,
    )

    print(f"\nTOTAL: {PASS} passed, {FAIL} failed")
    sys.exit(0 if FAIL == 0 else 1)


if __name__ == "__main__":
    main()
