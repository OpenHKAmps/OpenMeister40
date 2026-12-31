// Local read-only test progress window. No network access or device handles.
import AppKit
import SwiftUI

struct Check: Decodable {
    let name: String
    let note: String
    let state: String

    var color: Color {
        switch state {
        case "pass": return Color(red: 0.33, green: 0.89, blue: 0.70)
        case "active": return Color.cyan
        case "issue": return Color.orange
        default: return Color.secondary
        }
    }

    var icon: String {
        switch state {
        case "pass": return "checkmark.circle.fill"
        case "active": return "waveform.circle.fill"
        case "issue": return "exclamationmark.circle.fill"
        default: return "circle.dashed"
        }
    }
}

struct Report: Decodable {
    let title: String
    let detail: String
    let checks: [Check]
    let footer: String
}

struct Dashboard: View {
    let url: URL

    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { tick in
            if let bytes = try? Data(contentsOf: url),
               let report = try? JSONDecoder().decode(Report.self, from: bytes) {
                status(report)
            } else {
                Text("Waiting for test results…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(LinearGradient(colors: [Color(red: 0.055, green: 0.11, blue: 0.16),
                                            Color(red: 0.035, green: 0.045, blue: 0.065)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .preferredColorScheme(.dark)
    }

    func status(_ report: Report) -> some View {
        let count = report.checks.filter { $0.state == "pass" }.count
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("OPENMEISTER", systemImage: "waveform").tracking(1.4)
                Spacer()
                Label("READ ONLY", systemImage: "lock.fill")
            }.font(.caption.bold()).foregroundStyle(.cyan)
            HStack(alignment: .firstTextBaseline) {
                Text(report.title).font(.title2.bold())
                Spacer()
                Text("\(count) / \(report.checks.count)").font(.title3.monospacedDigit().bold())
            }
            ProgressView(value: Double(count), total: Double(max(1, report.checks.count))).tint(.cyan)
            Text(report.detail).font(.callout).foregroundStyle(.secondary)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(report.checks.indices, id: \.self) { i in
                        let row = report.checks[i]
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: row.icon).foregroundStyle(row.color)
                                .frame(width: 20).font(.title3)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.name).font(.headline)
                                Text(row.note).font(.callout).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                        }.accessibilityElement(children: .combine)
                    }
                }.padding(.vertical, 4)
            }
            Divider()
            Text(report.footer).font(.callout).foregroundStyle(.cyan)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(22)
    }
}

guard CommandLine.arguments.count == 2 else { exit(64) }
let file = URL(fileURLWithPath: CommandLine.arguments[1])
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let size = NSSize(width: 480, height: 625)
let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                      styleMask: [.titled, .closable, .miniaturizable, .resizable],
                      backing: .buffered, defer: false)
window.title = "OpenMeister   •   GrandMeister Deluxe 40"
window.appearance = NSAppearance(named: .darkAqua)
window.contentMinSize = NSSize(width: 390, height: 350)
window.contentView = NSHostingView(rootView: Dashboard(url: file))
if let visible = NSScreen.main?.visibleFrame {
    window.setFrameTopLeftPoint(NSPoint(x: visible.maxX - size.width - 24,
                                        y: visible.maxY - 24))
}
let observer = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                       object: window, queue: .main) { _ in
    NSApp.terminate(nil)
}
window.orderFrontRegardless()
app.run()
