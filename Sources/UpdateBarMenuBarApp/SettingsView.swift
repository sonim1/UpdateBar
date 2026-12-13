#if os(macOS)
    import SwiftUI
    import UpdateBarCore

    @MainActor
    final class SettingsViewModel: ObservableObject {
        // Time-only values must remain valid on local daylight-saving transition days.
        static let timePickerCalendar: Calendar = {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            return calendar
        }()

        @Published var refreshInterval = "6h"
        @Published var requireHTTPS = true
        @Published var maxConcurrent = Config.default.update.maxConcurrent
        @Published var scheduleMode = Config.default.schedule.mode
        @Published var scheduleTime = Date(timeIntervalSinceReferenceDate: 9 * 60 * 60)
        @Published var status = "Ready"
        @Published var isRunning = false
        @Published var loadedConfig: Config?

        let version: String
        let build: String
        var onReload: () -> Void
        var onSave: () -> Void
        let onCheckForUpdates: () -> Void

        init(
            version: String,
            build: String,
            onReload: @escaping () -> Void,
            onSave: @escaping () -> Void,
            onCheckForUpdates: @escaping () -> Void
        ) {
            self.version = version
            self.build = build
            self.onReload = onReload
            self.onSave = onSave
            self.onCheckForUpdates = onCheckForUpdates
        }

        var pendingChanges: [String: String] {
            guard let loadedConfig else { return [:] }
            let parts = Self.timePickerCalendar.dateComponents(
                [.hour, .minute], from: scheduleTime)
            let values = [
                "refresh.interval": refreshInterval.trimmingCharacters(in: .whitespacesAndNewlines),
                "security.require_https_source": String(requireHTTPS),
                "update.max_concurrent": String(maxConcurrent),
                "schedule.mode": scheduleMode.rawValue,
                "schedule.time": String(format: "%02d:%02d", parts.hour ?? 9, parts.minute ?? 0),
            ]
            return values.filter { loadedConfig.get($0.key) != $0.value }
        }

        var validationMessage: String? {
            let interval = refreshInterval.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (try? Duration(parse: interval)) != nil else {
                return "Use a positive duration such as 30m, 6h, or 1d."
            }
            guard UpdateConfig.validRange.contains(maxConcurrent) else {
                return "Choose between 1 and 8 parallel updates."
            }
            return nil
        }

        var canSave: Bool {
            !isRunning && loadedConfig != nil && !pendingChanges.isEmpty && validationMessage == nil
        }

        var statusLabel: String {
            if isRunning { return status }
            if validationMessage != nil { return "Check input" }
            return pendingChanges.isEmpty ? "Ready" : "Unsaved changes"
        }
    }

    struct SettingsView: View {
        @ObservedObject var model: SettingsViewModel

        var body: some View {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Settings")
                                .font(.system(size: 22, weight: .semibold))
                            if !model.isRunning && !model.pendingChanges.isEmpty {
                                Text(model.statusLabel)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        section("Daily maintenance") {
                            Picker("Action", selection: $model.scheduleMode) {
                                Text("Off").tag(ScheduleMode.off)
                                Text("Check only").tag(ScheduleMode.check)
                                Text("Check and update approved items").tag(
                                    ScheduleMode.checkAndUpdate)
                            }
                            .accessibilityIdentifier("settings-schedule-mode")
                            DatePicker(
                                "Every day at (local time)", selection: $model.scheduleTime,
                                displayedComponents: .hourAndMinute
                            )
                            .environment(\.timeZone, SettingsViewModel.timePickerCalendar.timeZone)
                            .environment(\.calendar, SettingsViewModel.timePickerCalendar)
                            .disabled(model.scheduleMode == .off)
                            .accessibilityIdentifier("settings-schedule-time")
                            Text(
                                "Keep UpdateBar open for daily runs. If your Mac is asleep or a task is running, UpdateBar waits until it can start."
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            if model.scheduleMode == .checkAndUpdate {
                                Text(
                                    "Only enabled, unpinned tools with approved commands can update. You approve each command in Items."
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                        section("General") {
                            LabeledContent("Status cache lifetime") {
                                TextField("6h", text: $model.refreshInterval)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 150)
                                    .accessibilityIdentifier("settings-refresh-interval")
                            }
                            if let message = model.validationMessage {
                                Text(message)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                                    .accessibilityIdentifier("settings-validation-message")
                            }
                            Toggle("Require HTTPS sources", isOn: $model.requireHTTPS)
                            Stepper(
                                "Parallel updates: \(model.maxConcurrent)",
                                value: $model.maxConcurrent,
                                in: UpdateConfig.validRange
                            )
                            .accessibilityIdentifier("settings-max-concurrent")
                        }
                        section("UpdateBar app") {
                            HStack(spacing: 12) {
                                Image(nsImage: NSApp.applicationIconImage)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 32, height: 32)
                                    .accessibilityHidden(true)
                                LabeledContent("Current version") {
                                    Text(
                                        model.build.isEmpty || model.build == "—"
                                            ? model.version : "\(model.version) (\(model.build))"
                                    )
                                    .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Check for Updates", action: model.onCheckForUpdates)
                            }
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                HStack(spacing: 8) {
                    Text(model.status)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reload", action: model.onReload)
                    Button("Save", action: model.onSave)
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.canSave)
                        .accessibilityIdentifier("settings-save")
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .disabled(model.isRunning)
            .background(Color(nsColor: .windowBackgroundColor))
        }

        private func section<Content: View>(
            _ title: String,
            @ViewBuilder content: () -> Content
        ) -> some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.headline)
                VStack(alignment: .leading, spacing: 12, content: content)
                    .padding(16)
                    .background(
                        Color(nsColor: .controlBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 10)
                    )
            }
        }
    }
#endif
