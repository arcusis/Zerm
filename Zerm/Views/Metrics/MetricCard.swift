import SwiftUI

struct MetricCard: View {
    let icon: String
    let title: LocalizedStringKey
    /// Already formatted for the current locale.
    let value: String
    /// Already localized; shown as-is.
    let detail: String?
    let color: Color
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(title)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: icon)
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
            }
            Text(verbatim: value)
                .font(.title.bold().monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
            if let detail, !detail.isEmpty {
                Text(verbatim: detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(16)
        .metricsCardSurface()
        .accessibilityElement(children: .combine)
    }
}
