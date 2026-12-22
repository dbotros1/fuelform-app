import SwiftUI
import StoreKit
import LocalAuthentication

/// FuelForm Pro paywall. Shown only when the user asks for it:
/// tapping a Pro feature or "See FuelForm Pro plans" (it never
/// opens by itself — the post-onboarding auto-open was removed in
/// build 31). Calm by design: both plans first, then "Start free
/// trial" and "Restore purchases", then the trial terms in full.
/// On a 375×667 iPhone SE sheet those three purchase controls
/// sit above the fold. Close stays visible. No countdowns, no
/// strikethrough pricing, no preselected upsells beyond the
/// yearly plan being the default selection (it is the cheaper
/// plan per month, and the monthly plan is one tap away).
struct PaywallView: View {
    @ObservedObject private var entitlements = EntitlementManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var selectedProductID: String = PaywallPresentationSpec.defaultProductID
    @State private var purchasing = false
    /// Set when the pre-purchase identity check stops a purchase
    /// (cancelled, not confirmed, or unavailable on this device).
    /// Shown as a calm inline line under the subscribe button; the
    /// purchase is never started in those cases.
    @State private var authMessage: String?
    @State private var legalDocument: LegalDocument? = nil
    /// The header flame is a display icon; it keeps its design size
    /// and scales with Dynamic Type relative to title2 (A29).
    /// Compact so plans, the trial CTA, and Restore fit on iPhone SE.
    @ScaledMetric(relativeTo: .title2) private var headerIconSize: CGFloat = 22

    private var selectedProduct: Product? {
        entitlements.products.first { $0.id == selectedProductID }
            ?? entitlements.yearlyProduct
            ?? entitlements.products.first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    if entitlements.isPro {
                        activeState
                    } else {
                        // Plans, "Start free trial", and "Restore
                        // purchases" come first and stay above the
                        // fold on iPhone SE (375×667). Renewal
                        // copy and the feature list follow, so the
                        // legal lines cannot push Restore off the
                        // first screen.
                        planPicker
                        purchaseArea
                        restoreRow
                        legalTerms
                        featureList
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 20)
            }
            .ffScreen()
            .navigationTitle("FuelForm Pro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.ff(.title2))
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                    .accessibilityLabel("Close")
                }
            }
            .task {
                if entitlements.products.isEmpty {
                    await entitlements.loadProducts()
                }
            }
            .sheet(item: $legalDocument) { document in
                NavigationStack {
                    LegalDocumentView(document: document)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { legalDocument = nil }
                            }
                        }
                }
            }
        }
    }

    // MARK: - Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "flame.fill")
                    .font(.system(size: headerIconSize))
                    .foregroundStyle(Color.ffAccent)
                Text("Know your true deficit.")
                    .font(.ff(.title2, weight: .bold))
            }
            Text(FuelFormPositioning.tagline)
                .font(.ff(.subheadline, weight: .semibold))
            Text(FuelFormPositioning.detail)
                .font(.ff(.footnote))
                .foregroundStyle(Color.ffTextSecondary)
            Text(PaywallPresentationSpec.trialLeadLine(
                trialDays: selectedProduct.flatMap { trialDays(for: $0) }
            ))
            .font(.ff(.subheadline))
            .foregroundStyle(Color.ffTextSecondary)
            Text("FuelForm Pro connects WHOOP, reconciles every calorie source, and adapts your targets from your real trend.")
                .font(.ff(.footnote))
                .foregroundStyle(Color.ffTextSecondary)
        }
    }

    private var activeState: some View {
        FFCard {
            VStack(alignment: .leading, spacing: 6) {
                Label("FuelForm Pro is active", systemImage: "checkmark.circle.fill")
                    .font(.ff(.headline))
                    .foregroundStyle(Color.ffAccent)
                Text(statusLine)
                    .font(.ff(.subheadline))
                    .foregroundStyle(Color.ffTextSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var statusLine: String {
        switch entitlements.status {
        case .trial(let expires):
            return "Free trial, renews on \(expires.formatted(date: .abbreviated, time: .omitted)). Manage or cancel in Settings."
        case .subscribed(let expires):
            if let expires {
                return "Renews on \(expires.formatted(date: .abbreviated, time: .omitted)). Manage or cancel in Settings."
            }
            return "Manage or cancel in Settings."
        case .gracePeriod:
            return "There is a problem with your payment method. Update it in Settings to keep Pro."
        default:
            return "Manage or cancel in Settings."
        }
    }

    private var featureList: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(ProFeature.allCases, id: \.self) { feature in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "checkmark")
                        .font(.ff(.subheadline, weight: .semibold))
                        .foregroundStyle(Color.ffAccent)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(feature.title)
                            .font(.ff(.callout, weight: .semibold))
                        Text(feature.detail)
                            .font(.ff(.footnote))
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                }
            }
        }
    }

    private var planPicker: some View {
        VStack(spacing: 8) {
            if entitlements.products.isEmpty {
                if entitlements.productsLoadFailed {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Plans are unavailable right now.")
                            .font(.ff(.subheadline, weight: .semibold))
                        Text("Check your connection and try again.")
                            .font(.ff(.subheadline))
                            .foregroundStyle(Color.ffTextSecondary)
                        Button("Try again") {
                            Task { await entitlements.loadProducts() }
                        }
                        .font(.ff(.callout, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(Color.ffSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading plans")
                            .font(.ff(.subheadline))
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                }
            } else {
                ForEach(entitlements.products, id: \.id) { product in
                    planRow(product)
                }
            }
        }
    }

    private func planRow(_ product: Product) -> some View {
        let selected = selectedProduct?.id == product.id
        let isYearly = product.id == EntitlementResolver.yearlyProductID
        return Button {
            selectedProductID = product.id
            authMessage = nil
            Haptics.tap()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.ff(.title2))
                    .foregroundStyle(selected ? Color.ffAccent : Color.ffTextSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(isYearly ? "Yearly" : "Monthly")
                            .font(.ff(.headline))
                            .foregroundStyle(Color.ffTextPrimary)
                        if isYearly {
                            Text(PaywallPresentationSpec.yearlyBadgeText)
                                .font(.ff(.caption, weight: .semibold))
                                .foregroundStyle(Color.black)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Color.ffAccent)
                                .clipShape(Capsule())
                        }
                    }
                    Text(planSubtitle(product))
                        .font(.ff(.footnote))
                        .foregroundStyle(Color.ffTextSecondary)
                }
                Spacer()
                Text(product.displayPrice)
                    .font(.ff(.body, weight: .bold))
                    .foregroundStyle(Color.ffTextPrimary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minHeight: 56)
            .background(Color.ffSurface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(selected ? Color.ffAccent : Color.clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isYearly ? "Yearly plan" : "Monthly plan")
    }

    /// Trial length comes from the product's own introductory
    /// offer (StoreKit / App Store Connect), never a hardcoded
    /// number: the plans carry a 14-day free trial, and if that
    /// ever changes in App Store Connect the paywall follows
    /// automatically.
    private func trialDays(for product: Product) -> Int? {
        guard let intro = product.subscription?.introductoryOffer,
              intro.paymentMode == .freeTrial else { return nil }
        let period = intro.period
        switch period.unit {
        case .day: return period.value
        case .week: return period.value * 7
        case .month: return period.value * 30
        case .year: return period.value * 365
        @unknown default: return nil
        }
    }

    private func planSubtitle(_ product: Product) -> String {
        let periodWord = product.id == EntitlementResolver.yearlyProductID ? "year" : "month"
        if let days = trialDays(for: product) {
            return "\(days) days free, then \(product.displayPrice) per \(periodWord)"
        }
        return "\(product.displayPrice) per \(periodWord)"
    }

    private var purchaseArea: some View {
        VStack(spacing: 8) {
            FFPrimaryButton(title: purchasing ? "Working" : primaryButtonTitle) {
                guard let product = selectedProduct, !purchasing else { return }
                purchasing = true
                authMessage = nil
                Task {
                    // Identity first: Face ID (or the device
                    // passcode when biometrics are unavailable)
                    // must confirm before StoreKit sees the tap.
                    switch await Self.checkIdentity() {
                    case .confirmed:
                        let outcome = await entitlements.purchase(product)
                        purchasing = false
                        if outcome == .success {
                            Haptics.success()
                            AppState.shared.showToast("FuelForm Pro unlocked!")
                            dismiss()
                        }
                    case .cancelled:
                        purchasing = false
                        authMessage = "The identity check was cancelled, so the purchase did not go ahead. Nothing was charged."
                    case .failed:
                        purchasing = false
                        authMessage = "The identity check did not confirm it was you, so the purchase did not go ahead. Nothing was charged."
                    case .unavailable:
                        purchasing = false
                        authMessage = "This device has no Face ID or passcode set up, so the purchase did not go ahead. Set one up in Settings, then try again."
                    }
                }
            }
            .disabled(selectedProduct == nil || purchasing)
            .opacity(selectedProduct == nil ? 0.5 : 1)

            if let authMessage {
                Text(authMessage)
                    .font(.ff(.footnote))
                    .foregroundStyle(Color.ffTextSecondary)
                    .multilineTextAlignment(.center)
            }

            if case .pending = entitlements.purchasePhase {
                Text("Your purchase is waiting for approval. Pro turns on as soon as it is approved.")
                    .font(.ff(.footnote))
                    .foregroundStyle(Color.ffTextSecondary)
                    .multilineTextAlignment(.center)
            }
            if case .failed(let message) = entitlements.purchasePhase {
                Text(message)
                    .font(.ff(.footnote))
                    .foregroundStyle(Color.ffWarning)
                    .multilineTextAlignment(.center)
            }
        }
    }

    /// Renewal and Apple payment copy. Sits under Restore so the
    /// plans, trial CTA, and Restore stay on the first SE screen;
    /// the terms themselves remain fully readable by scrolling.
    private var legalTerms: some View {
        VStack(spacing: 8) {
            if let product = selectedProduct {
                Text(termsText(for: product))
                    .font(.ff(.footnote))
                    .foregroundStyle(Color.ffTextSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }

            if let product = selectedProduct, let subscription = product.subscription {
                Text(LegalNotices.autoRenewalDisclosure(
                    price: product.displayPrice,
                    periodLabel: ProTerms.periodLabel(
                        unit: Self.unitName(subscription.subscriptionPeriod.unit),
                        value: subscription.subscriptionPeriod.value),
                    trialDays: trialDays(for: product)))
                    .font(.ff(.caption))
                    .foregroundStyle(Color.ffTextSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }

            Text("Payment is charged to your Apple account. Subscriptions are governed by Apple's standard terms (apple.com/legal/internet-services/itunes/dev/stdeula).")
                .font(.ff(.caption))
                .foregroundStyle(Color.ffTextSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)

            HStack(spacing: 20) {
                Button("Privacy Policy") { legalDocument = .privacyPolicy }
                    .accessibilityIdentifier("paywall.privacyLink")
                Button("Terms of Use") { legalDocument = .termsOfUse }
                    .accessibilityIdentifier("paywall.termsLink")
            }
            .font(.ff(.footnote, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 44)

            Text(LegalNotices.nonAffiliation)
                .font(.ff(.caption))
                .foregroundStyle(Color.ffTextSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
    }

    private var primaryButtonTitle: String {
        guard let product = selectedProduct else { return "Subscribe" }
        return hasFreeTrial(product) ? "Start free trial" : "Subscribe"
    }

    private func hasFreeTrial(_ product: Product) -> Bool {
        product.subscription?.introductoryOffer?.paymentMode == .freeTrial
    }

    private func termsText(for product: Product) -> String {
        guard let subscription = product.subscription else { return "" }
        let period = subscription.subscriptionPeriod
        let periodLabel = ProTerms.periodLabel(
            unit: Self.unitName(period.unit), value: period.value)
        return ProTerms.renewalText(price: product.displayPrice,
                                    periodLabel: periodLabel,
                                    trialDays: trialDays(for: product))
    }

    private static func unitName(_ unit: Product.SubscriptionPeriod.Unit) -> String {
        switch unit {
        case .day: return "day"
        case .week: return "week"
        case .month: return "month"
        case .year: return "year"
        @unknown default: return "month"
        }
    }

    private var restoreRow: some View {
        VStack(spacing: 8) {
            Button("Restore purchases") {
                Task {
                    await entitlements.restorePurchases()
                    if entitlements.isPro {
                        Haptics.success()
                        AppState.shared.showToast("FuelForm Pro restored!")
                    }
                }
            }
            .font(.ff(.callout, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 44)

            if let message = entitlements.restoreMessage {
                Text(message)
                    .font(.ff(.footnote))
                    .foregroundStyle(Color.ffTextSecondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    // MARK: - Identity check before purchase

    /// Outcome of the pre-purchase identity check. Anything other
    /// than `confirmed` stops the purchase before StoreKit is
    /// involved, so a cancelled or failed check never charges.
    private enum IdentityCheck {
        case confirmed
        case cancelled
        case failed
        case unavailable
    }

    /// Confirms the person holding the device before a purchase.
    /// Face ID (biometrics) is tried first; when the device has no
    /// biometrics available or they are locked out, the check
    /// falls back to the device passcode instead of blocking the
    /// purchase outright. `unavailable` means the device has
    /// neither biometrics nor a passcode set up.
    private static func checkIdentity() async -> IdentityCheck {
        let reason = "Confirm it is you before subscribing"
        let biometrics = LAContext()
        if biometrics.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) {
            return await evaluate(biometrics,
                                  policy: .deviceOwnerAuthenticationWithBiometrics,
                                  reason: reason)
        }
        let passcode = LAContext()
        if passcode.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) {
            return await evaluate(passcode,
                                  policy: .deviceOwnerAuthentication,
                                  reason: reason)
        }
        return .unavailable
    }

    private static func evaluate(_ context: LAContext,
                                 policy: LAPolicy,
                                 reason: String) async -> IdentityCheck {
        await withCheckedContinuation { continuation in
            context.evaluatePolicy(policy, localizedReason: reason) { success, error in
                if success {
                    continuation.resume(returning: .confirmed)
                } else if let laError = error as? LAError,
                          laError.code == .userCancel
                            || laError.code == .systemCancel
                            || laError.code == .appCancel {
                    continuation.resume(returning: .cancelled)
                } else {
                    continuation.resume(returning: .failed)
                }
            }
        }
    }
}

/// Shown in place of a Pro screen's content when a free user reaches
/// it anyway (deep navigation, a lapsed subscription). The feature is
/// not rendered at all behind this — the lock is the content.
struct ProLockView: View {
    let feature: ProFeature
    @ObservedObject private var entitlements = EntitlementManager.shared
    /// The lock is a display icon; it keeps its design size and
    /// scales with Dynamic Type relative to largeTitle (A29).
    @ScaledMetric(relativeTo: .largeTitle) private var lockIconSize: CGFloat = 30

    /// Analytics source token for the locked feature's own screen
    /// (the lock view replaces that screen's content). Features
    /// without their own taxonomy token count under the surface
    /// they live on: True Deficit and the reality check under
    /// todaySources, adaptive targets under profile.
    private static func paywallSource(for feature: ProFeature) -> String {
        switch feature {
        case .whoop: return "whoop"
        case .insights: return "insights"
        case .weeklyReport: return "weeklyReport"
        case .csvExport: return "export"
        case .unlimitedHistory: return "history"
        case .trueDeficit, .realityCheck: return "todaySources"
        case .adaptiveTargets: return "profile"
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "lock.fill")
                .font(.system(size: lockIconSize))
                .foregroundStyle(Color.ffAccent)
            Text(feature.title)
                .font(.ff(.title2, weight: .bold))
                .multilineTextAlignment(.center)
            Text(feature.detail)
                .font(.ff(.subheadline))
                .foregroundStyle(Color.ffTextSecondary)
                .multilineTextAlignment(.center)
            Text("This is part of FuelForm Pro. The free plan keeps food and workout logging, Apple Health sync, and the basic Today screen.")
                .font(.ff(.subheadline))
                .foregroundStyle(Color.ffTextSecondary)
                .multilineTextAlignment(.center)
            FFPrimaryButton(title: "See FuelForm Pro") {
                Analytics.track(.paywallViewed(source: Self.paywallSource(for: feature)))
                entitlements.presentPaywall()
            }
            Spacer()
        }
        .padding(24)
        .ffScreen()
    }
}
