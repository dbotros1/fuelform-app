import SwiftUI
import SwiftData

/// The deficit screen. One question answered with confidence:
/// am I in a calorie deficit today, this week, this month?
struct TodayView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.modelContext) private var context
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @Query(sort: \FoodEntry.date) private var allFood: [FoodEntry]
    @Query(sort: \WorkoutSession.startDate, order: .reverse) private var allWorkouts: [WorkoutSession]
    @Query(sort: \WeightEntry.date, order: .reverse) private var weights: [WeightEntry]
    @Query(sort: \WhoopDay.dayStart, order: .reverse) private var whoopDays: [WhoopDay]

    @State private var burn: BurnResult? = nil
    @State private var weekSummary: DeficitSummary? = nil
    @State private var monthSummary: DeficitSummary? = nil
    @State private var reality: RealityCheck? = nil
    @State private var insights: [AppState.Insight] = []
    @State private var showSources = false
    @State private var showPhotoLog = false
    @State private var showQuickLog = false
    @ObservedObject private var entitlements = EntitlementManager.shared

    // Display numerals (A29): fixed design sizes that scale with
    // Dynamic Type relative to the nearest text style.
    @ScaledMetric(relativeTo: .largeTitle) private var heroNumberSize: CGFloat = 44
    @ScaledMetric(relativeTo: .title2) private var statNumberSize: CGFloat = 24

    private var profile: UserProfile? { UserProfile.canonical(from: profiles) }
    private var currentWeightKg: Double {
        weights.first?.weightKg ?? appState.health.snapshot.weightKg ?? 80
    }
    private var todayStart: Date { Calendar.current.startOfDay(for: Date()) }
    private var todayFood: [FoodEntry] {
        allFood.filter { Calendar.current.isDate($0.dayStart, inSameDayAs: todayStart) }
    }
    private var eaten: NutrientSet {
        todayFood.reduce(NutrientSet()) { $0 + $1.nutrients }
    }
    private var todayWorkouts: [WorkoutSession] {
        allWorkouts.filter { Calendar.current.isDate($0.startDate, inSameDayAs: todayStart) }
    }
    private var currentStreak: Int {
        Streaks.currentStreak(dayStarts: allFood.map(\.dayStart), now: Date())
    }

    private var todayWhoop: WhoopDay? {
        // WHOOP recovery, strain, and sleep are Pro surfaces: for
        // free users the morning card falls back to the Apple Health
        // estimates, even if WHOOP rows from an earlier subscription
        // are still stored.
        guard entitlements.isUnlocked(.whoop) else { return nil }
        return whoopDays.first { Calendar.current.isDate($0.dayStart, inSameDayAs: todayStart) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 12) {
                    if let profile {
                        if WhoopConfig.dataSource == .mock {
                            SampleDataBanner()
                        }
                        if let error = appState.whoopLastError {
                            whoopErrorBanner(error)
                        }
                        deficitHero(profile: profile)
                        eatenBurnedRow(profile: profile)
                        if !hasLoggedAnyMeal {
                            firstMealPromptCard
                        }
                        whoopStatusChip(profile: profile)
                        morningCard(profile: profile)
                        proteinCard(profile: profile)
                        waterCard()
                        workoutsCard()
                        if ValueMomentPaywallGate.shouldShowValuePrompt(
                            hasLoggedFirstMeal: hasLoggedAnyMeal,
                            hasDeficitNumber: burn != nil,
                            isPro: entitlements.isPro
                        ) {
                            valueMomentProCard
                        }
                        progressLink()
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, FFChrome.scrollBottomClearance)
            }
            .ffScreen()
            .ffTabScrollClearance()
            // The quick-log (+) button lives in a fixed band
            // below the scroll view (audit fix, build 31): as an
            // overlay it floated over the Remaining value itself
            // ("2765" read as "276"), and a safe-area inset did
            // not displace the content in this TabView either.
            // In the band, no content can ever slide under it.
            // Extra scroll clearance keeps Eaten / Remaining
            // fully above the band on iPhone SE (375×667).
            FFAddButtonBand { quickLogButton }
            }
            .background(Color.ffBackground)
            .navigationTitle("Today")
            // Solid bar background: with a translucent bar the top
            // card rendered clipped underneath the "Today / Sources"
            // header on device.
            .toolbarBackground(Color.ffBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .ffOpaqueTabBar()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Sources") {
                        // The reconciliation breakdown is the True
                        // Deficit feature: Pro sees it, free users get
                        // the paywall. The button (and its accessibility
                        // label) stays identical either way.
                        if entitlements.isUnlocked(.trueDeficit) {
                            showSources = true
                        } else {
                            Analytics.track(.paywallViewed(source: "todaySources"))
                            entitlements.presentPaywall()
                        }
                    }
                    .accessibilityLabel("Calorie sources")
                }
            }
            .sheet(isPresented: $showQuickLog, onDismiss: {
                // "Start a workout" in the sheet sets the request and
                // closes the sheet; the Workouts tab opens it now
                // that nothing is stacked on top.
                if WorkoutStartRequest.pending { WorkoutStartRequest.post() }
            }) {
                QuickLogSheet()
                    // Full height: every option is on screen at
                    // once, nothing hides below a half-height fold.
            }
            .sheet(isPresented: $showSources) {
                if let profile {
                    SourcesView(profile: profile, burn: burn,
                                currentWeightKg: currentWeightKg)
                }
            }
            .sheet(isPresented: $showPhotoLog) {
                PhotoLogView()
            }
            .refreshable { await refresh() }
            .task {
                // Feed the rating prompt's positive-moment tracker
                // from the same day starts the streak display uses.
                RatePromptTracker.shared.recordPositiveMomentIfReached(
                    dayStarts: allFood.map(\.dayStart))
                await refresh()
            }
            // WHOOP burn can land or change after the first refresh
            // (bootstrap attaches the store, mock/live sync writes
            // today's kilojoules). Recompute so the hero, burned
            // stat, and projected day all track the new burn.
            .onChange(of: todayWhoopKilojoules) { _, _ in
                Task { await refresh() }
            }
            .onChange(of: profiles.count) { _, _ in
                Task { await refresh() }
            }
        }
    }

    // MARK: - Sections

    private func deficitHero(profile: UserProfile) -> some View {
        // Until the first burn result lands, the hero shows a
        // neutral loading state (audit fix, build 31): with burn
        // still nil the old code computed the balance from a zero
        // burn placeholder, so a day with food logged opened on a
        // wrong "Surplus 1590 · Burned 0" for one to three seconds
        // before flipping to the real deficit. No number is shown
        // until a real or mock burn exists to compute it from.
        // refresh() also waits for the SwiftData store so a
        // missing context cannot mint a 0 kcal BurnResult.
        Group {
            if let burn {
                loadedHero(profile: profile, burn: burn)
            } else {
                loadingHero
            }
        }
    }

    private var loadingHero: some View {
        FFCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("Today")
                    .font(.ff(.subheadline, weight: .semibold))
                    .foregroundStyle(Color.ffTextSecondary)
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Loading today's burn…")
                        .font(.ff(.subheadline))
                        .foregroundStyle(Color.ffTextSecondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Loading today's burn")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func loadedHero(profile: UserProfile, burn: BurnResult) -> some View {
        let burned = burn.totalKcal
        let net = burned - eaten.calories
        let zone = DeficitEngine.deficitColor(net: net, goal: profile.goal)
        let color: Color = zone == .deficit ? .ffAccent : (zone == .surplus ? .ffWarning : .ffCarbs)
        let targets = appState.targets(profile: profile, currentWeightKg: currentWeightKg)
        let projected = AppState.projectedEndOfDayBurn(
            burnSoFar: burned,
            typicalDailyBurn: typicalDailyBurn(profile: profile))
        return FFCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(zone == .deficit ? "Deficit" : (zone == .surplus ? "Surplus" : "Maintenance"))
                    .font(.ff(.subheadline, weight: .semibold))
                    .foregroundStyle(Color.ffTextSecondary)
                HStack(alignment: .center, spacing: 16) {
                    MacroRing(fraction: burned > 0 ? eaten.calories / burned : 0,
                              color: color, size: 92, lineWidth: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(abs(net).ffRounded)
                            .font(.system(size: heroNumberSize, weight: .bold))
                            .foregroundStyle(color)
                            .accessibilityIdentifier("today.heroValue")
                        Text("kcal \(net >= 0 ? "deficit" : "surplus") so far")
                            .font(.ff(.subheadline))
                            .foregroundStyle(Color.ffTextSecondary)
                        Text("Projected day: \((projected - eaten.calories) >= 0 ? "+" : "")\((projected - eaten.calories).ffRounded) kcal · Target \(targets.calories.ffRounded)")
                            .font(.ff(.footnote))
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                }
                // The same balance as the big number, in fat terms.
                // This whole card only renders once a burn result
                // exists (see the loading state at the top of this
                // function), so the fat number is always computed
                // from a real burn. The week line converts the week
                // summary's own fat estimate back through the same
                // helper, so it always agrees with the "This week"
                // card.
                let todayFat = DeficitEngine.fatEquivalent(netKcal: net)
                Text(net >= 0
                     ? "That is about \(fatAmount(todayFat, unit: profile.unit)) of fat today."
                     : "That is about \(fatAmount(todayFat, unit: profile.unit)) over today.")
                    .font(.ff(.footnote))
                    .foregroundStyle(Color.ffTextSecondary)
                if !burn.sourceLabel.isEmpty {
                    Text("Burn source: \(burn.sourceLabel)")
                        .font(.ff(.footnote, weight: .medium))
                        .foregroundStyle(Color.ffTextSecondary)
                }
                if currentStreak >= 2 {
                    Label("\(currentStreak)-day logging streak", systemImage: "flame.fill")
                        .font(.ff(.footnote, weight: .medium))
                        .foregroundStyle(Color.ffTextSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var hasLoggedAnyMeal: Bool {
        allFood.contains { !$0.isWaterOnly }
    }

    private var firstMealPromptCard: some View {
        FFCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Log your first meal")
                    .font(.ff(.headline))
                Text("Take a meal photo to estimate calories and see your first deficit right away.")
                    .font(.ff(.subheadline))
                    .foregroundStyle(Color.ffTextSecondary)
                FFPrimaryButton(title: "Log by photo") {
                    showPhotoLog = true
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Compact WHOOP status, always visible on Today so a glance
    /// answers whether the WHOOP is connected. Connected shows a
    /// green dot and the last sync time; not connected says so and
    /// invites one tap, which opens the WHOOP screen to link it (or
    /// the Pro unlock if WHOOP is still locked).
    private func whoopStatusChip(profile: UserProfile) -> some View {
        let connected = appState.whoopConnected
        return NavigationLink {
            WhoopConnectView(profile: profile)
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(connected ? Color.ffAccent : Color.ffWarning)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(whoopStatusText(connected: connected))
                    .font(.ff(.footnote, weight: .semibold))
                    .foregroundStyle(Color.ffTextPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 8)
                if !connected {
                    Text(entitlements.isUnlocked(.whoop) ? "Link" : "Pro")
                        .font(.ff(.footnote, weight: .semibold))
                        .foregroundStyle(Color.ffAccent)
                }
                Image(systemName: "chevron.right")
                    .font(.ff(.caption, weight: .semibold))
                    .foregroundStyle(Color.ffTextSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .background(Color.ffSurface)
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("today.whoopStatus")
        // Not connected keeps the "Connect WHOOP" label the UI
        // tests already look for on Today.
        .accessibilityLabel(connected
            ? "WHOOP connected"
            : "Connect WHOOP")
    }

    private func whoopStatusText(connected: Bool) -> String {
        guard connected else { return "WHOOP Not Connected · Tap to link" }
        if appState.whoopSyncing { return "WHOOP Connected · Syncing…" }
        if let synced = appState.whoopLastSyncAt {
            return "WHOOP Connected · Synced \(synced.formatted(date: .omitted, time: .shortened))"
        }
        return "WHOOP Connected"
    }

    private var valueMomentProCard: some View {
        Button {
            Analytics.track(.paywallViewed(source: "todayValue"))
            entitlements.presentPaywall()
        } label: {
            FFCard {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Unlock your true deficit")
                            .font(.ff(.headline))
                            .foregroundStyle(Color.ffTextPrimary)
                        Text("Connect WHOOP and see reconciled calorie sources with a 14-day free trial.")
                            .font(.ff(.footnote))
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.ff(.footnote, weight: .semibold))
                        .foregroundStyle(Color.ffTextSecondary)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Unlock your true deficit")
    }

    private func morningCard(profile: UserProfile) -> some View {
        let recovery = todayWhoop?.recoveryScore
            ?? recoveryEstimateFromHealth()
        let sleep = todayWhoop?.sleepHours ?? appState.health.snapshot.sleepHours
        let strain = todayWhoop?.strain
        return FFCard {
            HStack(spacing: 0) {
                morningStat(title: todayWhoop?.recoveryScore == nil && recovery != nil
                            ? "Recovery estimate" : "Recovery",
                            value: recovery.map { "\(Int($0.rounded()))%" } ?? "—",
                            symbol: "heart.text.square.fill")
                Divider().frame(height: 40)
                morningStat(title: "Sleep", value: sleep.map { "\($0.ffOneDecimal) h" } ?? "—",
                            symbol: "moon.fill")
                Divider().frame(height: 40)
                morningStat(title: "Strain", value: strain.map { $0.ffOneDecimal } ?? "—",
                            symbol: "bolt.fill")
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func morningStat(title: String, value: String, symbol: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(Color.ffAccent)
            Text(value).font(.ff(.title3, weight: .bold))
            Text(title).font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(value)")
    }

    private func recoveryEstimateFromHealth() -> Double? {
        // Without WHOOP, show a simple readiness estimate from HRV and
        // resting HR presence — labeled as an estimate in Sources.
        let snap = appState.health.snapshot
        guard let hrv = snap.hrvSDNNms, let rhr = snap.restingHeartRateBPM else { return nil }
        let score = min(99, max(1, (hrv / 1.4) + (70 - rhr)))
        return score
    }

    private func eatenBurnedRow(profile: UserProfile) -> some View {
        let targets = appState.targets(profile: profile, currentWeightKg: currentWeightKg)
        let remaining = targets.calories - eaten.calories
        return HStack(spacing: 12) {
            statCard(title: "Eaten", value: eaten.calories.ffRounded, unit: "kcal",
                     identifier: "today.eatenValue")
            // While the burn is still loading, Burned shows a
            // dash, never a zero: a zero here was half of the
            // wrong launch flash (audit fix, build 31).
            statCard(title: "Burned", value: burn.map { $0.totalKcal.ffRounded } ?? "—", unit: "kcal",
                     identifier: "today.burnedValue")
            statCard(title: "Remaining", value: remaining.ffRounded, unit: "kcal",
                     accent: remaining >= 0 ? Color.ffAccent : Color.ffWarning,
                     identifier: "today.remainingValue")
        }
    }

    private func statCard(title: String, value: String, unit: String,
                          accent: Color = .ffTextPrimary,
                          identifier: String? = nil) -> some View {
        FFCard {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
                Text(value)
                    .font(.system(size: statNumberSize, weight: .bold))
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityIdentifier(identifier ?? "")
                Text(unit).font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func proteinCard(profile: UserProfile) -> some View {
        let targets = appState.targets(profile: profile, currentWeightKg: currentWeightKg)
        let fraction = targets.protein > 0 ? eaten.protein / targets.protein : 0
        return FFCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Protein").font(.ff(.headline))
                    Spacer()
                    Text("\(eaten.protein.ffRounded) / \(targets.protein.ffRounded) g")
                        .font(.ff(.subheadline)).foregroundStyle(Color.ffTextSecondary)
                }
                ProgressView(value: min(1, fraction))
                    .tint(Color.ffProtein)
                    .scaleEffect(x: 1, y: 2.2, anchor: .center)
                HStack(spacing: 16) {
                    macroLabel("Carbs", eaten.carbs, targets.carbs, Color.ffCarbs)
                    macroLabel("Fat", eaten.fat, targets.fat, Color.ffFat)
                    macroLabel("Fiber", eaten.fiber, 30, Color.ffTextSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Protein \(Int(eaten.protein.rounded())) of \(Int(targets.protein.rounded())) grams")
    }

    private func macroLabel(_ name: String, _ value: Double, _ goal: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
            Text("\(value.ffRounded)/\(goal.ffRounded) g")
                .font(.ff(.subheadline, weight: .semibold)).foregroundStyle(color)
        }
    }

    /// A fat equivalent in the user's unit: pounds to two decimals,
    /// or grams for a kilogram user (a day's fat change is a fraction
    /// of a kilogram, so grams read plainly).
    private func fatAmount(_ fat: (pounds: Double, grams: Double), unit: WeightUnit) -> String {
        unit == .lb
            ? "\(String(format: "%.2f", abs(fat.pounds))) lb"
            : "\(abs(fat.grams).ffRounded) g"
    }

    /// A period's estimated fat change in the user's unit.
    private func periodFatAmount(lb: Double) -> String {
        let unit = profile?.unit ?? .lb
        let kg = WeightUnit.kg(from: abs(lb), unit: .lb)
        return "\(WeightUnit.display(fromKg: kg, unit: unit).ffOneDecimal) \(unit == .lb ? "lb" : "kg")"
    }

    /// Green when the period moved the way the goal wants: a
    /// surplus for a gain goal, a deficit for every other goal.
    private func periodOnTrack(_ netKcal: Double) -> Bool {
        profile?.goal == .gain ? netKcal <= 0 : netKcal >= 0
    }

    private func periodCard(title: String, summary: DeficitSummary?) -> some View {
        FFCard {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.ff(.subheadline, weight: .semibold))
                        .foregroundStyle(Color.ffTextSecondary)
                    if let s = summary, s.days > 0 {
                        Text("\(s.netKcal >= 0 ? "+" : "")\(s.netKcal.ffRounded) kcal")
                            .font(.ff(.title2, weight: .bold))
                            .foregroundStyle(periodOnTrack(s.netKcal) ? Color.ffAccent : Color.ffWarning)
                    } else {
                        Text("Not enough data yet").font(.ff(.subheadline))
                    }
                }
                Spacer()
                if let s = summary, s.days > 0 {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Est. fat change")
                            .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
                        Text("\(s.estimatedFatLossLb >= 0 ? "−" : "+")\(periodFatAmount(lb: s.estimatedFatLossLb))")
                            .font(.ff(.headline))
                        Text("estimate").font(.ff(.footnote))
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func realityCard(_ check: RealityCheck) -> some View {
        FFCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.ffCarbs)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Reality check").font(.ff(.headline))
                    Text(check.message).font(.ff(.subheadline))
                    Text("Your results and your logs disagree. Targets work better when they match your real trend.")
                        .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var todayWaterEntries: [FoodEntry] {
        todayFood.filter(\.isWaterOnly)
    }

    private func waterCard() -> some View {
        let ml = eaten.waterML
        return FFCard {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Water").font(.ff(.subheadline, weight: .semibold))
                        .foregroundStyle(Color.ffTextSecondary)
                    Text("\(Int(ml.rounded())) ml")
                        .font(.ff(.title2, weight: .bold))
                }
                Spacer()
                if !todayWaterEntries.isEmpty {
                    Button {
                        undoLastWater()
                    } label: {
                        Image(systemName: "minus")
                            .font(.ff(.subheadline, weight: .semibold))
                            .frame(minWidth: 44, minHeight: 44)
                            .background(Color.ffSurfaceRaised)
                            .clipShape(Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Undo last water entry")
                }
                Button {
                    addWater(250)
                } label: {
                    Label("250 ml", systemImage: "plus")
                        .font(.ff(.subheadline, weight: .semibold))
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .frame(minHeight: 44)
                        .background(Color.ffSurfaceRaised)
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add 250 milliliters of water")
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func workoutsCard() -> some View {
        FFCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Today's workouts").font(.ff(.headline))
                if todayWorkouts.isEmpty {
                    Text("No workout logged yet today.")
                        .font(.ff(.subheadline)).foregroundStyle(Color.ffTextSecondary)
                    Button("Start workout") {
                        WorkoutStartRequest.post()
                    }
                    .font(.ff(.headline))
                    .frame(minHeight: 44)
                    .accessibilityLabel("Start workout")
                }
                ForEach(todayWorkouts, id: \.id) { s in
                    HStack {
                        Image(systemName: "figure.strengthtraining.traditional")
                            .foregroundStyle(Color.ffAccent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title).font(.ff(.subheadline, weight: .semibold))
                            Text("\(Int(s.durationSec / 60)) min · \(sourceLabel(s))")
                                .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
                        }
                        Spacer()
                        if let kcal = s.activeCalories {
                            Text("\(kcal.ffRounded) kcal").font(.ff(.subheadline))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Today's add (+) button: the common quick actions across
    /// kinds. Food and Workouts have their own, matching their tab.
    private var quickLogButton: some View {
        FFFloatingAddButton("Quick log") { showQuickLog = true }
    }

    private func whoopErrorBanner(_ error: String) -> some View {
        Button {
            Task { await appState.syncWhoop() }
        } label: {
            FFCard {
                VStack(alignment: .leading, spacing: 4) {
                    Text(error)
                        .font(.ff(.subheadline))
                        .foregroundStyle(Color.ffWarning)
                    Text("Tap to try again")
                        .font(.ff(.footnote))
                        .foregroundStyle(Color.ffTextSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(error) Tap to try again")
    }

    /// Progress lives on its own screen so Today stays the day's
    /// numbers. Weekly report, trends, and photos still use the
    /// same destinations and labels the UI tests already tap.
    private func progressLink() -> some View {
        NavigationLink {
            TodayProgressView(
                weekSummary: weekSummary,
                monthSummary: monthSummary,
                reality: reality,
                insights: insights)
        } label: {
            FFCard {
                HStack {
                    Text("Progress")
                        .font(.ff(.headline))
                        .foregroundStyle(Color.ffTextPrimary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(Color.ffTextSecondary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Progress")
    }

    // MARK: - Actions

    private func sourceLabel(_ s: WorkoutSession) -> String {
        var parts = [s.source.capitalized]
        if let merged = s.mergedFrom {
            parts = merged.split(separator: ",").map { $0.capitalized }
        }
        return parts.joined(separator: " + ")
    }

    /// Today's stored WHOOP kilojoules, used to recompute burn
    /// when the mock or live day total changes (check 08:
    /// 2,477 → 3,100 kcal must move the projected day).
    private var todayWhoopKilojoules: Double? {
        whoopDays.first { Calendar.current.isDate($0.dayStart, inSameDayAs: todayStart) }?
            .kilojoules
    }

    /// The anchor for the projection's sanity cap (D5): the average
    /// total burn of the most recent 14 past WHOOP days. Before any
    /// WHOOP history exists, the profile's TDEE estimate stands in —
    /// the same estimate the day series uses for logged days that
    /// have no measured burn.
    private func typicalDailyBurn(profile: UserProfile) -> Double {
        let pastKcal = whoopDays
            .filter { !Calendar.current.isDate($0.dayStart, inSameDayAs: todayStart) }
            .compactMap(\.kcal)
        if !pastKcal.isEmpty {
            let recent = pastKcal.prefix(14)
            return recent.reduce(0, +) / Double(recent.count)
        }
        let bmr = NutritionMath.bmr(sex: profile.sex, weightKg: currentWeightKg,
                                    heightCm: profile.heightCm, age: profile.age)
        return NutritionMath.tdee(bmr: bmr, level: profile.activity)
    }

    private func addWater(_ ml: Double) {
        let e = FoodEntry()
        e.date = Date()
        e.dayStart = todayStart
        e.mealRaw = MealType.snack.rawValue
        e.name = "Water"
        e.setNutrients(NutrientSet(waterML: ml))
        e.source = "manual"
        context.insert(e)
        try? context.save()
        if Analytics.claimFirstLog(.water) { Analytics.track(.firstLog(kind: .water)) }
        Haptics.success()
        appState.showToast("Added \(Int(ml.rounded())) ml water")
        Task { await appState.health.saveWater(ml: ml, date: Date()) }
    }

    private func undoLastWater() {
        guard let last = todayWaterEntries.max(by: { $0.date < $1.date }) else { return }
        let removed = Int(last.waterML.rounded())
        context.delete(last)
        try? context.save()
        Haptics.tap()
        appState.showToast("Removed \(removed) ml water")
    }

    private func refresh() async {
        guard let profile else { return }
        // Bootstrap attaches the SwiftData store asynchronously.
        // Computing burn before that returns empty inputs and a
        // 0 kcal total, which is the "Surplus 1590 · Burned 0"
        // launch flash. Stay on loadingHero until the store is
        // ready and a real or mock burn can be read.
        await appState.waitForEnergyStore()
        guard appState.isEnergyStoreReady else { return }
        await appState.health.refreshToday()
        // Show the day's number as soon as Health and the store
        // can produce it. Workout import and WHOOP can take
        // longer than 2 seconds on cellular; they refresh the
        // hero again when they finish.
        if let early = await appState.todayBurnIfStoreReady(
            profile: profile, currentWeightKg: currentWeightKg) {
            burn = early
        }
        await appState.importHealthWorkouts()
        await appState.syncWhoop()
        await appState.refreshWhoopConnectionFlag()
        guard let loaded = await appState.todayBurnIfStoreReady(
            profile: profile, currentWeightKg: currentWeightKg) else { return }
        burn = loaded
        let week = appState.dayEnergySeries(days: 7, profile: profile, currentWeightKg: currentWeightKg)
        let month = appState.dayEnergySeries(days: 30, profile: profile, currentWeightKg: currentWeightKg)
        if let b = burn {
            let todayEnergy = DayEnergy(date: todayStart, burned: b.totalKcal, eaten: eaten.calories)
            // Today joins the period totals only when something real
            // was recorded today: food or a workout logged, a
            // measured WHOOP burn, or real Apple Health energy. An
            // estimate-only today (fresh install, nothing connected,
            // nothing logged) must not mint week/month "history" out
            // of one projection — with no real days at all, the
            // summaries stay at zero days and the cards show their
            // "Not enough data yet" state.
            let snap = appState.health.snapshot
            let todayHasRealData = !todayFood.isEmpty || !todayWorkouts.isEmpty
                || (todayWhoop?.kcal != nil)
                || snap.activeCalories > 0 || snap.restingCalories > 0
            let todayPart = todayHasRealData ? [todayEnergy] : []
            weekSummary = DeficitEngine.summarize(days: week.map(\.day) + todayPart)
            monthSummary = DeficitEngine.summarize(days: month.map(\.day) + todayPart)
            if let change = appState.smoothedWeightChange(days: 28) {
                let targets = appState.targets(profile: profile, currentWeightKg: currentWeightKg)
                reality = DeficitEngine.realityCheck(days: month.map(\.day) + todayPart,
                                                     smoothedWeightChangeKg: change,
                                                     currentCalorieTarget: targets.calories)
            }
            appState.pushWatchContext(
                caloriesLeft: max(0, appState.targets(profile: profile, currentWeightKg: currentWeightKg).calories - eaten.calories),
                proteinLeft: max(0, appState.targets(profile: profile, currentWeightKg: currentWeightKg).protein - eaten.protein),
                caloriesGoal: appState.targets(profile: profile, currentWeightKg: currentWeightKg).calories,
                proteinGoal: appState.targets(profile: profile, currentWeightKg: currentWeightKg).protein)
            // The iPhone widgets read this snapshot (app group). It
            // is the day-1 value moment on the Home Screen: today's
            // deficit, one glance, no app open required.
            TodaySnapshot.write(
                deficitKcal: b.totalKcal - eaten.calories,
                eatenKcal: eaten.calories,
                burnedKcal: b.totalKcal,
                targetKcal: appState.targets(profile: profile, currentWeightKg: currentWeightKg).calories,
                dayStart: todayStart,
                whoopSampleData: WhoopConfig.dataSource == .mock)
        }
        insights = appState.computeInsights(profile: profile, currentWeightKg: currentWeightKg)
    }
}

/// Week, month, trends, and photos. Kept off Today so the day's
/// deficit, food, water, and workout fit without scrolling.
struct TodayProgressView: View {
    let weekSummary: DeficitSummary?
    let monthSummary: DeficitSummary?
    let reality: RealityCheck?
    let insights: [AppState.Insight]
    @ObservedObject private var entitlements = EntitlementManager.shared
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]

    private var profile: UserProfile? { UserProfile.canonical(from: profiles) }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                periodCard(title: "This week", summary: weekSummary)
                periodCard(title: "This month", summary: monthSummary)
                if let reality, entitlements.isUnlocked(.realityCheck) {
                    realityCard(reality)
                }
                linksCard
                if entitlements.isUnlocked(.insights) {
                    ForEach(insights, id: \.title) { insight in
                        insightCard(insight)
                    }
                }
                if !entitlements.isPro {
                    proUpsellCard
                }
            }
            .padding(20)
        }
        .ffScreen()
        .navigationTitle("Progress")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if entitlements.products.isEmpty {
                await entitlements.loadProducts()
            }
        }
    }

    private var linksCard: some View {
        FFCard {
            VStack(alignment: .leading, spacing: 4) {
                if entitlements.isUnlocked(.weeklyReport) {
                    NavigationLink { WeeklyReportView() } label: {
                        progressRow("Weekly report", "chart.bar.doc.horizontal.fill")
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        Analytics.track(.paywallViewed(source: "profile"))
                        entitlements.presentPaywall()
                    } label: {
                        progressRow("Weekly report", "chart.bar.doc.horizontal.fill", pro: true)
                    }
                    .buttonStyle(.plain)
                }
                Divider()
                NavigationLink { MonthlyAveragesView() } label: {
                    progressRow("Monthly averages", "calendar")
                }
                .buttonStyle(.plain)
                Divider()
                NavigationLink { TrendsView() } label: {
                    progressRow("Weight trend and measurements", "chart.line.uptrend.xyaxis")
                }
                .buttonStyle(.plain)
                Divider()
                NavigationLink { ProgressPhotosView() } label: {
                    progressRow("Progress photos (private)", "photo.on.rectangle.angled")
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func progressRow(_ title: String, _ symbol: String, pro: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(Color.ffAccent)
                .accessibilityHidden(true)
            Text(title).font(.ff(.callout))
                .foregroundStyle(Color.ffTextPrimary)
            Spacer()
            if pro {
                Text("Pro")
                    .font(.ff(.footnote, weight: .semibold))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.ffAccent)
                    .clipShape(Capsule())
            }
            Image(systemName: "chevron.right")
                .font(.ff(.footnote, weight: .semibold))
                .foregroundStyle(Color.ffTextSecondary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }

    private func periodCard(title: String, summary: DeficitSummary?) -> some View {
        FFCard {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.ff(.subheadline, weight: .semibold))
                        .foregroundStyle(Color.ffTextSecondary)
                    if let s = summary, s.days > 0 {
                        Text("\(s.netKcal >= 0 ? "+" : "")\(s.netKcal.ffRounded) kcal")
                            .font(.ff(.title2, weight: .bold))
                    } else {
                        Text("Not enough data yet").font(.ff(.subheadline))
                    }
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func realityCard(_ check: RealityCheck) -> some View {
        FFCard {
            VStack(alignment: .leading, spacing: 4) {
                Text("Reality check").font(.ff(.headline))
                Text(check.message).font(.ff(.subheadline))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func insightCard(_ insight: AppState.Insight) -> some View {
        FFCard {
            VStack(alignment: .leading, spacing: 4) {
                Text(insight.title).font(.ff(.headline))
                Text(insight.detail).font(.ff(.subheadline))
                    .foregroundStyle(Color.ffTextSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var proUpsellCard: some View {
        Button {
            Analytics.track(.paywallViewed(source: "todaySources"))
            entitlements.presentPaywall()
        } label: {
            FFCard {
                HStack {
                    Text("FuelForm Pro")
                        .font(.ff(.headline))
                        .foregroundStyle(Color.ffTextPrimary)
                    Spacer()
                    Text(entitlements.trialOfferLabel)
                        .font(.ff(.footnote))
                        .foregroundStyle(Color.ffTextSecondary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("FuelForm Pro")
    }
}

/// Every calorie number, explained: which source produced it and how.
struct SourcesView: View {
    let profile: UserProfile
    let burn: BurnResult?
    let currentWeightKg: Double
    @EnvironmentObject private var appState: AppState
    @Query(sort: \WhoopDay.dayStart, order: .reverse) private var whoopDays: [WhoopDay]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if WhoopConfig.dataSource == .mock {
                    Section {
                        SampleDataBanner()
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
                Section("WHOOP") {
                    NavigationLink {
                        WhoopConnectView(profile: profile)
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(appState.whoopConnected ? Color.ffAccent : Color.ffWarning)
                                .frame(width: 8, height: 8)
                                .accessibilityHidden(true)
                            Text(appState.whoopConnected ? "WHOOP Connected" : "WHOOP Not Connected")
                            Spacer()
                            if !appState.whoopConnected {
                                Text("Tap to link")
                                    .foregroundStyle(Color.ffTextSecondary)
                            } else if let synced = appState.whoopLastSyncAt {
                                Text("Synced \(synced.formatted(date: .omitted, time: .shortened))")
                                    .foregroundStyle(Color.ffTextSecondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("sources.whoopStatus")
                }
                Section("Apple Health") {
                    HStack(spacing: 10) {
                        let hasHealthData = appState.health.snapshot.activeEnergyKcal > 0
                            || appState.health.snapshot.basalEnergyKcal > 0
                            || appState.health.snapshot.steps > 0
                        Circle()
                            .fill(hasHealthData ? Color.ffAccent : Color.ffTextSecondary)
                            .frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                        Text(hasHealthData ? "Apple Health Active" : "Apple Health")
                        Spacer()
                        Button("Refresh") {
                            Task {
                                await appState.health.refreshToday()
                                await appState.importHealthWorkouts()
                                appState.showToast("Apple Health refreshed")
                            }
                        }
                        .font(.ff(.subheadline, weight: .semibold))
                    }
                }
                Section("Today's burn") {
                    if let burn {
                        ForEach(burn.breakdown, id: \.label) { line in
                            HStack {
                                Text(line.label)
                                Spacer()
                                Text("\(line.kcal.ffRounded) kcal")
                                    .foregroundStyle(Color.ffTextSecondary)
                            }
                        }
                        HStack {
                            Text("Total").fontWeight(.bold)
                            Spacer()
                            Text("\(burn.totalKcal.ffRounded) kcal").fontWeight(.bold)
                        }
                        Text("Source: \(burn.sourceLabel)")
                            .font(.ff(.footnote))
                            .foregroundStyle(Color.ffTextSecondary)
                    } else {
                        Text("No burn data yet. Connect Apple Health or WHOOP, or log a workout.")
                    }
                }
                if let today = whoopDays.first(where: { Calendar.current.isDateInToday($0.dayStart) }),
                   let kj = today.kilojoules {
                    Section("How WHOOP energy converts") {
                        Text("WHOOP reports energy in kilojoules.")
                        HStack { Text("Kilojoules"); Spacer(); Text("\(kj.ffRounded) kJ") }
                        HStack { Text("Conversion"); Spacer(); Text("÷ 4.184") }
                        HStack {
                            Text("Kilocalories"); Spacer()
                            Text("\((kj / 4.184).ffRounded) kcal")
                        }
                        if let strain = today.strain {
                            HStack { Text("Strain"); Spacer(); Text(strain.ffOneDecimal) }
                        }
                    }
                }
                Section("How double counting is prevented") {
                    Text("WHOOP also writes into Apple Health. FuelForm detects WHOOP-sourced Health samples and subtracts them from Watch totals, merges duplicate workouts across WHOOP, Watch, and manual logs, and counts every calorie once.")
                        .font(.ff(.subheadline))
                }
                Section("Past days") {
                    ForEach(appState.dayEnergySeries(days: 14, profile: profile,
                                                     currentWeightKg: currentWeightKg,
                                                     requireFood: false),
                            id: \.day.date) { item in
                        HStack {
                            Text(item.day.date, format: .dateTime.month().day())
                            Spacer()
                            Text("\(item.day.burned.ffRounded) kcal · \(item.source)")
                                .foregroundStyle(Color.ffTextSecondary)
                        }
                    }
                }
            }
            .navigationTitle("Sources")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
