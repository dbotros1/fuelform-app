#!/usr/bin/env python3
"""App Store readiness check for FuelForm.

Runs on the project SOURCE tree (no Xcode, no built bundle needed) and
fails the build if anything App Store Connect / App Review commonly
rejects is missing or inconsistent. Wired as the first step of the
ios-testflight workflow in codemagic.yaml, so a failure here stops the
upload before any archive is produced.

History: FuelForm 1.0 (2) reached TestFlight only after five separate
one-at-a-time upload rejections (missing widget App ID/profile,
launch screen, watch icons, iPad orientation, watch-marketing icon
idiom). This script exists so that class of surprise never happens
again: every check below maps to a real App Store validation or a
documented review requirement.

Usage:  python3 Scripts/appstore-readiness.py [project-root]
Exit:   0 = ready, 1 = failures listed on stdout.
Stdlib only (plistlib + a hand-rolled PNG header reader), so it runs
on a stock Codemagic macOS image and on Linux.
"""

import json
import os
import plistlib
import re
import struct
import sys

FAILURES = []
NOTES = []


def fail(msg):
    FAILURES.append(msg)


def note(msg):
    NOTES.append(msg)


def read(path):
    with open(path, "r", encoding="utf-8", errors="replace") as fh:
        return fh.read()


def swift_sources(root, folders):
    """All .swift file contents under the given folders, as one string
    per folder (for per-target scans) plus a combined blob."""
    per_folder = {}
    for folder in folders:
        blob = []
        base = os.path.join(root, folder)
        for dirpath, _dirs, files in os.walk(base):
            for name in files:
                if name.endswith(".swift"):
                    blob.append(read(os.path.join(dirpath, name)))
        per_folder[folder] = "\n".join(blob)
    return per_folder


# ---------------------------------------------------------------- PNG

def png_info(path):
    """Return (width, height, has_alpha) for a PNG, or None if the
    file is not a readable PNG. Alpha = color type 4/6, or any tRNS
    chunk (palette/L/RGB transparency)."""
    try:
        with open(path, "rb") as fh:
            data = fh.read()
    except OSError:
        return None
    if len(data) < 33 or data[:8] != b"\x89PNG\r\n\x1a\n":
        return None
    width, height = struct.unpack(">II", data[16:24])
    color_type = data[25]
    has_alpha = color_type in (4, 6) or b"tRNS" in data
    return width, height, has_alpha


# ------------------------------------------------------------- checks

def check_icons(root, pbxproj):
    sets = [
        ("app", "FuelForm/Assets.xcassets/AppIcon.appiconset",
         ("universal", "ios-marketing")),
        ("watch", "FuelFormWatch/Assets.xcassets/AppIcon.appiconset",
         ("watch-marketing",)),
    ]
    for label, rel, marketing_idioms in sets:
        cj_path = os.path.join(root, rel, "Contents.json")
        if not os.path.exists(cj_path):
            fail("icons[%s]: missing %s" % (label, rel + "/Contents.json"))
            continue
        try:
            catalog = json.loads(read(cj_path))
        except ValueError as exc:
            fail("icons[%s]: Contents.json does not parse: %s" % (label, exc))
            continue
        marketing_ok = False
        for entry in catalog.get("images", []):
            fn = entry.get("filename")
            if not fn:
                continue
            size = entry.get("size", "")
            scale = float(str(entry.get("scale", "1x")).rstrip("x"))
            m = re.match(r"^([\d.]+)x([\d.]+)$", size)
            if not m:
                fail("icons[%s]: entry %s has unparsable size %r"
                     % (label, fn, size))
                continue
            exp = (round(float(m.group(1)) * scale),
                   round(float(m.group(2)) * scale))
            info = png_info(os.path.join(root, rel, fn))
            if info is None:
                fail("icons[%s]: %s is missing or not a PNG" % (label, fn))
                continue
            w, h, alpha = info
            if (w, h) != exp:
                fail("icons[%s]: %s is %dx%d, expected %dx%d"
                     % (label, fn, w, h, exp[0], exp[1]))
            if alpha:
                fail("icons[%s]: %s has transparency/alpha; App Store "
                     "icons must be fully opaque" % (label, fn))
            if exp == (1024, 1024) and entry.get("idiom") in marketing_idioms:
                marketing_ok = True
        if not marketing_ok:
            fail("icons[%s]: no 1024x1024 marketing icon with idiom in %s"
                 % (label, "/".join(marketing_idioms)))
    # Both the app and the watch target must name the catalog.
    count = pbxproj.count("ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;")
    if count < 2:
        fail("icons: ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon found "
             "%d time(s) in project.pbxproj; app and watch targets both "
             "need it (Debug + Release each)" % count)


def check_launch_screen(root):
    plist_path = os.path.join(root, "FuelForm/Info.plist")
    try:
        plist = plistlib.loads(read(plist_path).encode())
    except Exception as exc:  # plistlib raises several types
        fail("launch screen: FuelForm/Info.plist does not parse: %s" % exc)
        return
    if "UILaunchScreen" not in plist and "UILaunchStoryboardName" not in plist:
        fail("launch screen: FuelForm/Info.plist has neither "
             "UILaunchScreen nor UILaunchStoryboardName (iOS 27 SDK "
             "uploads are rejected without one)")
        return
    screen = plist.get("UILaunchScreen") or {}
    color = screen.get("UIColorName")
    if color:
        colorset = os.path.join(
            root, "FuelForm/Assets.xcassets", color + ".colorset",
            "Contents.json")
        if not os.path.exists(colorset):
            fail("launch screen: UILaunchScreen names color %r but %s "
                 "does not exist" % (color, colorset))


def check_orientations(pbxproj):
    values = re.findall(
        r"INFOPLIST_KEY_UISupportedInterfaceOrientations(?:_iPad)?"
        r"\s*=\s*\"([^\"]*)\"", pbxproj)
    if not values:
        fail("orientations: no UISupportedInterfaceOrientations found "
             "in project.pbxproj")
        return
    required = {"UIInterfaceOrientationPortrait",
                "UIInterfaceOrientationPortraitUpsideDown",
                "UIInterfaceOrientationLandscapeLeft",
                "UIInterfaceOrientationLandscapeRight"}
    full_screen = "INFOPLIST_KEY_UIRequiresFullScreen = YES" in pbxproj
    for value in values:
        have = set(value.split())
        if not full_screen and not required.issubset(have):
            fail("orientations: %r is missing %s (iPad multitasking "
                 "needs all four, or UIRequiresFullScreen)"
                 % (value, ", ".join(sorted(required - have))))


# API token -> usage-description keys it justifies/requires.
API_REQUIREMENTS = [
    ("HealthKit", [r"HKHealthStore", r"HKObserverQuery"],
     ["NSHealthShareUsageDescription", "NSHealthUpdateUsageDescription"]),
    ("Camera", [r"DataScannerViewController", r"AVCaptureDevice",
                r"VisionKit"],
     ["NSCameraUsageDescription"]),
    ("Motion", [r"CMMotionActivityManager", r"CMPedometer",
                r"CMMotionManager"],
     ["NSMotionUsageDescription"]),
    ("Location", [r"CLLocationManager"],
     ["NSLocationWhenInUseUsageDescription"]),
    ("Face ID", [r"deviceOwnerAuthenticationWithBiometrics"],
     ["NSFaceIDUsageDescription"]),
    ("Photo library", [r"PHPhotoLibrary"],
     ["NSPhotoLibraryUsageDescription"]),
    ("Microphone", [r"NSMicrophoneUsageDescription",  # placeholder guard
                    r"AVCaptureDevice.*audio", r"AVAudioRecorder"],
     ["NSMicrophoneUsageDescription"]),
    ("Bluetooth", [r"CBCentralManager"],
     ["NSBluetoothAlwaysUsageDescription"]),
    ("Contacts", [r"CNContactStore"], ["NSContactsUsageDescription"]),
    ("Calendars", [r"EKEventStore"], ["NSCalendarsUsageDescription"]),
    ("Speech recognition", [r"SFSpeechRecognizer"],
     ["NSSpeechRecognitionUsageDescription"]),
    ("Tracking", [r"ATTrackingManager"],
     ["NSUserTrackingUsageDescription"]),
]


def check_permission_strings(root, pbxproj, code_blob):
    present = {}
    for key, value in re.findall(
            r"INFOPLIST_KEY_(NS\w+UsageDescription)\s*=\s*\"([^\"]*)\"",
            pbxproj):
        present.setdefault(key, set()).add(value)
    # Physical Info.plists could carry them too.
    for rel in ("FuelForm/Info.plist",):
        try:
            plist = plistlib.loads(read(os.path.join(root, rel)).encode())
        except Exception:
            continue
        for key, value in plist.items():
            if key.startswith("NS") and key.endswith("UsageDescription"):
                present.setdefault(key, set()).add(str(value))

    justified = set()
    for api, tokens, keys in API_REQUIREMENTS:
        used = any(re.search(tok, code_blob) for tok in tokens
                   if tok != "NSMicrophoneUsageDescription")
        if not used:
            continue
        for key in keys:
            justified.add(key)
            if key not in present:
                fail("permissions: code uses %s but %s is not set "
                     "anywhere" % (api, key))
    for key, values in sorted(present.items()):
        if key not in justified:
            fail("permissions: %s is set but no code uses the matching "
                 "API — remove the string or the audit is lying" % key)
        for value in values:
            if len(value) < 30 or "FuelForm" not in value:
                fail("permissions: %s string %r is too short or does "
                     "not name the app; usage strings must be plain "
                     "and specific" % (key, value))
            if re.search(r"todo|lorem|placeholder", value, re.I):
                fail("permissions: %s string %r looks like a placeholder"
                     % (key, value))


def check_versions(pbxproj):
    marketing = set(re.findall(r"MARKETING_VERSION = ([\d.]+);", pbxproj))
    builds = set(re.findall(r"CURRENT_PROJECT_VERSION = (\d+);", pbxproj))
    if len(marketing) != 1:
        fail("versions: MARKETING_VERSION is not identical across all "
             "targets: %s" % sorted(marketing))
    if len(builds) != 1:
        fail("versions: CURRENT_PROJECT_VERSION is not identical "
             "across all targets: %s" % sorted(builds))
    expected_ids = {
        "com.fuelformapp.app",
        "com.fuelformapp.app.watchkitapp",
        "com.fuelformapp.app.watchkitapp.widgets",
        "com.fuelformapp.app.phonewidgets",
        "com.fuelformapp.app.tests",
        "com.fuelformapp.app.uitests",
    }
    found_ids = set(re.findall(
        r"PRODUCT_BUNDLE_IDENTIFIER = ([\w.]+);", pbxproj))
    if found_ids != expected_ids:
        fail("bundle IDs: expected %s, found %s"
             % (sorted(expected_ids), sorted(found_ids)))


REQUIRED_REASON_APIS = [
    ("UserDefaults", r"UserDefaults",
     "NSPrivacyAccessedAPICategoryUserDefaults"),
    ("System boot time", r"systemUptime|mach_absolute_time|KERN_BOOTTIME",
     "NSPrivacyAccessedAPICategorySystemBootTime"),
    ("Disk space", r"volumeAvailableCapacity|systemFreeSize|systemSize",
     "NSPrivacyAccessedAPICategoryDiskSpace"),
    ("File timestamps",
     r"contentModificationDateKey|creationDateKey|attributesOfItem",
     "NSPrivacyAccessedAPICategoryFileTimestamp"),
]


def check_privacy_manifests(root, per_folder):
    folders = ["FuelForm", "FuelFormWatch", "FuelFormWatchWidgets",
               "FuelFormPhoneWidgets"]
    for folder in folders:
        rel = os.path.join(folder, "PrivacyInfo.xcprivacy")
        path = os.path.join(root, rel)
        if not os.path.exists(path):
            fail("privacy: %s is missing — every target that touches a "
                 "required-reason API needs its own manifest" % rel)
            continue
        try:
            manifest = plistlib.loads(read(path).encode())
        except Exception as exc:
            fail("privacy: %s does not parse: %s" % (rel, exc))
            continue
        if manifest.get("NSPrivacyTracking") is not False:
            fail("privacy: %s must declare NSPrivacyTracking = false "
                 "(the app has no tracking)" % rel)
        declared = {entry.get("NSPrivacyAccessedAPIType")
                    for entry in manifest.get("NSPrivacyAccessedAPITypes",
                                              [])}
        code = per_folder.get(folder, "")
        for api, token, category in REQUIRED_REASON_APIS:
            if re.search(token, code) and category not in declared:
                fail("privacy: %s code uses %s but %s does not declare "
                     "%s" % (folder, api, rel, category))


def check_encryption(root, pbxproj):
    try:
        plist = plistlib.loads(
            read(os.path.join(root, "FuelForm/Info.plist")).encode())
    except Exception:
        plist = {}
    if plist.get("ITSAppUsesNonExemptEncryption") is not False:
        fail("encryption: FuelForm/Info.plist must set "
             "ITSAppUsesNonExemptEncryption = false (the app uses "
             "only standard HTTPS/TLS) or every upload prompts for "
             "export compliance")
    count = pbxproj.count(
        "INFOPLIST_KEY_ITSAppUsesNonExemptEncryption = NO;")
    if count < 2:
        fail("encryption: watch target needs "
             "INFOPLIST_KEY_ITSAppUsesNonExemptEncryption = NO in "
             "Debug and Release (found %d)" % count)


def _debug_only_prints(path, text):
    """Yield line numbers of print( calls that are NOT guarded by an
    #if DEBUG (or the #else of #if !DEBUG)."""
    bad = []
    stack = []  # frames: (mentions_debug, negated, in_else)
    for lineno, line in enumerate(text.splitlines(), 1):
        stripped = line.strip()
        m = re.match(r"#if\s+(.*)", stripped)
        if m:
            cond = m.group(1)
            stack.append(("DEBUG" in cond, cond.strip().startswith("!"),
                          False))
            continue
        if stripped.startswith("#else"):
            if stack:
                mentions, negated, _ = stack[-1]
                stack[-1] = (mentions, negated, True)
            continue
        if stripped.startswith("#endif"):
            if stack:
                stack.pop()
            continue
        if re.search(r"(?<![A-Za-z_])print\s*\(", line):
            guarded = any(
                (mentions and not in_else) or (mentions and negated
                                               and in_else)
                for mentions, negated, in_else in stack)
            if not guarded:
                bad.append(lineno)
    return bad


def check_release_hygiene(root, pbxproj, code_blob, per_folder):
    # -- StoreKit test config must not ride along with Release.
    scheme_path = os.path.join(
        root, "FuelForm.xcodeproj/xcshareddata/xcschemes/"
              "FuelForm.xcscheme")
    scheme = read(scheme_path)
    for action in ("ArchiveAction", "ProfileAction"):
        m = re.search(r"<%s.*?</%s>" % (action, action), scheme, re.S)
        if m and "StoreKitConfigurationFileReference" in m.group(0):
            fail("release hygiene: the scheme's %s references the test "
                 "StoreKit configuration file" % action)
    # The .storekit file may be a resource of the TEST targets only.
    phases = dict(re.findall(
        r"([0-9A-F]{24}) /\* Resources \*/ = \{isa = "
        r"PBXResourcesBuildPhase;.*?files = \((.*?)\);", pbxproj, re.S))
    targets = re.findall(
        r"([0-9A-F]{24}) /\* (\w+) \*/ = \{\s*isa = PBXNativeTarget;"
        r".*?buildPhases = \((.*?)\);", pbxproj, re.S)
    for _tid, name, phase_list in targets:
        if "Test" in name:
            continue
        for pid in re.findall(r"([0-9A-F]{24}) /\*", phase_list):
            if "storekit" in phases.get(pid, ""):
                fail("release hygiene: target %s has the test StoreKit "
                     "configuration file in its Resources phase" % name)

    # -- WHOOP: a Release build must default to Live, never to mock.
    whoop = read(os.path.join(root, "FuelForm/Core/WhoopConfig.swift"))
    m = re.search(r"var defaultDataSource[^{]*\{(.*?)\n    \}", whoop, re.S)
    if not m:
        fail("release hygiene: could not find defaultDataSource in "
             "WhoopConfig.swift to verify the Release default")
    else:
        body = m.group(1)
        parts = body.split("#else", 1)
        release_part = parts[1] if len(parts) > 1 else ""
        if "return .mock" in release_part:
            fail("release hygiene: WhoopConfig.defaultDataSource "
                 "returns .mock in a Release build — TestFlight users "
                 "would see demo WHOOP data presented as real")
        if "return .live" not in release_part:
            fail("release hygiene: WhoopConfig.defaultDataSource does "
                 "not return .live in its Release branch")

    # -- No unguarded print() in shipped sources.
    folders = ["FuelForm", "FuelFormWatch", "FuelFormWatchWidgets",
               "FuelFormPhoneWidgets"]
    for folder in folders:
        base = os.path.join(root, folder)
        for dirpath, _dirs, files in os.walk(base):
            for name in files:
                if name.endswith(".swift"):
                    path = os.path.join(dirpath, name)
                    for lineno in _debug_only_prints(path, read(path)):
                        fail("release hygiene: unguarded print() at "
                             "%s:%d — logging in Release must be "
                             "#if DEBUG gated"
                             % (os.path.relpath(path, root), lineno))

    # -- Fresh-install honesty tripwires. These guard the rules that
    #    a fresh install starts EMPTY (Dec 3, 2026: build 1.0 (2)
    #    showed a fictional Recovery 11% and a fabricated −24.1 lb
    #    month). They are deliberately textual: if a future refactor
    #    removes the rule, it must remove the marker too, and this
    #    check then fails the upload until a human re-audits.
    energy = read(os.path.join(root, "FuelForm/Core/AppState+Energy.swift"))
    if "REAL-DATA RULE" not in energy:
        fail("fresh install: AppState+Energy.swift no longer carries "
             "the REAL-DATA RULE marker — dayEnergySeries must only "
             "count days with real recorded data (measured burn or "
             "food logs); unmeasured days must not be filled with "
             "estimates")
    deficit = read(os.path.join(root, "FuelForm/Core/DeficitEngine.swift"))
    if "maxPlausibleDailyNetKcal" not in deficit:
        fail("fresh install: DeficitEngine.swift no longer has the "
             "maxPlausibleDailyNetKcal sanity cap on fat/weight "
             "change estimates")
    design = read(os.path.join(root, "FuelForm/Views/DesignSystem.swift"))
    today_view = read(os.path.join(root, "FuelForm/Views/TodayView.swift"))
    if "SampleDataBanner" not in design:
        fail("fresh install: DesignSystem.swift no longer defines "
             "SampleDataBanner — every screen showing WHOOP-derived "
             "numbers must label them while the mock source is active")
    if today_view.count("SampleDataBanner()") < 2:
        fail("fresh install: TodayView.swift must show "
             "SampleDataBanner in both TodayView and SourcesView "
             "while the WHOOP source is mock")
    snapshot = read(os.path.join(root, "FuelForm/Core/WidgetSnapshot.swift"))
    phone_widgets = read(os.path.join(
        root, "FuelFormPhoneWidgets/FuelFormPhoneWidgets.swift"))
    if "ff.whoopSampleData" not in snapshot or \
            "ff.whoopSampleData" not in phone_widgets:
        fail("fresh install: the widget sample-data flag "
             "(ff.whoopSampleData) must be written by TodaySnapshot "
             "and read by the phone widgets so Home Screen numbers "
             "are labeled 'Sample data' in mock mode")

    # -- Trial length: App Store Connect carries a 14-day free trial
    #    on both Pro products. The paywall derives its trial text
    #    from the StoreKit product (dynamic), but hardcoded strings
    #    elsewhere once said 7 days in three places. Any recurrence
    #    fails the upload.
    for dirpath, _dirs, files in os.walk(os.path.join(root, "FuelForm")):
        for name in files:
            if not (name.endswith(".swift") or name.endswith(".md")):
                continue
            text = read(os.path.join(dirpath, name))
            for bad in ("7 days free", "7-day free trial"):
                if bad in text:
                    fail("trial: %s still says '%s' — the Pro trial "
                         "is 14 days (App Store Connect); hardcoded "
                         "trial text must match, or derive it from "
                         "the StoreKit product like the paywall does"
                         % (os.path.join(dirpath, name), bad))

    # -- Background modes must have a real implementation.
    bg_requirements = {
        "fetch": r"BGTaskScheduler|BGAppRefreshTask|"
                 r"setMinimumBackgroundFetchInterval",
        "remote-notification": r"registerForRemoteNotifications|"
                               r"didReceiveRemoteNotification",
        "location": r"CLLocationManager",
        "bluetooth-central": r"CBCentralManager",
        "bluetooth-peripheral": r"CBPeripheralManager",
        "audio": r"AVAudioSession",
        "voip": r"PKPushRegistry|PushKit",
    }
    modes = set()
    for value in re.findall(
            r"INFOPLIST_KEY_UIBackgroundModes\s*=\s*\"?([\w\- ]+)\"?;",
            pbxproj):
        modes.update(value.split())
    for mode in sorted(modes):
        token = bg_requirements.get(mode)
        if token is None:
            fail("background modes: UIBackgroundModes value %r is not "
                 "recognized by this check — verify it by hand and "
                 "extend the script" % mode)
        elif not re.search(token, code_blob):
            fail("background modes: UIBackgroundModes declares %r but "
                 "no matching implementation exists in the code" % mode)

    # -- Entitlements must match what the code actually uses.
    entitlements = {
        "FuelForm": "Config/FuelForm.entitlements",
        "FuelFormWatch": "Config/FuelFormWatch.entitlements",
        "FuelFormWatchWidgets": "Config/FuelFormWidgets.entitlements",
        "FuelFormPhoneWidgets": "Config/FuelFormWidgets.entitlements",
    }
    for folder, ent_rel in entitlements.items():
        code = per_folder.get(folder, "")
        ent = read(os.path.join(root, ent_rel))
        for group in sorted(set(re.findall(r"\"(group\.[\w.\-]+)\"",
                                           code))):
            if group not in ent:
                fail("entitlements: %s code uses app group %s but %s "
                     "does not list it" % (folder, group, ent_rel))
        if "HKHealthStore" in code and \
                "com.apple.developer.healthkit" not in ent:
            fail("entitlements: %s uses HealthKit but %s lacks the "
                 "healthkit entitlement" % (folder, ent_rel))
    app_ent = read(os.path.join(root, "Config/FuelForm.entitlements"))
    app_code = per_folder.get("FuelForm", "")
    for container in sorted(set(re.findall(
            r"cloudKitDatabase: \.private\(\"([^\"]+)\"\)", app_code))):
        if container not in app_ent:
            fail("entitlements: code uses CloudKit container %s but "
                 "Config/FuelForm.entitlements does not list it"
                 % container)
    if "SignInWithAppleButton" in app_code and \
            "com.apple.developer.applesignin" not in app_ent:
        fail("entitlements: code uses Sign in with Apple but "
             "Config/FuelForm.entitlements lacks the applesignin "
             "entitlement")


def main():
    root = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else \
        os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    pbxproj = read(os.path.join(
        root, "FuelForm.xcodeproj/project.pbxproj"))
    folders = ["FuelForm", "FuelFormWatch", "FuelFormWatchWidgets",
               "FuelFormPhoneWidgets"]
    per_folder = swift_sources(root, folders)
    code_blob = "\n".join(per_folder.values())

    check_icons(root, pbxproj)
    check_launch_screen(root)
    check_orientations(pbxproj)
    check_permission_strings(root, pbxproj, code_blob)
    check_versions(pbxproj)
    check_privacy_manifests(root, per_folder)
    check_encryption(root, pbxproj)
    check_release_hygiene(root, pbxproj, code_blob, per_folder)

    for msg in NOTES:
        print("note: " + msg)
    if FAILURES:
        print("App Store readiness: FAILED (%d problem(s)):"
              % len(FAILURES))
        for msg in FAILURES:
            print("  FAIL: " + msg)
        return 1
    print("App Store readiness: ALL CHECKS PASSED")
    return 0


if __name__ == "__main__":
    sys.exit(main())
