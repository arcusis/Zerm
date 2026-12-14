import SwiftUI

struct TranscriptionListItem: View {
    let transcription: Transcription
    let isSelected: Bool
    let isChecked: Bool
    let onSelect: () -> Void
    let onToggleCheck: () -> Void

    @State private var isFileTranscriptOpen = false

    var body: some View {
        HStack(spacing: 8) {
            Toggle(
                "Select transcription",
                isOn: Binding(
                    get: { isChecked },
                    set: { _ in onToggleCheck() }
                )
            )
            .toggleStyle(CircularCheckboxStyle())
            .labelsHidden()

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(transcription.timestamp, format: .dateTime.month(.abbreviated).day().hour().minute())
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                    Spacer()
                    if transcription.duration > 0 {
                        Text(Duration.seconds(transcription.duration), format: .time(pattern: .minuteSecond))
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(Color.secondary.opacity(0.1))
                            )
                            .foregroundColor(.secondary)
                    }
                }

                HStack(alignment: .top, spacing: 6) {
                    Text(verbatim: transcription.displayText)
                        .font(.system(size: 12, weight: .regular))
                        .lineLimit(2)
                        .foregroundColor(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    CopyIconButton(textToCopy: transcription.displayText)
                }
            }
        }
        .padding(8)
        .zermSurface(cornerRadius: 10, isSelected: isSelected)
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
        .focusable()
        .onKeyPress(.return) {
            onSelect()
            return .handled
        }
        .onKeyPress(.space) {
            onSelect()
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction { onSelect() }
        .contextMenu {
            Button("Copy") {
                _ = ClipboardManager.copyToClipboard(transcription.displayText)
            }
            OpenFileTranscriptButton(transcriptionID: transcription.id) { isFileTranscriptOpen = true }
        }
        .fileTranscriptSheet(for: transcription.id, isPresented: $isFileTranscriptOpen)
    }
}

struct CircularCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(action: {
            configuration.isOn.toggle()
        }) {
            Image(systemName: configuration.isOn ? "checkmark.circle.fill" : "circle")
                .symbolRenderingMode(.hierarchical)
                .foregroundColor(configuration.isOn ? Color(NSColor.controlAccentColor) : .secondary)
                .font(.system(size: 18))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}
