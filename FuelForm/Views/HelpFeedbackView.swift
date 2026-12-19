import SwiftUI
import StoreKit
import UIKit

/// Where support mail goes.
///
/// Set Dec 3, 2026 (Danny's explicit choice): his own inbox,
/// daniel.samir1@gmail.com. Muse monitors that inbox for FuelForm
/// support mail. "Contact support" in Help opens a mail draft to
/// this address.
public enum SupportContact {
    public static let email: String? = "daniel.samir1@gmail.com"
}

/// Help and Feedback: answers first, then one-tap ways to reach a
/// human or report a problem.
///
/// The rating prompt rules live here too: the automatic prompt can
/// only appear after a weekly logging goal was reached (see
/// RatePrompt.swift), never on first launch, and at most once in
/// 120 days. The "Rate FuelForm" row is separate — a user who taps
/// it asked to rate, so it always opens the system rating flow.
struct HelpFeedbackView: View {
    @Environment(\.requestReview) private var requestReview
    @State private var bugScreenshot: UIImage?
    @State private var showBugReport = false
    @State private var showContactShare = false

    private let context = BugReport.currentContext()

    var body: some View {
        List {
            Section("Common questions") {
                ForEach(Self.faqs) { faq in
                    DisclosureGroup {
                        Text(faq.answer)
                            .font(.ff(.subheadline))
                            .foregroundStyle(Color.ffTextSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 4)
                    } label: {
                        Text(faq.question)
                            .font(.ff(.callout))
                            .foregroundStyle(Color.ffTextPrimary)
                    }
                }
            }

            Section("Get help") {
                Button {
                    // Captured now, before the report screen covers
                    // the screen the user was looking at.
                    bugScreenshot = BugReport.captureScreenshot()
                    showBugReport = true
                } label: {
                    Label("Report a bug", systemImage: "ladybug.fill")
                        .font(.ff(.callout))
                        .foregroundStyle(Color.ffTextPrimary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("help.reportBugRow")

                if let email = SupportContact.email {
                    Link(destination: Self.mailURL(email: email, context: context)) {
                        Label("Contact support", systemImage: "envelope.fill")
                            .font(.ff(.callout))
                            .foregroundStyle(Color.ffTextPrimary)
                    }
                    .accessibilityIdentifier("help.contactRow")
                    // The address itself, as visible plain text:
                    // it used to exist only as the link's
                    // destination. Shown on its own line so the
                    // full address stays readable on iPhone SE.
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Support email")
                            .font(.ff(.footnote))
                            .foregroundStyle(Color.ffTextSecondary)
                        Text(email)
                            .font(.ff(.callout))
                            .foregroundStyle(Color.ffTextPrimary)
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Support email \(email)")
                } else {
                    Button {
                        showContactShare = true
                    } label: {
                        Label("Contact support", systemImage: "envelope.fill")
                            .font(.ff(.callout))
                            .foregroundStyle(Color.ffTextPrimary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("help.contactRow")
                }
                Text("Reports include your device model, iOS version, and app version — never your health data.")
                    .font(.ff(.footnote))
                    .foregroundStyle(Color.ffTextSecondary)
            }

            Section("FuelForm") {
                Button {
                    requestReview()
                    RatePromptTracker.shared.markPrompted()
                } label: {
                    Label("Rate FuelForm", systemImage: "star.fill")
                        .font(.ff(.callout))
                        .foregroundStyle(Color.ffTextPrimary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("help.rateRow")
                HStack {
                    Text("Version")
                        .foregroundStyle(Color.ffTextSecondary)
                    Spacer()
                    // Same full version + build string Profile
                    // shows (`versionSummary`, e.g. "1.0 (31)").
                    Text(context.versionSummary)
                        .foregroundStyle(Color.ffTextSecondary)
                }
                .font(.ff(.subheadline))
            }
        }
        .navigationTitle("Help and Feedback")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showBugReport) {
            ReportBugView(screenshot: bugScreenshot, context: context)
        }
        .sheet(isPresented: $showContactShare) {
            ShareSheet(items: [Self.contactMessage(context: context)])
        }
        .task {
            // The automatic prompt: only after a positive moment,
            // only within the policy's caps, and opening Help is a
            // calm place for it — the user is already thinking
            // about the app. See RatePrompt.swift for the rules.
            if RatePromptTracker.shared.shouldPromptNow() {
                requestReview()
                RatePromptTracker.shared.markPrompted()
            }
        }
    }

    private static func mailURL(email: String, context: BugReport.Context) -> URL {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = email
        components.queryItems = [
            URLQueryItem(name: "subject", value: "FuelForm support"),
            URLQueryItem(name: "body", value: contactMessage(context: context)),
        ]
        return components.url ?? URL(string: "mailto:\(email)")!
    }

    private static func contactMessage(context: BugReport.Context) -> String {
        """

        ---
        Device: \(context.deviceModel) (\(context.deviceIdentifier))
        System: \(context.systemName) \(context.systemVersion)
        App: FuelForm \(context.versionSummary)
        """
    }

    private struct FAQ: Identifiable {
        let id = UUID()
        let question: String
        let answer: String
    }

    private static let faqs: [FAQ] = [
        FAQ(question: "How is my deficit calculated?",
            answer: "FuelForm adds up your burn — Apple Health activity, your workouts, and WHOOP if you connect it — reconciles the sources so nothing is counted twice, and subtracts what you ate. The number on Today is the result: below zero is a deficit, above is a surplus."),
        FAQ(question: "Why did my targets change?",
            answer: "With adaptive targets on, FuelForm compares your weight trend with what you logged and nudges your calorie and protein targets toward what your body actually does. You can turn adaptive targets off, or set your own numbers, in Profile, under Goals."),
        FAQ(question: "How do I connect Apple Health?",
            answer: "In Profile, tap Apple Health and allow the data you want to share. You can change or revoke access any time in the Settings app, under Health. FuelForm works fully without it — Health just fills in your burn automatically."),
        FAQ(question: "How do I connect WHOOP?",
            answer: "In Profile, tap WHOOP and sign in with your WHOOP account. WHOOP is a FuelForm Pro feature. Your sign-in token stays in your device Keychain, and your data travels between your device and WHOOP."),
        FAQ(question: "What does FuelForm Pro include?",
            answer: "WHOOP integration, the True Deficit engine with source reconciliation, adaptive targets, the reality check and insights, the weekly report, unlimited history, and CSV export. Food and workout logging, Apple Health sync, and the Today screen are free."),
        FAQ(question: "How do I cancel FuelForm Pro?",
            answer: "Subscriptions are managed by Apple: open Settings, tap your name, then Subscriptions, and choose FuelForm. Deleting the app does not cancel a subscription."),
        FAQ(question: "How do I restore a purchase?",
            answer: "Open the paywall — tap FuelForm Pro in Profile, or any feature marked Pro — and tap Restore purchases. Your subscription is tied to your Apple account, so this works on any device signed in to the same account."),
        FAQ(question: "Where does my data live?",
            answer: "On your device and, if you use iCloud, in your own private iCloud account. FuelForm has no server and never sells data. To remove everything, use Delete account and data in Profile."),
        FAQ(question: "Does FuelForm work offline?",
            answer: "Yes. Logging, history, and your deficit all work offline. Food database lookups and WHOOP sync need a connection and catch up when you are back online."),
    ]
}
