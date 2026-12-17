import ShiftCore
import SwiftUI

struct ActivityView: View {
    let model: AppModel
    @ViewState private var week: [DailyLog]?
    @ViewState private var showingWeek = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Activity").font(.system(size: 14, weight: .semibold))
                Spacer()
                Picker("Activity period", selection: $showingWeek) {
                    Text("Today").tag(false)
                    Text("7 days").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).controlSize(.small)
                .frame(width: 128)
            }
            if showingWeek {
                if let week {
                    let shifts = week.map(\.shiftCount)
                    let total = shifts.reduce(0, +)
                    Text("\(total) \(total == 1 ? "shift" : "shifts") in the last 7 days")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    HStack(alignment: .bottom, spacing: 6) {
                        ForEach(shifts.indices, id: \.self) { i in
                            dayBar(count: shifts[i], maximum: max(1, shifts.max() ?? 1), offset: i - shifts.count + 1)
                        }
                    }
                } else {
                    Text("Couldn’t read this week’s activity.").foregroundStyle(.secondary)
                }
            } else {
                let log = model.todaySummary
                HStack(spacing: 0) {
                    stat("\(log.shiftCount)", "Shifts")
                        .help("Detected movements and times you chose “I moved”")
                    Divider().frame(height: 30)
                    stat("\(log.nudgeCount)", "Nudges")
                        .help("Stillness nudges sent today")
                    Divider().frame(height: 30)
                    stat(log.longestBoutSeconds > 0 ? ShiftStyle.duration(log.longestBoutSeconds) : "—", "Longest still")
                        .help("Longest completed still period today")
                }
                Group {
                    if let last = log.bouts.last(where: { $0.resolution == .moved || $0.resolution == .markedDone }) {
                        let time = last.endedAt.formatted(date: .omitted, time: .shortened)
                        Text(last.resolution == .moved ? "Last shift detected at \(time)" : "Last shift logged manually at \(time)")
                    } else {
                        Text("Shift detects movement automatically.")
                    }
                }
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
            }
        }
        .padding(14)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .onChange(of: showingWeek) { _, visible in
            if visible { week = model.weeklyLogsSnapshot()?.days }
        }
        .onChange(of: model.todaySummary) { _, _ in
            if showingWeek { week = model.weeklyLogsSnapshot()?.days }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.system(size: 21, weight: .semibold, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.72)
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func dayBar(count: Int, maximum: Int, offset: Int) -> some View {
        let date = Calendar.current.date(byAdding: .day, value: offset, to: Date()) ?? Date()
        return VStack(spacing: 5) {
            Text("\(count)").monospacedDigit()
            RoundedRectangle(cornerRadius: 4)
                .fill(count == 0 ? Color.secondary.opacity(0.18) : ShiftStyle.accent.opacity(offset == 0 ? 1 : 0.55))
                .frame(width: 22, height: count == 0 ? 2 : 4 + 38 * CGFloat(count) / CGFloat(maximum))
            Text(date, format: .dateTime.weekday(.abbreviated))
                .foregroundStyle(offset == 0 ? ShiftStyle.accent : .secondary)
        }
        .font(.system(size: 11, weight: .medium))
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(date.formatted(date: .complete, time: .omitted)), \(count) shifts")
    }
}
