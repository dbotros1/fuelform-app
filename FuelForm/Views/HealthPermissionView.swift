import SwiftUI
import HealthKit

public struct HealthPermissionView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var isRequesting = false

    /// Header symbol size and row icon column; both scale with
    /// Dynamic Type (A29) so symbols grow with the text beside them.
    @ScaledMetric(relativeTo: .largeTitle) private var headerIconSize: CGFloat = 40
    @ScaledMetric(relativeTo: .body) private var iconColumnWidth: CGFloat = 28

    private let onDone: () -> Void

    public init(onDone: @escaping () -> Void) {
        self.onDone = onDone
    }

    private struct PermissionRow: Identifiable {
        let id = UUID()
        let symbol: String
        let label: String
    }

    private let readRows: [PermissionRow] = [
        PermissionRow(symbol: "flame.fill", label: "Calories burned, active and resting"),
        PermissionRow(symbol: "figure.walk", label: "Steps and distance"),
        PermissionRow(symbol: "heart.fill", label: "Heart rate, resting heart rate and HRV"),
        PermissionRow(symbol: "moon.fill", label: "Sleep from last night"),
        PermissionRow(symbol: "scalemass.fill", label: "Weight and body fat"),
        PermissionRow(symbol: "dumbbell.fill", label: "Workouts")
    ]

    private let writeRows: [PermissionRow] = [
        PermissionRow(symbol: "dumbbell.fill", label: "Workouts you log in FuelForm"),
        PermissionRow(symbol: "fork.knife", label: "Food and water you log in FuelForm")
    ]

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                readSection
                writeSection
                privacyLine
                if !HKHealthStore.isHealthDataAvailable() {
                    unavailableNote
                }
                buttons
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 24)
        }
        .background(Color.ffBackground)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "heart.text.square.fill")
                .font(.system(size: headerIconSize))
                .foregroundStyle(Color.ffAccent)
                .accessibilityHidden(true)

            Text("Connect Apple Health")
                .font(.ff(.title, weight: .bold))
                .foregroundStyle(Color.ffTextPrimary)

            Text("FuelForm uses Apple Health to show your activity, sleep and recovery alongside your training and food.")
                .font(.ff(.body))
                .foregroundStyle(Color.ffTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var readSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What FuelForm reads")
                .font(.ff(.headline))
                .foregroundStyle(Color.ffTextPrimary)

            VStack(spacing: 0) {
                ForEach(readRows) { row in
                    rowView(row)
                }
            }
            .background(Color.ffSurface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private var writeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What FuelForm writes")
                .font(.ff(.headline))
                .foregroundStyle(Color.ffTextPrimary)

            VStack(spacing: 0) {
                ForEach(writeRows) { row in
                    rowView(row)
                }
            }
            .background(Color.ffSurface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func rowView(_ row: PermissionRow) -> some View {
        HStack(spacing: 12) {
            Image(systemName: row.symbol)
                .font(.ff(.body))
                .foregroundStyle(Color.ffAccent)
                .frame(width: iconColumnWidth)
                .accessibilityHidden(true)

            Text(row.label)
                .font(.ff(.subheadline))
                .foregroundStyle(Color.ffTextPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var privacyLine: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.fill")
                .font(.ff(.subheadline))
                .foregroundStyle(Color.ffTextSecondary)
                .accessibilityHidden(true)

            Text("Your health data stays in Apple Health and on your devices. FuelForm never sells data.")
                .font(.ff(.subheadline))
                .foregroundStyle(Color.ffTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var unavailableNote: some View {
        Text("Apple Health is not available on this device, so this step is skipped. FuelForm still works fully without it.")
            .font(.ff(.subheadline))
            .foregroundStyle(Color.ffTextSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.ffSurface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var buttons: some View {
        VStack(spacing: 12) {
            Button {
                connect()
            } label: {
                Group {
                    if isRequesting {
                        ProgressView()
                            .tint(Color.ffBackground)
                    } else {
                        Text("Connect Apple Health")
                            .font(.ff(.headline))
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: 52)
                .foregroundStyle(Color.ffBackground)
                .background(Color.ffAccent)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isRequesting)

            Button {
                dismiss()
                onDone()
            } label: {
                Text("Not now")
                    .font(.ff(.body, weight: .medium))
                    .foregroundStyle(Color.ffTextSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 52)
            }
            .buttonStyle(.plain)
            .disabled(isRequesting)

            Text("FuelForm works fully without Apple Health. You can connect later in Settings.")
                .font(.ff(.footnote))
                .foregroundStyle(Color.ffTextSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func connect() {
        guard !isRequesting else { return }
        isRequesting = true
        Task {
            _ = await HealthKitManager.shared.requestAuthorization()
            isRequesting = false
            dismiss()
            onDone()
        }
    }
}
