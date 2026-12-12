import SwiftUI

#if SWIFT_PACKAGE
import HypermailCore
#endif

struct SnoozeDialog: View {
    let subject: String
    let confirm: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mailTypography) private var typography
    @Environment(\.calendar) private var calendar
    @FocusState private var optionsFocused: Bool
    @State private var referenceDate = Date()
    @State private var date = Date()
    @State private var pickingDate = false
    @State private var selected = 0
    @State private var hovered: Int?

    private var theme: MailTheme { MailTheme(dark: scheme == .dark) }
    private var customIndex: Int { SnoozePreset.allCases.count }
    private let localNotice = "Snoozes apply to Hypermail on this Mac."

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if pickingDate {
                    MailIconButton(label: "Back to snooze options", symbol: "arrow.left") {
                        pickingDate = false
                    }
                } else {
                    Image(systemName: "clock")
                        .font(typography.font(size: 14, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .frame(width: 32, height: 32)
                        .background(theme.accentBackground, in: RoundedRectangle(cornerRadius: 7))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(pickingDate ? "Pick a date" : "Snooze conversation")
                        .font(typography.font(size: 15, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(subject)
                        .font(typography.font(size: 12))
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Button {
                    dismiss()
                } label: {
                    KeyCaps(label: "Esc")
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Cancel snooze")
            }
            .padding(15)

            divider
            if pickingDate {
                customDatePicker
            } else {
                options
                divider
                Text(localNotice)
                    .font(typography.font(size: 11))
                    .foregroundStyle(theme.muted)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 10)
            }
        }
        .frame(width: 392)
        .foregroundStyle(theme.text)
        .tint(theme.accent)
        .presentationBackground(theme.elevated)
    }

    private var divider: some View {
        Rectangle().fill(theme.line).frame(height: 1)
    }

    private var options: some View {
        VStack(spacing: 1) {
            ForEach(Array(SnoozePreset.allCases.enumerated()), id: \.element) { index, preset in
                if let date = preset.date(relativeTo: referenceDate, calendar: calendar) {
                    option(index, title: title(for: preset, date: date), icon: "calendar") {
                        Text(date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                    }
                }
            }
            option(customIndex, title: "Pick a date", icon: "calendar.badge.plus") {
                Image(systemName: "chevron.right").accessibilityHidden(true)
            }
        }
        .padding(6)
        .focusable()
        .focusEffectDisabled()
        .focused($optionsFocused)
        .defaultFocus($optionsFocused, true)
        .task {
            await Task.yield()
            guard !Task.isCancelled else { return }
            optionsFocused = true
        }
        .onKeyPress(.upArrow) {
            moveSelection(-1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            moveSelection(1)
            return .handled
        }
        .onKeyPress(.return) {
            choose(selected)
            return .handled
        }
    }

    private func option<Trailing: View>(
        _ index: Int, title: String, icon: String, @ViewBuilder trailing: @escaping () -> Trailing
    ) -> some View {
        MailMenuOption(
            index: index, title: title, icon: icon, selected: selected,
            hovered: $hovered, action: { choose(index) }, trailing: trailing)
    }

    private var customDatePicker: some View {
        let future = date > Date()
        return VStack(spacing: 0) {
            SnoozeCalendar(selection: $date, today: calendar.startOfDay(for: referenceDate), theme: theme)
                .padding(12)
            divider
            HStack {
                Text(date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
                    .fontWeight(.medium)
                Spacer()
                DatePicker("Snooze time", selection: $date, displayedComponents: .hourAndMinute)
                    .labelsHidden()
            }
            .font(typography.font(size: 13))
            .padding(12)
            divider
            HStack(spacing: 12) {
                Text(future ? localNotice : "Choose a time in the future.")
                    .font(typography.font(size: 11))
                    .foregroundStyle(future ? theme.muted : theme.accent)
                Spacer()
                Button("Snooze") { snooze(until: date) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!future)
            }
            .padding(12)
        }
    }

    private func title(for preset: SnoozePreset, date: Date) -> String {
        switch preset {
        case .tomorrow: return "Tomorrow"
        case .inTwoDays, .inThreeDays: return date.formatted(.dateTime.weekday(.wide))
        case .nextWeek: return "Next week"
        }
    }

    private func moveSelection(_ offset: Int) {
        hovered = nil
        selected = max(0, min(customIndex, selected + offset))
    }

    private func choose(_ index: Int) {
        if index == customIndex {
            selected = index
            hovered = nil
            referenceDate = Date()
            date =
                SnoozePreset.tomorrow.date(relativeTo: referenceDate, calendar: calendar)
                ?? referenceDate.addingTimeInterval(3_600)
            pickingDate = true
        } else if let date = SnoozePreset.allCases[index].date(relativeTo: referenceDate, calendar: calendar) {
            snooze(until: date)
        }
    }

    private func snooze(until date: Date) {
        let now = Date()
        guard date > now else {
            referenceDate = now
            return
        }
        confirm(date)
        dismiss()
    }
}

private struct SnoozeCalendar: View {
    @Binding var selection: Date
    let today: Date
    let theme: MailTheme
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @Environment(\.mailTypography) private var typography
    @FocusState private var gridFocused: Bool
    @State private var browsedMonth: Date?
    @State private var hoveredDay: Date?

    private var month: Date {
        let date = browsedMonth ?? selection
        return calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    private var dateFormat: Date.FormatStyle {
        Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }

    var body: some View {
        let weekdays = calendar.shortStandaloneWeekdaySymbols
        let firstWeekday = calendar.firstWeekday - 1
        let weekdayCount = weekdays.count
        let leadingCells = (calendar.component(.weekday, from: month) - 1 - firstWeekday + weekdayCount) % weekdayCount
        let days = calendar.range(of: .day, in: .month, for: month)?.count ?? 0
        let isCurrentMonth = calendar.isDate(month, equalTo: today, toGranularity: .month)

        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Text(month.formatted(dateFormat.month(.wide).year()))
                    .font(typography.font(size: 14, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                MailIconButton(label: "Previous month", symbol: "chevron.left") { browse(-1) }
                    .disabled(isCurrentMonth)
                    .opacity(isCurrentMonth ? 0.42 : 1)
                MailIconButton(label: "Next month", symbol: "chevron.right") { browse(1) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: weekdayCount), spacing: 3) {
                ForEach(weekdays.indices, id: \.self) { index in
                    Text(weekdays[(firstWeekday + index) % weekdayCount])
                        .font(typography.font(size: 11, weight: .medium))
                        .foregroundStyle(theme.muted)
                        .frame(height: 22)
                        .accessibilityHidden(true)
                }
                ForEach(0..<(leadingCells + days), id: \.self) { index in
                    if index >= leadingCells,
                        let day = calendar.date(byAdding: .day, value: index - leadingCells, to: month)
                    {
                        dayButton(day)
                    } else {
                        Color.clear.frame(height: 30).accessibilityHidden(true)
                    }
                }
            }
            .frame(height: 220, alignment: .top)
            .focusable()
            .focusEffectDisabled()
            .focused($gridFocused)
            .defaultFocus($gridFocused, true)
            .onKeyPress(.leftArrow) {
                moveDay(-1)
                return .handled
            }
            .onKeyPress(.rightArrow) {
                moveDay(1)
                return .handled
            }
            .onKeyPress(.upArrow) {
                moveDay(-weekdayCount)
                return .handled
            }
            .onKeyPress(.downArrow) {
                moveDay(weekdayCount)
                return .handled
            }
        }
        .padding(10)
        .background(theme.canvas, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(theme.line).allowsHitTesting(false) }
    }

    private func dayButton(_ day: Date) -> some View {
        let isSelected = calendar.isDate(day, inSameDayAs: selection)
        let isToday = calendar.isDate(day, inSameDayAs: today)
        let isPast = day < today
        let shape = RoundedRectangle(cornerRadius: 5)

        return Button {
            select(day)
            gridFocused = true
        } label: {
            Text(calendar.component(.day, from: day), format: .number)
                .font(typography.font(size: 13, weight: isToday || isSelected ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(isSelected || isToday ? theme.accent : theme.text)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(
                    isSelected ? theme.accentBackground : hoveredDay == day ? theme.selected : .clear, in: shape
                )
                .overlay { shape.strokeBorder(isToday || (isSelected && gridFocused) ? theme.accent : .clear) }
                .contentShape(Rectangle())
                .opacity(isPast ? 0.35 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isPast)
        .onHover { inside in
            if inside && !isPast { hoveredDay = day } else if hoveredDay == day { hoveredDay = nil }
        }
        .accessibilityLabel(day.formatted(dateFormat.weekday(.wide).month(.wide).day().year()))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func browse(_ offset: Int) {
        guard let next = calendar.date(byAdding: .month, value: offset, to: month),
            let end = calendar.dateInterval(of: .month, for: next)?.end,
            end > today
        else { return }
        browsedMonth = next
        hoveredDay = nil
    }

    private func moveDay(_ offset: Int) {
        if calendar.isDate(selection, equalTo: month, toGranularity: .month) {
            guard let next = calendar.date(byAdding: .day, value: offset, to: selection) else { return }
            select(next)
        } else {
            select(max(month, today))
        }
    }

    private func select(_ day: Date) {
        guard calendar.startOfDay(for: day) >= today else { return }
        let time = calendar.dateComponents([.hour, .minute], from: selection)
        guard let hour = time.hour, let minute = time.minute,
            let date = calendar.date(
                bySettingHour: hour, minute: minute, second: 0, of: day,
                matchingPolicy: .nextTimePreservingSmallerComponents),
            calendar.isDate(date, inSameDayAs: day)
        else { return }
        selection = date
        browsedMonth = nil
        hoveredDay = nil
    }
}
