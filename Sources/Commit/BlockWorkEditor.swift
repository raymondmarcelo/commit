import SwiftUI

struct BlockWorkEditor: View {
    @Environment(\.dismiss) private var dismiss
    let store: PlannerStore
    let event: ScheduleEvent
    @State private var hours = "0"
    @State private var minutes = "00"
    @State private var seconds = "00"
    @FocusState private var focusedUnit: String?
    private var timerActive: Bool { store.activeSession?.commitmentID == event.commitmentID }
    private var tooLong: Bool { (total ?? 0) > event.duration + 0.5 }
    /// Block start up to the red "now" line, capped at the block's end.
    private var workedUntilNow: Double { max(0, min(event.end, store.scheduleTime()).timeIntervalSince(event.start)) }
    private var total: Double? {
        guard let h = Int(hours), let m = Int(minutes), let s = Int(seconds),
              (0...9999).contains(h), (0...59).contains(m), (0...59).contains(s) else { return nil }
        return Double(h * 3600 + m * 60 + s)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Adjust recorded time").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                Text(event.title).font(.system(size: 22, weight: .semibold)).lineLimit(2)
                Text("\(TimeText.range(event.start, event.end)) · \(TimeText.duration(event.duration)) block")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }

            VStack(spacing: 18) {
                HStack(alignment: .top, spacing: 6) {
                    timeField("Hours", text: $hours, width: hours.count > 2 ? 112 : 70)
                    timeSeparator
                    timeField("Minutes", text: $minutes, width: 70)
                    timeSeparator
                    timeField("Seconds", text: $seconds, width: 70)
                }
                .frame(maxWidth: .infinity)

                VStack(spacing: 2) {
                    Slider(value: Binding(
                        get: { min(max(total ?? 0, 0), max(event.duration, 1)) },
                        set: { focusedUnit = nil; setTime($0) }
                    ), in: 0...max(event.duration, 1), step: 1)
                    .disabled(timerActive)
                    .accessibilityLabel("Recorded time")
                    .accessibilityValue("\(hours) hours, \(minutes) minutes, \(seconds) seconds")
                    HStack {
                        Text("0")
                        Spacer()
                        Text(TimeText.duration(event.duration))
                    }.font(.system(size: 11)).foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    preset("Full block", symbol: "checkmark", duration: event.duration)
                    preset("Up to now", symbol: "clock", duration: workedUntilNow)
                        .disabled(workedUntilNow < 1)
                        .help("Record \(TimeText.range(event.start, min(event.end, store.scheduleTime())))")
                    preset("Missed", symbol: "minus", duration: 0)
                        .disabled(event.end > store.scheduleTime())
                        .help("Set recorded time to zero after the block ends")
                }.disabled(timerActive)
            }
            .padding(.vertical, 26)

            Group {
                if timerActive {
                    Label("Stop this work’s timer before adjusting its time.", systemImage: "pause.circle")
                        .foregroundStyle(.orange)
                } else if total == nil {
                    Text("Use whole numbers; minutes and seconds must be 0–59.").foregroundStyle(.red)
                } else if tooLong {
                    Text("Time can’t exceed this \(TimeText.duration(event.duration)) block.").foregroundStyle(.red)
                } else {
                    Text("Saving replaces recorded time and updates debt and goals.").foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 20)

            Divider()
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save time") {
                    if let total, store.setRecordedWork(for: event, seconds: total) { dismiss() }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(total == nil || tooLong || timerActive)
            }.padding(.top, 16)
        }
        .padding(24).frame(width: 420)
        .onAppear {
            setTime(store.sessions.filter { $0.eventID == event.id }.reduce(0) { $0 + store.sessionDuration($1) })
        }
    }

    private var timeSeparator: some View {
        Text(":").font(.system(size: 38, weight: .light, design: .rounded))
            .foregroundStyle(.tertiary).padding(.top, 3)
            .accessibilityHidden(true)
    }

    private func timeField(_ label: String, text: Binding<String>, width: CGFloat) -> some View {
        VStack(spacing: 5) {
            TextField(label, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 38, weight: .medium, design: .rounded))
                .monospacedDigit()
                .multilineTextAlignment(.center)
                .padding(.vertical, 3)
                .background(focusedUnit == label ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(focusedUnit == label ? Color.accentColor : .clear, lineWidth: 2)
                }
                .focused($focusedUnit, equals: label)
                .accessibilityLabel(label)
                .disabled(timerActive)
            Text(label.lowercased()).font(.system(size: 11)).foregroundStyle(.secondary)
        }.frame(width: width)
    }

    private func preset(_ title: String, symbol: String, duration: Double) -> some View {
        Button {
            focusedUnit = nil
            setTime(duration)
        } label: {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
    }

    private func setTime(_ duration: Double) {
        let value = Int(max(0, duration).rounded())
        hours = String(value / 3600)
        minutes = String(format: "%02d", value / 60 % 60)
        seconds = String(format: "%02d", value % 60)
    }
}
