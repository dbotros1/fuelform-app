import SwiftUI
import UIKit

/// Report a bug: shows the user exactly what will be shared — the
/// screenshot captured when they tapped "Report a bug", the device
/// and version facts, and their own description — then hands it to
/// the system share sheet. The app sends nothing itself; there is
/// no backend to send to, and the report never includes health data
/// beyond whatever is visible in the screenshot the user reviews.
struct ReportBugView: View {
    /// Captured by the presenting screen at tap time, before this
    /// view covered the screen the user was looking at.
    let screenshot: UIImage?
    let context: BugReport.Context

    @State private var notes = ""
    @State private var showingShareSheet = false

    init(screenshot: UIImage?, context: BugReport.Context = BugReport.currentContext()) {
        self.screenshot = screenshot
        self.context = context
    }

    var body: some View {
        List {
            Section {
                Text("Your report goes only where you send it. FuelForm has no server and receives nothing automatically.")
                    .font(.ff(.subheadline))
                    .foregroundStyle(Color.ffTextSecondary)
            }
            Section("What happened?") {
                TextField("Describe the problem in a sentence or two",
                          text: $notes, axis: .vertical)
                    .lineLimit(3...6)
                    .accessibilityLabel("What happened")
                    .accessibilityIdentifier("bugReport.notesField")
            }
            if let screenshot {
                Section("Screenshot") {
                    Image(uiImage: screenshot)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityLabel("Screenshot attached to the report")
                }
            }
            Section("Included with every report") {
                factRow("Device", "\(context.deviceModel) (\(context.deviceIdentifier))")
                factRow("System", "\(context.systemName) \(context.systemVersion)")
                factRow("App version", "FuelForm \(context.versionSummary)")
            }
            Section {
                Button {
                    showingShareSheet = true
                } label: {
                    HStack {
                        Spacer()
                        Label("Share report", systemImage: "square.and.arrow.up")
                            .font(.ff(.headline))
                        Spacer()
                    }
                }
                .accessibilityIdentifier("bugReport.shareButton")
            }
        }
        .navigationTitle("Report a bug")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingShareSheet) {
            ShareSheet(items: shareItems)
        }
    }

    private var shareItems: [Any] {
        var items: [Any] = [BugReport.reportText(context: context, notes: notes)]
        if let screenshot { items.append(screenshot) }
        return items
    }

    private func factRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(Color.ffTextSecondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.ff(.subheadline))
    }
}

/// Minimal UIActivityViewController wrapper. The user picks the
/// destination (Mail, Messages, Files, AirDrop); cancelling sends
/// nothing and loses nothing — the report stays on screen.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
