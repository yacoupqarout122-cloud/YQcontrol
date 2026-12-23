// Added for YQcontrol (2026).

import SwiftUI

/// The button that finds out why the AI doesn't answer, and the switch for the free backup.
struct AICheckCard: View {
    @EnvironmentObject private var session: SessionController
    @AppStorage(SessionController.freeBackupKey) private var usesFreeBackup = false
    @StateObject private var check = AICheck()

    var body: some View {
        SettingGroup(title: "AI health", note: "The free backup steps in only when your AI fails. It costs nothing, but it is slower, has a daily limit, and free AIs may keep the screenshots they get.") {
            SettingRow(symbol: "stethoscope", title: "Check my AI", detail: "Finds out why it doesn’t answer") {
                Button(check.isRunning ? "Checking" : "Check") {
                    Task { await check.run(models: session.modelsInUse(), key: SecretStore.get(.openrouter)) }
                }
                .buttonStyle(SolidButtonStyle())
                .disabled(check.isRunning)
                .accessibilityIdentifier("check-ai")
            }
            ForEach(check.lines) { line in
                RowDivider()
                SettingRow(symbol: line.symbol, title: line.title, detail: detail(line.state)) { mark(line.state) }
            }
            RowDivider()
            SettingRow(symbol: "lifepreserver.fill", title: "Free backup AI", detail: "When nothing else answers") {
                Toggle("Free backup AI", isOn: $usesFreeBackup).labelsHidden().tint(Theme.toggle)
                    .accessibilityIdentifier("free-backup")
            }
        }
        .animation(.smooth, value: check.lines)
    }

    private func detail(_ state: AICheck.Line.State) -> String {
        switch state {
        case .waiting: "Checking…"
        case .good(let text), .bad(let text): text
        }
    }

    @ViewBuilder private func mark(_ state: AICheck.Line.State) -> some View {
        switch state {
        case .waiting: ProgressView()
        case .good: Image(systemName: "checkmark.circle.fill").font(.system(size: 22)).foregroundStyle(.green).accessibilityLabel("Works")
        case .bad: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 20)).foregroundStyle(.orange).accessibilityLabel("Problem")
        }
    }
}
