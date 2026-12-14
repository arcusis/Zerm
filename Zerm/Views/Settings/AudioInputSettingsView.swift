import SwiftUI

struct AudioInputSettingsView: View {
    @ObservedObject var audioDeviceManager = AudioDeviceManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("PreserveBluetoothMediaQuality") private var preserveBluetoothMediaQuality = true

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                heroSection
                mainContent
            }
        }
        .background(Color(NSColor.controlBackgroundColor))
    }

    private var mainContent: some View {
        VStack(spacing: 24) {
            selectedMicrophoneSummary
            inputModeSection
            bluetoothMediaQualitySection

            switch audioDeviceManager.inputMode {
            case .systemDefault:
                systemDefaultSection
            case .custom:
                customDeviceSection
            case .prioritized:
                prioritizedDevicesSection
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 24)
    }

    private var selectedMicrophoneSummary: some View {
        HStack(spacing: 12) {
            Image(systemName: "mic")
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text("Current Microphone")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(verbatim: currentMicrophoneName)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 0)
        }
        .accessibilityIdentifier("settings-current-microphone-summary")
    }

    private var currentMicrophoneName: String {
        let currentDeviceID = audioDeviceManager.getCurrentDevice()
        return audioDeviceManager.availableDevices.first(where: { $0.id == currentDeviceID })?.name
            ?? String(localized: "No device available")
    }

    private var heroSection: some View {
        CompactHeroSection(
            icon: "waveform",
            title: String(localized: "Audio Input"),
            description: String(localized: "Configure your microphone preferences")
        )
    }

    private var bluetoothMediaQualitySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $preserveBluetoothMediaQuality) {
                HStack(spacing: 4) {
                    Text("Preserve Bluetooth Media Quality")
                    InfoTip(
                        String(
                            localized:
                                "Keeps music and video at full headphone quality while dictating. If the chosen microphone is Bluetooth, Zerem records from the Mac's built-in microphone, or another connected non-Bluetooth microphone, without changing your system audio devices. With the lid closed the built-in microphone is off, so another microphone is needed."
                        )
                    )
                }
            }

            Text(
                "Bluetooth cannot provide high-quality playback while its microphone is active. Turn this off only when you specifically want to record through the headset microphone."
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var inputModeSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 4) {
                Text("Input Mode")
                    .font(.title2)
                    .fontWeight(.semibold)

                InfoTip(
                    String(
                        localized:
                            "How Zerem picks the microphone to record from. System Default follows whatever macOS is set to, so it changes when you plug in headphones. Custom Device pins one microphone and always uses it. Prioritized keeps an ordered list and takes the first device that is actually plugged in — the right choice if you move between a desk mic and a laptop."
                    ),
                    doc: .audioInput
                )
            }

            HStack(spacing: 20) {
                ForEach(AudioInputMode.allCases, id: \.self) { mode in
                    InputModeCard(
                        mode: mode,
                        isSelected: audioDeviceManager.inputMode == mode,
                        action: { audioDeviceManager.selectInputMode(mode) }
                    )
                }
            }
        }
    }

    private var systemDefaultSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 4) {
                Text("Recording Device")
                    .font(.title2)
                    .fontWeight(.semibold)

                InfoTip(
                    String(
                        localized:
                            "The microphone Zerem will record from. Zerem follows the macOS default unless Bluetooth media protection redirects a Bluetooth headset to a non-Bluetooth microphone. Switch to Custom Device if you want the preference pinned instead."
                    ),
                    doc: .audioInput
                )
            }

            HStack {
                Image(systemName: "display")
                    .foregroundStyle(.secondary)

                Text(
                    audioDeviceManager.availableDevices.first(where: {
                        $0.id == audioDeviceManager.getCurrentDevice()
                    })?.name ?? String(localized: "No device available")
                )
                .foregroundStyle(.primary)

                Spacer()

                Label("Active", systemImage: "wave.3.right")
                    .font(.caption)
                    .foregroundStyle(.green)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(.green.opacity(0.1))
                    )
            }
            .padding()
            .background(CardBackground(isSelected: false))
        }
    }

    private var customDeviceSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                HStack(spacing: 4) {
                    Text("Available Devices")
                        .font(.title2)
                        .fontWeight(.semibold)

                    InfoTip(
                        String(
                            localized:
                                "Pick the one microphone Zerem always records from. It stays selected even when macOS switches its own input, which keeps transcripts consistent if you have several devices connected. If the chosen device is unplugged, recording falls back to the system default."
                        ),
                        doc: .audioInput
                    )
                }

                Spacer()

                Button(action: { audioDeviceManager.loadAvailableDevices() }) {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Rescan for microphones connected since this window opened")
            }

            VStack(spacing: 12) {
                ForEach(audioDeviceManager.availableDevices, id: \.id) { device in
                    DeviceSelectionCard(
                        name: device.name,
                        isSelected: audioDeviceManager.selectedDeviceID == device.id,
                        isActive: audioDeviceManager.getCurrentDevice() == device.id
                    ) {
                        audioDeviceManager.selectDevice(id: device.id)
                    }
                }
            }
        }
    }

    private var prioritizedDevicesSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            if audioDeviceManager.availableDevices.isEmpty {
                emptyDevicesState
            } else {
                prioritizedDevicesContent
                Divider().padding(.vertical, 8)
                availableDevicesContent
            }
        }
    }

    private var prioritizedDevicesContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text("Prioritized Devices")
                        .font(.title2)
                        .fontWeight(.semibold)

                    InfoTip(
                        String(
                            localized:
                                "Your ranked list of microphones. Number 1 is used whenever it is connected, otherwise Zerem tries number 2, and so on. Use the up and down arrows to reorder, and the red minus to drop a device back to the available list."
                        ),
                        doc: .audioInput
                    )
                }
                Text(
                    "Devices will be used in order of priority. If a device is unavailable, the next one will be tried. If no prioritized device is available, the built-in microphone will be used."
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            if audioDeviceManager.prioritizedDevices.isEmpty {
                Text("No prioritized devices")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                prioritizedDevicesList
            }
        }
    }

    private var availableDevicesContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                Text("Available Devices")
                    .font(.title2)
                    .fontWeight(.semibold)

                InfoTip(
                    String(
                        localized:
                            "Microphones Zerem can see that are not yet in your priority list. Use the blue plus to add one — it joins the bottom of the list, and you can move it up from there."
                    ),
                    doc: .audioInput
                )
            }

            availableDevicesList
        }
    }

    private var emptyDevicesState: some View {
        VStack(spacing: 16) {
            Image(systemName: "mic.slash.circle.fill")
                .font(.system(size: 48))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)

            VStack(spacing: 8) {
                Text("No Audio Devices")
                    .font(.headline)
                Text("Connect an audio input device to get started")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(40)
        .background(CardBackground(isSelected: false))
    }

    private var prioritizedDevicesList: some View {
        VStack(spacing: 12) {
            ForEach(audioDeviceManager.prioritizedDevices.sorted(by: { $0.priority < $1.priority })) { device in
                devicePriorityCard(for: device)
            }
        }
    }

    private func devicePriorityCard(for prioritizedDevice: PrioritizedDevice) -> some View {
        let device = audioDeviceManager.availableDevices.first(where: { $0.uid == prioritizedDevice.id })
        return DevicePriorityCard(
            name: prioritizedDevice.name,
            priority: prioritizedDevice.priority,
            isActive: device.map { audioDeviceManager.getCurrentDevice() == $0.id } ?? false,
            isPrioritized: true,
            isAvailable: device != nil,
            canMoveUp: prioritizedDevice.priority > 0,
            canMoveDown: prioritizedDevice.priority < audioDeviceManager.prioritizedDevices.count - 1,
            onTogglePriority: { audioDeviceManager.removePrioritizedDevice(id: prioritizedDevice.id) },
            onMoveUp: { moveDeviceUp(prioritizedDevice) },
            onMoveDown: { moveDeviceDown(prioritizedDevice) }
        )
    }

    private var availableDevicesList: some View {
        let unprioritizedDevices = audioDeviceManager.availableDevices.filter { device in
            !audioDeviceManager.prioritizedDevices.contains { $0.id == device.uid }
        }

        return Group {
            if unprioritizedDevices.isEmpty {
                Text("No additional devices available")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(unprioritizedDevices, id: \.id) { device in
                    DevicePriorityCard(
                        name: device.name,
                        priority: nil,
                        isActive: audioDeviceManager.getCurrentDevice() == device.id,
                        isPrioritized: false,
                        isAvailable: true,
                        canMoveUp: false,
                        canMoveDown: false,
                        onTogglePriority: {
                            audioDeviceManager.addPrioritizedDevice(uid: device.uid, name: device.name)
                        },
                        onMoveUp: {},
                        onMoveDown: {}
                    )
                }
            }
        }
    }

    private func moveDeviceUp(_ device: PrioritizedDevice) {
        guard device.priority > 0,
            let currentIndex = audioDeviceManager.prioritizedDevices.firstIndex(where: { $0.id == device.id })
        else { return }

        var devices = audioDeviceManager.prioritizedDevices
        devices.swapAt(currentIndex, currentIndex - 1)
        updatePriorities(devices)
    }

    private func moveDeviceDown(_ device: PrioritizedDevice) {
        guard device.priority < audioDeviceManager.prioritizedDevices.count - 1,
            let currentIndex = audioDeviceManager.prioritizedDevices.firstIndex(where: { $0.id == device.id })
        else { return }

        var devices = audioDeviceManager.prioritizedDevices
        devices.swapAt(currentIndex, currentIndex + 1)
        updatePriorities(devices)
    }

    private func updatePriorities(_ devices: [PrioritizedDevice]) {
        let updatedDevices = devices.enumerated().map { index, device in
            PrioritizedDevice(id: device.id, name: device.name, priority: index)
        }
        audioDeviceManager.updatePriorities(devices: updatedDevices)
    }
}

struct InputModeCard: View {
    let mode: AudioInputMode
    let isSelected: Bool
    let action: () -> Void

    private var icon: String {
        switch mode {
        case .systemDefault: return "display"
        case .custom: return "mic.circle.fill"
        case .prioritized: return "list.number"
        }
    }

    private var description: String {
        switch mode {
        case .systemDefault: return String(localized: "Use your Mac's default input")
        case .custom: return String(localized: "Select a specific input device")
        case .prioritized: return String(localized: "Set up device priority order")
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 28))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)

                VStack(alignment: .leading, spacing: 4) {
                    Text(LocalizedStringKey(mode.rawValue))
                        .font(.headline)

                    Text(verbatim: description)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(CardBackground(isSelected: isSelected))
        }
        .buttonStyle(.plain)
    }
}

struct DeviceSelectionCard: View {
    let name: String
    let isSelected: Bool
    let isActive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .font(.system(size: 18))

                Text(verbatim: name)
                    .foregroundStyle(.primary)

                Spacer()

                if isActive {
                    Label("Active", systemImage: "wave.3.right")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(.green.opacity(0.1))
                        )
                }
            }
            .padding()
            .background(CardBackground(isSelected: isSelected))
        }
        .buttonStyle(.plain)
    }
}

struct DevicePriorityCard: View {
    let name: String
    let priority: Int?
    let isActive: Bool
    let isPrioritized: Bool
    let isAvailable: Bool
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onTogglePriority: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void

    var body: some View {
        HStack {
            // Priority number or dash
            if let priority = priority {
                Text(verbatim: "\(priority + 1)")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24)
            } else {
                Text("-")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24)
            }

            // Device name
            Text(verbatim: name)
                .foregroundStyle(isAvailable ? .primary : .secondary)

            Spacer()

            // Status and Controls
            HStack(spacing: 12) {
                // Active status
                if isActive {
                    Label("Active", systemImage: "wave.3.right")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(.green.opacity(0.1))
                        )
                } else if !isAvailable && isPrioritized {
                    Label("Unavailable", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(Color(.windowBackgroundColor).opacity(0.4))
                        )
                }

                // Priority controls (only show if prioritized)
                if isPrioritized {
                    HStack(spacing: 2) {
                        Button(action: onMoveUp) {
                            Image(systemName: "chevron.up")
                                .foregroundStyle(canMoveUp ? Color.accentColor : .secondary.opacity(0.5))
                        }
                        .disabled(!canMoveUp)
                        .accessibilityLabel(Text(verbatim: moveUpAccessibilityLabel))

                        Button(action: onMoveDown) {
                            Image(systemName: "chevron.down")
                                .foregroundStyle(canMoveDown ? Color.accentColor : .secondary.opacity(0.5))
                        }
                        .disabled(!canMoveDown)
                        .accessibilityLabel(Text(verbatim: moveDownAccessibilityLabel))
                    }
                }

                // Toggle priority button
                Button(action: onTogglePriority) {
                    Image(systemName: isPrioritized ? "minus.circle.fill" : "plus.circle.fill")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(isPrioritized ? .red : Color.accentColor)
                }
                .accessibilityLabel(Text(verbatim: togglePriorityAccessibilityLabel))
            }
            .buttonStyle(.plain)
        }
        .padding()
        .background(CardBackground(isSelected: false))
    }

    private var moveUpAccessibilityLabel: String {
        String.localizedStringWithFormat(
            String(localized: "Move %@ up in microphone priority"),
            name
        )
    }

    private var moveDownAccessibilityLabel: String {
        String.localizedStringWithFormat(
            String(localized: "Move %@ down in microphone priority"),
            name
        )
    }

    private var togglePriorityAccessibilityLabel: String {
        let format =
            isPrioritized
            ? String(localized: "Remove %@ from microphone priority")
            : String(localized: "Add %@ to microphone priority")
        return String.localizedStringWithFormat(format, name)
    }
}
