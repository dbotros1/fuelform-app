import Foundation

/// Positioning line used across onboarding and the paywall.
public enum FuelFormPositioning {
    public static let tagline = "The True Deficit App — Works with WHOOP & Apple Watch"
    public static let detail = "Your true daily deficit, with WHOOP and Apple Watch calories counted once."
}

/// Honest photo-logging copy. The on-device estimate is a starting
/// point the user confirms; it does not claim accuracy on mixed plates.
public enum MealPhotoCopy {
    public static let onDeviceEstimate = "Fast on-device estimate. Confirm each food and its grams before saving. Estimates can miss items on mixed plates."
    public static let actionSubtitle = "Photo estimate, confirm grams"
}

/// A remote meal-photo vision provider. No implementation ships in the
/// app; this is the hook a future provider plugs into.
public protocol RemoteVisionMealAnalyzing: Sendable {
    func analyze(imageData: Data, endpoint: URL) async throws -> [PhotoMealEstimateItem]
}

/// Remote vision configuration. OFF by default: it is only configured
/// when the flag is explicitly on AND an endpoint is set.
public struct RemoteVisionConfiguration: Equatable, Sendable {
    public var enabled: Bool
    public var endpoint: URL?

    public static let enabledKey = "FFRemoteVisionEnabled"
    public static let endpointKey = "FFRemoteVisionEndpoint"

    public init(enabled: Bool = false, endpoint: URL? = nil) {
        self.enabled = enabled
        self.endpoint = endpoint
    }

    public init(infoDictionary: [String: Any]) {
        let flag = infoDictionary[Self.enabledKey]
        if let b = flag as? Bool {
            self.enabled = b
        } else if let s = flag as? String {
            self.enabled = ["yes", "true", "1"].contains(s.lowercased())
        } else {
            self.enabled = false
        }
        if let s = (infoDictionary[Self.endpointKey] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !s.isEmpty, let url = URL(string: s), url.scheme?.lowercased() == "https" {
            self.endpoint = url
        } else {
            self.endpoint = nil
        }
    }

    public static let `default` = RemoteVisionConfiguration()

    public static var fromBundle: RemoteVisionConfiguration {
        RemoteVisionConfiguration(infoDictionary: Bundle.main.infoDictionary ?? [:])
    }

    public var isConfigured: Bool { enabled && endpoint != nil }
}

/// Chooses between the optional remote provider and on-device Apple
/// Vision. The remote provider is used only when it is configured AND
/// the user has Pro or an active trial; any failure or empty result
/// falls back to the on-device estimate.
public enum MealPhotoAnalysisRouter {
    public static func shouldUseRemote(
        configuration: RemoteVisionConfiguration,
        isProOrTrial: Bool
    ) -> Bool {
        configuration.isConfigured && isProOrTrial
    }

    public static func analyze(
        imageData: Data,
        isProOrTrial: Bool,
        configuration: RemoteVisionConfiguration = .fromBundle,
        remote: (any RemoteVisionMealAnalyzing)? = nil,
        onDevice: @Sendable (Data) async -> [PhotoMealEstimateItem] = { await MealPhotoEstimator.estimate(from: $0) }
    ) async -> [PhotoMealEstimateItem] {
        if shouldUseRemote(configuration: configuration, isProOrTrial: isProOrTrial),
           let remote, let endpoint = configuration.endpoint {
            if let items = try? await remote.analyze(imageData: imageData, endpoint: endpoint),
               !items.isEmpty {
                return items
            }
        }
        return await onDevice(imageData)
    }
}

/// Plain legal notices shown in the app. Kept in one place so the
/// paywall, Settings, and onboarding always show the same words.
public enum LegalNotices {
    public static let nonAffiliation = "FuelForm is an independent app and is not affiliated with, sponsored by, or endorsed by WHOOP, Inc. or Apple Inc."

    public static let medicalDisclaimer = "For informational and fitness tracking purposes only — not medical advice. Consult a healthcare professional before making diet or exercise changes."

    /// Apple auto-renewal disclosure (App Review Guideline 3.1.2).
    /// Price and period come from the StoreKit product, so the text
    /// always matches the price the user is charged.
    public static func autoRenewalDisclosure(
        price: String, periodLabel: String, trialDays: Int?
    ) -> String {
        let lead: String
        if let trialDays, trialDays > 0 {
            lead = "\(trialDays)-day free trial, then \(price) per \(periodLabel)."
        } else {
            lead = "\(price) per \(periodLabel)."
        }
        return "\(lead) Payment is charged to your Apple ID account at confirmation of purchase. The subscription automatically renews unless it is canceled at least 24 hours before the end of the current period. Manage or cancel anytime in your Apple ID Account Settings."
    }
}
