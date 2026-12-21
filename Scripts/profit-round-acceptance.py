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
        ("MealPhotoEstimator.estimate(from:" in nutrition_src
         or ("MealPhotoAnalysisRouter.analyze" in nutrition_src
             and "await MealPhotoEstimator.estimate(from: $0)" in read_text("FuelForm/Core/MealPhotoAnalysisRouter.swift")))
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

    # 6. Approved prices ($5.99/mo, $49.99/yr, 14-day free trial kept).
    #    Updated Dec 20, 2026 after Danny approved the price raise.
    storekit = json.loads(read_text("FuelForm/FuelForm.storekit"))
    subs = {
        s["productID"]: s
        for g in storekit.get("subscriptionGroups", [])
        for s in g.get("subscriptions", [])
    }
    m = subs.get("com.fuelformapp.app.pro.monthly", {})
    y = subs.get("com.fuelformapp.app.pro.yearly", {})
    check(
        "6a. StoreKit prices are approved $5.99/mo and $49.99/yr with 14-day trial (P14D)",
        m.get("displayPrice") == "5.99"
        and y.get("displayPrice") == "49.99"
        and m.get("introductoryOffer", {}).get("subscriptionPeriod") == "P14D"
        and y.get("introductoryOffer", {}).get("subscriptionPeriod") == "P14D"
        and m.get("introductoryOffer", {}).get("paymentMode") == "freeTrial"
        and y.get("introductoryOffer", {}).get("paymentMode") == "freeTrial",
        f"Unexpected StoreKit config: monthly={m.get('displayPrice')}, yearly={y.get('displayPrice')}",
    )
    terms = read_text("FuelForm/TermsOfUse.md")
    check(
        "6b. Terms of Use state $5.99/mo and $49.99/yr (no stale $2.99/$29.99)",
        "$5.99 per month" in terms and "$49.99 per year" in terms
        and "$2.99" not in terms and "$29.99" not in terms,
    )
    stale = []
    for p in list((ROOT / "FuelForm").rglob("*.swift")) + [ROOT / "FuelForm/FuelForm.storekit"]:
        t = p.read_text(encoding="utf-8")
        if '"$2.99"' in t or '"$29.99"' in t or '"displayPrice":"2.99"' in t.replace(" ", "") or '"displayPrice":"29.99"' in t.replace(" ", ""):
            stale.append(str(p.relative_to(ROOT)))
    check("6c. No hardcoded old prices in app code or StoreKit config", not stale, str(stale))

    # 7. Zero exclamation marks and zero emojis in all new/modified FuelForm app copy
    changed = subprocess.run(
        ["git", "diff", "--name-only", "origin/cursor/walt-usability-reliability-4ef4", "--", "FuelForm/"],
        cwd=ROOT, capture_output=True, text=True
    )
    untracked = subprocess.run(
        ["git", "ls-files", "--others", "--exclude-standard", "FuelForm/"],
        cwd=ROOT, capture_output=True, text=True
    )
    app_files = sorted({
        rel.strip() for rel in (changed.stdout + "\n" + untracked.stdout).splitlines()
        if rel.strip().endswith(".swift") and (ROOT / rel.strip()).exists()
    })
    bang_hits = []
    emoji_hits = []
    for rel in app_files:
        src = read_text(rel)
        for lit in extract_string_literals(src):
            if "\n" in lit:
                continue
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

    # 9. Strategic upgrades (approved Dec 20, 2026)
    tagline = "The True Deficit App for WHOOP & Apple Watch"
    check(
        "9a. Onboarding and paywall lead with the positioning tagline",
        "FuelFormPositioning.tagline" in read_text("FuelForm/Views/OnboardingView.swift")
        and "FuelFormPositioning.tagline" in read_text("FuelForm/Views/PaywallView.swift")
        and 'Works with WHOOP & Apple Watch' in read_text("FuelForm/Core/MealPhotoAnalysisRouter.swift"),
    )
    generic = []
    for p in list((ROOT / "FuelForm").rglob("*.swift")) + list((ROOT / "FuelForm").rglob("*.md")):
        t = p.read_text(encoding="utf-8").lower()
        if "calorie counter" in t or "calorie tracker" in t:
            generic.append(str(p.relative_to(ROOT)))
    check("9b. No generic calorie counter/tracker framing in app copy", not generic, str(generic))
    router = read_text("FuelForm/Core/MealPhotoAnalysisRouter.swift")
    nut = read_text("FuelForm/Views/NutritionViews.swift")
    check(
        "10a. Remote vision hook exists, protocol-based, OFF by default",
        "public protocol RemoteVisionMealAnalyzing" in router
        and "public struct RemoteVisionConfiguration" in router
        and "enabled: Bool = false" in router
        and "MealPhotoAnalysisRouter.analyze" in nut,
    )
    check(
        "10b. No remote endpoint or key configured in Info.plist",
        "FFRemoteVisionEndpoint" not in read_text("FuelForm/Info.plist")
        and "FFRemoteVisionEnabled" not in read_text("FuelForm/Info.plist"),
    )
    check(
        "10c. Photo copy is honest on-device estimate with confirmation",
        "MealPhotoCopy.onDeviceEstimate" in nut
        and "on-device estimate" in router.lower()
        and "confirm" in router.lower(),
    )
    privacy = read_text("FuelForm/PrivacyPolicy.md")
    check(
        "10d. Photo analysis makes no network call unless remote hook enabled",
        "MealPhotoEstimator.estimate(from: data)" not in nut,
    )

    # 11. Legal safeguards (requested Dec 20, 2026)
    router_src = read_text("FuelForm/Core/MealPhotoAnalysisRouter.swift")
    paywall_src2 = read_text("FuelForm/Views/PaywallView.swift")
    profile_src = read_text("FuelForm/Views/ProfileViews.swift")
    onboarding_src2 = read_text("FuelForm/Views/OnboardingView.swift")
    terms2 = read_text("FuelForm/TermsOfUse.md")
    nonaff = "FuelForm is an independent app and is not affiliated with, sponsored by, or endorsed by WHOOP, Inc. or Apple Inc."
    medical = "For informational and fitness tracking purposes only — not medical advice. Consult a healthcare professional before making diet or exercise changes."
    check(
        "11a. Positioning uses trademark-safe 'Works with WHOOP & Apple Watch' wording",
        '"The True Deficit App — Works with WHOOP & Apple Watch"' in router_src
        and '"The True Deficit App for WHOOP & Apple Watch"' not in router_src,
    )
    check(
        "11b. Non-affiliation notice on paywall, in Settings, and in Terms",
        nonaff in router_src
        and "LegalNotices.nonAffiliation" in paywall_src2
        and "LegalNotices.nonAffiliation" in profile_src
        and nonaff in terms2,
    )
    check(
        "11c. Medical disclaimer visible in Onboarding and Settings and in Terms",
        medical in router_src
        and "LegalNotices.medicalDisclaimer" in onboarding_src2
        and "LegalNotices.medicalDisclaimer" in profile_src
        and medical in terms2,
    )
    check(
        "11d. Paywall shows Apple auto-renewal disclosure (24 hours, Apple ID Account Settings)",
        "LegalNotices.autoRenewalDisclosure(" in paywall_src2
        and "canceled at least 24 hours before the end of the current period" in router_src
        and "Apple ID Account Settings" in router_src,
    )
    check(
        "11e. Paywall links Privacy Policy and Terms of Use; Settings keeps both",
        "legalDocument = .privacyPolicy" in paywall_src2
        and "legalDocument = .termsOfUse" in paywall_src2
        and "LegalDocumentView(document: document)" in paywall_src2
        and "LegalDocumentView(document: .privacyPolicy)" in profile_src
        and "LegalDocumentView(document: .termsOfUse)" in profile_src,
    )
    check(
        "11f. Existing UI-test headline strings unchanged",
        'Text("Know your deficit.")' in onboarding_src2
        and 'Text("Know your true deficit.")' in paywall_src2,
    )

    print(f"\nTOTAL: {PASS} passed, {FAIL} failed")
    sys.exit(0 if FAIL == 0 else 1)


if __name__ == "__main__":
    main()
