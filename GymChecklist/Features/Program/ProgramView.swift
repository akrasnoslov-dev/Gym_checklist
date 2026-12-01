import Foundation
import SwiftUI

struct ProgramView: View {
    @ObservedObject var viewModel: WorkoutViewModel
    let weightUnit: WeightUnit
    @State private var displayedMonth: LocalDate
    @State private var calendarMode: CalendarMode = .week
    @State private var activeSheet: ProgramSheetRoute?
    @State private var confirmation: ProgramConfirmation?
    @State private var showsMutationError = false
    // GYM-60: Repeat series actions.
    @State private var seriesAction: ProgramSeriesAction?
    @State private var seriesSummary: ProgramSeriesSummary?

    init(viewModel: WorkoutViewModel, weightUnit: WeightUnit) {
        self.viewModel = viewModel
        self.weightUnit = weightUnit
        _displayedMonth = State(initialValue: viewModel.selectedDate)
    }

    var body: some View {
        // GYM-44: only the title stays pinned; the calendar scrolls with the
        // workout so a month view no longer leaves a tiny scroll window.
        VStack(spacing: 0) {
            programHeader
                .padding(.horizontal, GymTheme.spacing16)
                .padding(.top, GymTheme.spacing12)
                .background(GymTheme.surfaceBase)

            selectedDateSections
        }
        .gymPageBackground()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("programScreen")
        .onAppear {
            displayedMonth = viewModel.selectedDate
        }
        .onChange(of: viewModel.selectedDate) { _, selectedDate in
            displayedMonth = selectedDate
        }
        .alert(
            confirmationTitle,
            isPresented: confirmationBinding,
            presenting: confirmation
        ) {
            confirmationActions($0)
        } message: { Text(confirmationMessage($0)) }
        .sheet(item: $activeSheet) { route in
            sheetContent(route)
        }
        .alert("Workout could not be updated", isPresented: $showsMutationError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Try again.")
        }
        .confirmationDialog(
            seriesAction?.title ?? "",
            isPresented: seriesActionBinding,
            titleVisibility: .visible,
            presenting: seriesAction
        ) { action in
            seriesActionButtons(action)
        } message: { action in
            Text(action.message)
        }
        .alert(
            seriesSummary?.title ?? "",
            isPresented: seriesSummaryBinding,
            presenting: seriesSummary
        ) { _ in
            Button("OK", role: .cancel) { seriesSummary = nil }
        } message: { summary in
            Text(summary.message)
        }
    }

    private var programHeader: some View {
        HStack(alignment: .center, spacing: GymTheme.spacing12) {
            Text("Program")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(GymTheme.textPrimary)
            Spacer(minLength: 0)
            if let workout = calendarState.selectedWorkout {
                Menu {
                    Button {
                        activeSheet = .copy(CopyWorkoutRoute(destinationDate: workout.localDate))
                    } label: {
                        Label("Copy workout", systemImage: "doc.on.doc")
                    }
                    .accessibilityIdentifier("programCopyWorkout")

                    if !isHistorical {
                        Button {
                            activeSheet = .repeatWorkout(RepeatWorkoutRoute(sourceDate: workout.localDate))
                        } label: {
                            Label(
                                WorkoutViewModel.hasPlannedSets(workout) ? "Repeat workout" : "Repeat workout (add a set first)",
                                systemImage: "arrow.triangle.2.circlepath"
                            )
                        }
                        // GYM-28: an empty workout cannot be repeated.
                        .disabled(!WorkoutViewModel.hasPlannedSets(workout))
                        .accessibilityIdentifier("programRepeatWorkout")
                    }

                    // GYM-60: series actions for a workout made by Repeat.
                    if !isHistorical, viewModel.seriesInfo(on: workout.localDate) != nil {
                        Button {
                            seriesAction = .applyPlan(workout.localDate)
                        } label: {
                            Label("Apply plan to later workouts", systemImage: "square.on.square")
                        }
                        .disabled(!WorkoutViewModel.hasPlannedSets(workout))
                        .accessibilityIdentifier("programSeriesApplyPlan")

                        Button {
                            seriesAction = .move(workout.localDate)
                        } label: {
                            Label("Move series to another day", systemImage: "calendar.badge.clock")
                        }
                        .accessibilityIdentifier("programSeriesMove")
                    }

                    // GYM-48: moved here from each exercise's menu.
                    if !isHistorical && workout.exercises.count > 1 {
                        Button("Reorder exercises", systemImage: "arrow.up.arrow.down") {
                            activeSheet = .reorderExercises
                        }
                        .accessibilityIdentifier("programReorderExercises")
                    }

                    Divider()
                    Button("Delete workout", systemImage: "trash", role: .destructive) {
                        // GYM-60: a series workout asks how far to delete.
                        if viewModel.seriesInfo(on: workout.localDate) != nil {
                            seriesAction = .delete(workout.localDate)
                        } else {
                            confirmation = .workout(workout.localDate)
                        }
                    }
                    .accessibilityIdentifier("programDeleteWorkout")
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .frame(width: GymTheme.touchMin, height: GymTheme.touchMin)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Workout actions")
                .accessibilityIdentifier("programWorkoutActions")
            }
        }
        .frame(minHeight: GymTheme.touchMin)
    }

    @ViewBuilder
    private func sheetContent(_ route: ProgramSheetRoute) -> some View {
        switch route {
        case let .exercisePicker(route):
            ExercisePickerView(
                search: viewModel.searchExercises,
                createCustom: viewModel.createCustomExercise,
                renameCustom: { try viewModel.renameCustomExercise($0, to: $1) },
                deleteCustom: viewModel.deleteCustomExercise,
                onSelect: { exercise in
                    try viewModel.addExercise(exercise, to: route.workoutDate)
                }
            )
            .gymFullSheet()
        case let .setEditor(route):
            ProgramSetEditorSheet(
                set: route.set,
                exerciseName: viewModel.exerciseName(for: route.exercise),
                weightUnit: weightUnit,
                onSave: { type, reps, weight, timeSeconds in
                    guard let set = route.set else { return }
                    try viewModel.editSet(
                        set.id,
                        in: route.exercise.id,
                        on: route.workoutDate,
                        reps: reps,
                        weight: weight,
                        timeSeconds: timeSeconds,
                        type: type,
                        appliesTypeToExercise: type != set.type
                    )
                }
            )
            // GYM-44: the editor opens straight at full height; the compact
            // detent jumped to full height as soon as the keyboard appeared.
            .gymFullSheet()
        case let .historicalActual(route):
            HistoricalActualEditorSheet(
                route: route,
                weightUnit: weightUnit,
                onSave: { reps, weight, timeSeconds in
                    try viewModel.editHistoricalActual(
                        route.workoutSet.id,
                        in: route.exercise.id,
                        on: route.workoutDate,
                        reps: reps,
                        weight: weight,
                        timeSeconds: timeSeconds
                    )
                }
            )
            .gymFullSheet()
        case let .copy(route):
            CopyWorkoutSheet(
                destinationDate: route.destinationDate,
                currentDate: viewModel.currentDate,
                calendar: calendarState.calendar,
                availableWorkouts: viewModel.copySourceWorkouts,
                destinationState: viewModel.copyDestinationState(on:),
                onCopy: { sourceDate, destinationDate, strategy in
                    try viewModel.copyWorkout(from: sourceDate, to: destinationDate, strategy: strategy)
                }
            )
            .gymFullSheet()
            .interactiveDismissDisabled(true)
        case let .repeatWorkout(route):
            RepeatWorkoutSheet(
                sourceDate: route.sourceDate,
                exerciseCount: calendarState.selectedWorkout?.exercises.count ?? 0,
                setCount: calendarState.selectedWorkout?.exercises.flatMap(\.sets).count ?? 0,
                calendar: calendarState.calendar,
                isDestinationOccupied: { viewModel.hasWorkout(on: $0) },
                onRepeat: { endDate, cadence in
                    try viewModel.repeatWorkout(from: route.sourceDate, through: endDate, cadence: cadence)
                }
            )
            .gymFullSheet()
        case .reorderExercises:
            ExerciseReorderSheet(
                exercises: orderedExercises,
                exerciseName: viewModel.exerciseName(for:),
                onReorder: persistOrder
            )
            .gymFullSheet()
        }
    }

    @ViewBuilder
    private func confirmationActions(_ route: ProgramConfirmation) -> some View {
        Button(route.destructiveActionTitle, role: .destructive) {
            confirmation = nil
            performConfirmedDeletion(route)
        }
        .accessibilityIdentifier(route.accessibilityIdentifier)
        Button("Cancel", role: .cancel) { confirmation = nil }
    }

    @ViewBuilder
    private func seriesActionButtons(_ action: ProgramSeriesAction) -> some View {
        switch action {
        case let .delete(date):
            Button("Delete This Workout Only", role: .destructive) {
                seriesAction = nil
                performConfirmedDeletion(.workout(date))
            }
            .accessibilityIdentifier("programSeriesDeleteOne")
            Button("Delete This and Later Workouts", role: .destructive) {
                runSeriesAction { try viewModel.deleteSeriesWorkouts(from: date) }
            }
            .accessibilityIdentifier("programSeriesDeleteFuture")
        case let .applyPlan(date):
            Button("Apply to Later Workouts") {
                runSeriesAction { try viewModel.applyPlanToSeries(from: date) }
            }
            .accessibilityIdentifier("programSeriesApplyPlanConfirm")
        case let .move(date):
            ForEach(seriesMoveTargets(from: date), id: \.offset) { target in
                Button("Move to \(target.weekday)") {
                    runSeriesAction { try viewModel.moveSeries(from: date, byDays: target.offset) }
                }
                .accessibilityIdentifier("programSeriesMove-\(target.weekday)")
            }
        }
        Button("Cancel", role: .cancel) { seriesAction = nil }
    }

    private func runSeriesAction(_ perform: () throws -> WorkoutSeriesChangeResult) {
        guard let action = seriesAction else { return }
        seriesAction = nil
        do {
            let result = try perform()
            seriesSummary = ProgramSeriesSummary(action: action, result: result)
        } catch {
            showsMutationError = true
        }
    }

    /// The other six days of the selected workout's week, as day offsets.
    private func seriesMoveTargets(from date: LocalDate) -> [(weekday: String, offset: Int)] {
        let calendar = calendarState.calendar
        let locale = Locale(identifier: "en")
        guard let value = date.date(in: calendar) else { return [] }
        let weekday = calendar.component(.weekday, from: value)
        let position = (weekday - calendar.firstWeekday + 7) % 7
        return (0..<7).compactMap { index in
            let offset = index - position
            guard offset != 0,
                  let target = calendar.date(byAdding: .day, value: offset, to: value)
            else { return nil }
            return (target.formatted(.dateTime.weekday(.wide).locale(locale)), offset)
        }
    }

    private var seriesActionBinding: Binding<Bool> {
        Binding(
            get: { seriesAction != nil },
            set: { if !$0 { seriesAction = nil } }
        )
    }

    private var seriesSummaryBinding: Binding<Bool> {
        Binding(
            get: { seriesSummary != nil },
            set: { if !$0 { seriesSummary = nil } }
        )
    }

    private var confirmationBinding: Binding<Bool> {
        Binding(
            get: { confirmation != nil },
            set: { if !$0 { confirmation = nil } }
        )
    }

    private var confirmationTitle: String {
        confirmation?.title ?? "Confirm deletion"
    }

    private func confirmationMessage(_ route: ProgramConfirmation) -> String {
        route.message
    }

    private func performConfirmedDeletion(_ route: ProgramConfirmation) {
        do {
            switch route {
            case let .workout(date):
                try viewModel.deleteWorkout(on: date)
            case let .exercise(deletion):
                try viewModel.deleteExercise(deletion.id, from: deletion.workoutDate)
            case let .set(deletion):
                try viewModel.deleteSet(deletion.setID, from: deletion.exerciseID, on: deletion.workoutDate)
            }
        } catch {
            showsMutationError = true
        }
    }

    private var calendarHeader: some View {
        Group {
            if calendarMode == .week { weekHeader } else { monthHeader }
        }
    }

    private var programLegend: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: GymTheme.spacing12) {
                legendItem("Planned", symbol: "circle", color: GymTheme.statusPlanned)
                legendItem("Partial", symbol: "circle.lefthalf.filled", color: GymTheme.statusPartial)
                legendItem("Completed", symbol: "checkmark.circle.fill", color: GymTheme.statusCompleted)
                legendItem("Incomplete", symbol: "exclamationmark.circle", color: GymTheme.statusIncomplete)
            }
            .font(.caption2)
            // GYM-47: the scroll view clipped the first icon at its edges,
            // so "Empty" showed only part of its circle.
            .padding(.horizontal, GymTheme.spacing4)
            .padding(.vertical, 2)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Workout status legend")
    }

    private func legendItem(_ title: String, symbol: String, color: Color) -> some View {
        HStack(spacing: GymTheme.spacing4) {
            Image(systemName: symbol)
                .foregroundStyle(color)
            Text(title)
                .foregroundStyle(GymTheme.textSecondary)
        }
        .fixedSize()
    }

    private var weekHeader: some View {
        HStack {
            Button {
                moveWeek(by: -1)
            } label: {
                Image(systemName: "chevron.left")
                    .frame(width: GymTheme.touchMin, height: GymTheme.touchMin)
            }
            // GYM-44: borderless, so each chevron gets its own tap inside a List row.
            .buttonStyle(.borderless)
            .accessibilityLabel("Previous week")
            .accessibilityIdentifier("programPreviousWeek")

            Spacer()
            Text(weekRangeLabel)
                .font(.headline)
                .accessibilityIdentifier("programWeekHeader")
            Spacer()

            Button {
                moveWeek(by: 1)
            } label: {
                Image(systemName: "chevron.right")
                    .frame(width: GymTheme.touchMin, height: GymTheme.touchMin)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Next week")
            .accessibilityIdentifier("programNextWeek")
        }
    }

    private var dateSelector: some View {
        Group {
            if calendarMode == .week {
                HStack(spacing: GymTheme.spacing2) {
                    ForEach(calendarState.weekDates, id: \.self) { date in
                        dateButton(date)
                    }
                }
            } else {
                monthGrid
            }
        }
    }

    private var monthHeader: some View {
        HStack {
            Button { moveMonth(by: -1) } label: { Image(systemName: "chevron.left").frame(width: GymTheme.touchMin, height: GymTheme.touchMin) }
                .buttonStyle(.borderless)
                .accessibilityLabel("Previous month")
                .accessibilityIdentifier("programPreviousMonth")
            Spacer()
            Text(monthRangeLabel).font(.headline).accessibilityIdentifier("programMonthHeader")
            Spacer()
            Button { moveMonth(by: 1) } label: { Image(systemName: "chevron.right").frame(width: GymTheme.touchMin, height: GymTheme.touchMin) }
                .buttonStyle(.borderless)
                .accessibilityLabel("Next month")
                .accessibilityIdentifier("programNextMonth")
        }
    }

    private var monthGrid: some View {
        let dates = calendarState.monthDates(containing: displayedMonth)
        return VStack(spacing: GymTheme.spacing6) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: GymTheme.calendarCellMin)), count: 7), spacing: GymTheme.spacing6) {
                ForEach(["M", "T", "W", "T", "F", "S", "S"].indices, id: \.self) { index in
                    Text(["M", "T", "W", "T", "F", "S", "S"][index])
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(GymTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("programMonthWeekday-\(index)")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Weekdays Monday through Sunday")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: GymTheme.calendarCellMin)), count: 7), spacing: GymTheme.spacing6) {
                ForEach(dates, id: \.self) { date in monthDateButton(date) }
            }
        }
        .padding(.horizontal, GymTheme.spacing4)
        .accessibilityIdentifier("programMonthGrid")
    }

    private func monthDateButton(_ date: LocalDate) -> some View {
        let state = calendarState.dayState(for: date)
        let isSelected = date == viewModel.selectedDate
        let isCurrentMonth = date.month == displayedMonth.month && date.year == displayedMonth.year
        let isToday = date == calendarState.currentDate
        return Button { viewModel.select(date) } label: {
            VStack(spacing: GymTheme.spacing2) {
                Text("\(date.day)").font(.subheadline.weight(isSelected ? .bold : .regular))
                Image(systemName: state.systemImage ?? "circle")
                    .font(.caption2)
                    .foregroundStyle(dayStateColor(state))
                    // GYM-54: no workout, no marker (as in the Copy picker), so Empty never
                    // differs from Planned by color alone.
                    .opacity(state == .empty ? 0 : 1)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: GymTheme.touchMin)
            .foregroundStyle(isCurrentMonth ? GymTheme.textPrimary : GymTheme.textSecondary)
            .background(isSelected ? GymTheme.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: GymTheme.radiusBadge, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: GymTheme.radiusBadge, style: .continuous)
                    .stroke(isSelected ? GymTheme.accentForeground : (isToday ? GymTheme.todayOutline : .clear), lineWidth: isSelected ? GymTheme.selectionStroke : GymTheme.hairline)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fullDateLabel(for: date))
        .accessibilityValue("\(state.label)\(isSelected ? ", selected" : "")\(isToday ? ", today" : "")\(isCurrentMonth ? "" : ", outside current month")")
        .accessibilityIdentifier("programMonthDate-\(date.description)")
    }

    private func dateButton(_ date: LocalDate) -> some View {
        let state = calendarState.dayState(for: date)
        let isSelected = date == calendarState.selectedDate

        return Button {
            viewModel.select(date)
        } label: {
            VStack(spacing: GymTheme.spacing4) {
                Text(shortWeekday(for: date))
                    .font(.caption)
                Text("\(date.day)")
                    .font(.headline)
                Image(systemName: state.systemImage ?? "circle")
                .frame(width: GymTheme.statusMarker, height: GymTheme.statusMarker)
                .font(.caption)
                .foregroundStyle(dayStateColor(state))
                // GYM-54: no workout, no marker (as in the Copy picker), so Empty never
                // differs from Planned by color alone.
                .opacity(state == .empty ? 0 : 1)
            }
            .frame(maxWidth: .infinity, minHeight: GymTheme.weekDayHeight)
            .padding(.vertical, GymTheme.spacing4)
            .background(isSelected ? GymTheme.accentSoft : Color.clear)
            .overlay {
                RoundedRectangle(cornerRadius: GymTheme.radiusControl, style: .continuous)
                    .stroke(isSelected ? GymTheme.accentForeground : Color.clear, lineWidth: GymTheme.selectionStroke)
            }
            .clipShape(RoundedRectangle(cornerRadius: GymTheme.radiusControl, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fullDateLabel(for: date))
        .accessibilityValue(state.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("programDate-\(date.description)")
    }

    private var dayHeader: some View {
        HStack(alignment: .center, spacing: GymTheme.spacing12) {
            VStack(alignment: .leading, spacing: GymTheme.spacing2) {
                Text(dayTitle(for: calendarState.selectedDate))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(GymTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .accessibilityLabel(fullDateLabel(for: calendarState.selectedDate))
                    .accessibilityIdentifier("programSelectedDate")
                if !isHistorical && calendarState.selectedWorkout != nil {
                    Label("Saved on device", systemImage: "checkmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(GymTheme.textSecondary)
                        .labelStyle(.titleAndIcon)
                        .accessibilityIdentifier("programSavedStatus")
                }
                // GYM-60: a workout made by Repeat says so.
                if let series = viewModel.seriesInfo(on: calendarState.selectedDate) {
                    Label(
                        "Repeat series · \(series.upcomingCount) upcoming",
                        systemImage: "repeat"
                    )
                    .font(.caption2)
                    .foregroundStyle(GymTheme.textSecondary)
                    .labelStyle(.titleAndIcon)
                    .accessibilityIdentifier("programSeriesLabel")
                }
            }
            Spacer(minLength: 0)
            if case let .workout(status) = calendarState.selectedDayState {
                // GYM-47: a List row turned the Label into a tall icon-only
                // capsule. An explicit icon + word keeps a one-line badge.
                let color = dayStateColor(.workout(status))
                HStack(spacing: GymTheme.spacing4) {
                    Image(systemName: ProgramDayState.workout(status).systemImage ?? "circle")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                    Text(statusLabel(status))
                        .lineLimit(1)
                        .accessibilityIdentifier("programWorkoutState")
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(color)
                .padding(.horizontal, GymTheme.spacing8)
                .frame(height: GymTheme.statusChipHeight)
                .background(color.opacity(GymTheme.statusChipFillOpacity), in: Capsule())
                .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dayTitle(for date: LocalDate) -> String {
        guard let value = date.date(in: calendarState.calendar) else { return date.description }
        let locale = Locale(identifier: "en")
        if date == calendarState.currentDate {
            return "Today, " + value.formatted(.dateTime.month(.abbreviated).day().locale(locale))
        }
        return value.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().locale(locale))
    }

    @ViewBuilder
    private var selectedDateSections: some View {
        List {
            // GYM-44: the calendar is the first part of the scrolling page.
            Section {
                VStack(spacing: GymTheme.spacing12) {
                    Picker("Program view", selection: $calendarMode) {
                        ForEach(CalendarMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("programViewMode")
                    calendarHeader
                    dateSelector
                    programLegend
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: GymTheme.spacing8, leading: 0, bottom: GymTheme.spacing4, trailing: 0))
            }

            // GYM-44: the day header reads as a title with a status badge,
            // not as a line of equal-weight words.
            Section {
                dayHeader
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: GymTheme.spacing8, leading: GymTheme.spacing4, bottom: 0, trailing: GymTheme.spacing4))
            }

        if viewModel.workoutLoadState == .loading {
            Section {
                ProgressView("Loading workout")
                    .accessibilityIdentifier("programLoadingState")
            }
        } else if viewModel.workoutLoadState == .unavailable(hasUsableSnapshot: false) {
            Section {
                Text("Workout unavailable right now.")
                    .font(.headline)
                Text("Check your connection. The app will retry automatically.")
                    .foregroundStyle(GymTheme.textSecondary)
                    .accessibilityIdentifier("programUnavailableState")
            }
        } else {
            if viewModel.workoutLoadState == .unavailable(hasUsableSnapshot: true) {
                Section {
                    Label("Saved workout data is available. Changes will sync when possible.", systemImage: "icloud.slash")
                        .font(.footnote)
                        .foregroundStyle(GymTheme.textSecondary)
                        .accessibilityIdentifier("programSyncUnavailableMessage")
                }
            }

            switch calendarState.selectedDayState {
            case .empty:
                Section {
                    // GYM-54: the same state treatment as Today.
                    GymStateMessage(
                        systemImage: isHistorical ? "clock.arrow.circlepath" : "list.clipboard",
                        title: isHistorical ? "No recorded workout." : "No workout planned yet.",
                        message: isHistorical ? "There is no workout history for this date." : "Create your first workout to get started.",
                        titleIdentifier: "programEmptyState",
                        actionTitle: isHistorical ? nil : "Create workout",
                        actionIdentifier: "programCreateWorkout",
                        action: isHistorical ? nil : { viewModel.createSelectedWorkout() }
                    )
                    .padding(.vertical, GymTheme.spacing24)
                }
            case .workout:
                Group {
                    if orderedExercises.isEmpty {
                        Section {
                            Text("No exercises added yet.")
                                .foregroundStyle(GymTheme.textSecondary)
                                .accessibilityIdentifier("programEmptyWorkout")
                        }
                    }
                    if isHistorical {
                        ForEach(orderedExercises) { exercise in
                            historyExerciseRow(exercise)
                        }
                    } else {
                        ForEach(orderedExercises) { exercise in
                            exerciseRow(
                                exercise,
                                index: orderedExercises.firstIndex(where: { $0.id == exercise.id }) ?? 0
                            )
                        }

                        Section {
                            Button {
                                activeSheet = .exercisePicker(ExercisePickerRoute(workoutDate: calendarState.selectedDate))
                            } label: {
                                Label("Add exercise", systemImage: "plus")
                            }
                            .buttonStyle(GymPrimaryButtonStyle())
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                            .accessibilityIdentifier("programAddExercise")
                        }
                    }
                }
            }
        }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(GymTheme.spacing12)
        .scrollContentBackground(.hidden)
        .background(GymTheme.surfaceBase)
        // GYM-27: keep the last button clear of the tab bar.
        .contentMargins(.bottom, GymTheme.tabBarClearance, for: .scrollContent)
    }

    private func historyExerciseRow(_ exercise: WorkoutExercise) -> some View {
        let name = viewModel.exerciseName(for: exercise)
        let sets = viewModel.orderedSets(for: exercise.id, on: calendarState.selectedDate)
        return VStack(alignment: .leading, spacing: GymTheme.spacing8) {
            HStack {
                Text(name)
                Spacer()
                if exercise.isSkipped {
                    Text("Skipped")
                        .font(.caption)
                        .foregroundStyle(GymTheme.textSecondary)
                        .accessibilityIdentifier("programHistoryExerciseSkipped-\(exercise.id.rawValue.uuidString)")
                }
            }
            ForEach(Array(sets.enumerated()), id: \.element.id) { setIndex, set in
                historySetRow(
                    set,
                    setIndex: setIndex,
                    exercise: exercise,
                    exerciseName: name
                )
                .id("\(set.id.rawValue.uuidString)-\(set.displayedReps)-\(set.displayedWeight)-\(set.displayedTimeSeconds)-\(set.isCompleted)")
            }
        }
        .accessibilityElement(children: .contain)
        .gymCard()
        .accessibilityIdentifier("programHistoryExercise-\(exercise.id.rawValue.uuidString)")
    }

    @ViewBuilder
    private func historySetRow(
        _ set: WorkoutSet,
        setIndex: Int,
        exercise: WorkoutExercise,
        exerciseName: String
    ) -> some View {
        let value = SetDisplayFormatter(unit: weightUnit).string(
            reps: set.displayedReps,
            weightInKilograms: set.displayedWeight,
            timeSeconds: set.displayedTimeSeconds,
            type: set.displayedType
        )
        let state = exercise.isSkipped
            ? (set.isCompleted ? "Skipped · Completed" : "Skipped")
            : (set.isCompleted ? "Completed" : "Incomplete")
        let valueKind = set.isCompleted ? "Actual" : "Planned"
        let row = HStack(spacing: GymTheme.spacing8) {
            Image(systemName: set.isCompleted ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(set.isCompleted ? GymTheme.accentForeground : GymTheme.textSecondary)
            VStack(alignment: .leading, spacing: GymTheme.spacing2) {
                Text("Set \(setIndex + 1)")
                Text("\(state) · \(valueKind): \(value)")
                    .font(.subheadline)
                    .foregroundStyle(GymTheme.textSecondary)
            }
            Spacer()
        }
        .frame(minHeight: GymTheme.touchMin)
        // Plain buttons hit-test only drawn content; make the whole row tappable.
        .contentShape(Rectangle())

        if set.isCompleted {
            Button {
                activeSheet = .historicalActual(HistoricalActualEditorRoute(
                    workoutDate: calendarState.selectedDate,
                    exercise: exercise,
                    workoutSet: set
                ))
            } label: {
                row
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Set \(setIndex + 1) for \(exerciseName)")
            .accessibilityValue("\(state), \(valueKind.lowercased()) \(value)")
            .accessibilityHint("Edit actual results")
            .accessibilityIdentifier("programHistorySet-\(set.id.rawValue.uuidString)")
        } else {
            row
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Set \(setIndex + 1) for \(exerciseName)")
                .accessibilityValue("\(state), \(valueKind.lowercased()) \(value)")
                .accessibilityIdentifier("programHistorySet-\(set.id.rawValue.uuidString)")
        }
    }

    private func exerciseRow(_ exercise: WorkoutExercise, index: Int) -> some View {
        let name = viewModel.exerciseName(for: exercise)
        let sets = viewModel.orderedSets(for: exercise.id, on: calendarState.selectedDate)

        return Section {
            ForEach(Array(sets.enumerated()), id: \.element.id) { setIndex, set in
                setRow(set, setIndex: setIndex, exercise: exercise, exerciseName: name, sets: sets)
            }
            // GYM-45: native List reordering (touch and hold, then drag). The
            // custom handle gesture read row frames from inside the List and
            // jumped sets to the top or ignored the drag.
            .onMove { source, destination in
                persistSetOrder(
                    ProgramSetOrder.moved(sets.map(\.id), fromOffsets: source, toOffset: destination),
                    in: exercise.id
                )
            }

            Button {
                addSet(to: exercise.id)
            } label: {
                Label("Add set", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(GymTheme.accentForeground)
                    .frame(maxWidth: .infinity, minHeight: GymTheme.touchMin, alignment: .leading)
                    .padding(.horizontal, GymTheme.spacing12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            .accessibilityLabel("Add set to \(name)")
            .accessibilityIdentifier("programAddSet-\(exercise.id.rawValue.uuidString)")
        } header: {
            // GYM-44: name, type badge and a round actions button instead of
            // three plain labels in a row.
            HStack(spacing: GymTheme.spacing8) {
                Text(name)
                    .font(.headline)
                    .foregroundStyle(GymTheme.textPrimary)
                    .lineLimit(2)
                    .textCase(nil)
                    // GYM-34: the same exercise can appear twice, so IDs use the row ID.
                    .accessibilityIdentifier("programExercise-\(exercise.id.rawValue.uuidString)")
                // GYM-47: the set type is an icon; the text stays for VoiceOver.
                Image(systemName: exerciseSetType(exercise).systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(GymTheme.accentForeground)
                    .frame(width: GymTheme.iconBadgeSize, height: GymTheme.iconBadgeSize)
                    .background(GymTheme.accentSoft, in: Circle())
                    .accessibilityLabel("Set type: \(exerciseSetType(exercise).title)")
                    .accessibilityIdentifier("programExerciseType-\(exercise.id.rawValue.uuidString)")
                Spacer(minLength: 0)
                // GYM-48: the set type is changed in the set editor (it applies
                // to every set of the exercise) and exercises are reordered from
                // the workout menu, so this menu only deletes the exercise.
                Menu {
                    Button("Delete exercise", systemImage: "trash", role: .destructive) {
                        confirmation = .exercise(PendingExerciseDeletion(
                            workoutDate: calendarState.selectedDate,
                            id: exercise.id,
                            name: name
                        ))
                    }
                    .accessibilityIdentifier("programExerciseDelete-\(exercise.id.rawValue.uuidString)")
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(GymTheme.textPrimary)
                        .frame(width: GymTheme.iconButtonSize, height: GymTheme.iconButtonSize)
                        .background(GymTheme.surfaceElevated, in: Circle())
                        .frame(width: GymTheme.touchMin, height: GymTheme.touchMin)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Actions for \(name), exercise \(index + 1) of \(orderedExercises.count)")
                .accessibilityIdentifier("programExerciseActions-\(exercise.id.rawValue.uuidString)")
            }
            // GYM-47: the name starts at the same edge as the set tiles.
            .listRowInsets(EdgeInsets(top: GymTheme.spacing8, leading: 0, bottom: GymTheme.spacing4, trailing: 0))
            .accessibilityIdentifier("programExerciseRow-\(exercise.id.rawValue.uuidString)")
        }
    }

    /// GYM-44: each set is its own rounded tile with a small gap, so a swipe
    /// moves a rounded tile instead of cutting a square row out of a card, and
    /// more sets fit on screen.
    private func setRow(
        _ set: WorkoutSet,
        setIndex: Int,
        exercise: WorkoutExercise,
        exerciseName name: String,
        sets: [WorkoutSet]
    ) -> some View {
        let value = SetDisplayFormatter(unit: weightUnit).string(
            reps: set.displayedReps,
            weightInKilograms: set.displayedWeight,
            timeSeconds: set.displayedTimeSeconds,
            type: set.displayedType
        )
        return HStack(spacing: GymTheme.spacing8) {
            Button {
                activeSheet = .setEditor(SetEditorRoute(
                    workoutDate: calendarState.selectedDate,
                    exercise: exercise,
                    set: set
                ))
            } label: {
                HStack(spacing: GymTheme.spacing12) {
                    Text("\(setIndex + 1)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(GymTheme.textSecondary)
                        .frame(width: GymTheme.indexBadgeSize, height: GymTheme.indexBadgeSize)
                        .background(GymTheme.surfaceElevated, in: Circle())
                    Text(value)
                        .font(.body.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(GymTheme.textPrimary)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: GymTheme.touchMin)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit set \(setIndex + 1) for \(name)")
            .accessibilityValue(value)
            .accessibilityIdentifier("programSet-\(exercise.id.rawValue.uuidString)-\(set.id.rawValue.uuidString)")

            // A visual cue only: touch and hold anywhere on the tile to drag.
            Image(systemName: "line.3.horizontal")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(GymTheme.textSecondary)
                .frame(width: GymTheme.iconButtonSize, height: GymTheme.touchMin)
                .contentShape(Rectangle())
                .accessibilityLabel("Reorder set \(setIndex + 1)")
                .accessibilityHint("Touch and hold the set, then drag up or down. Or use the Move up and Move down actions.")
                .accessibilityIdentifier("programSetDragHandle-\(set.id.rawValue.uuidString)")
                .accessibilityAction(named: "Move up") {
                    moveSet(set.id, by: -1, in: exercise.id, sets: sets)
                }
                .accessibilityAction(named: "Move down") {
                    moveSet(set.id, by: 1, in: exercise.id, sets: sets)
                }
        }
        .padding(.leading, GymTheme.spacing12)
        .padding(.trailing, GymTheme.spacing4)
        .background(
            GymTheme.surfaceGrouped,
            in: RoundedRectangle(cornerRadius: GymTheme.radiusControl, style: .continuous)
        )
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 3, leading: 0, bottom: 3, trailing: 0))
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash", role: .destructive) {
                confirmation = .set(PendingSetDeletion(
                    workoutDate: calendarState.selectedDate,
                    exerciseID: exercise.id,
                    setID: set.id,
                    setNumber: setIndex + 1
                ))
            }
            .accessibilityLabel("Delete set \(setIndex + 1)")
            // GYM-26: the app-wide green tint must not recolor Delete.
            .tint(GymTheme.swipeDestructive)
        }
    }

    private var weekRangeLabel: String {
        guard let first = calendarState.weekDates.first, let last = calendarState.weekDates.last else { return "Week" }
        return "\(shortDateLabel(for: first)) - \(shortDateLabel(for: last))"
    }

    private var monthRangeLabel: String {
        guard let date = displayedMonth.date(in: calendarState.calendar) else { return "Month" }
        return date.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "en")))
    }

    private func shortWeekday(for date: LocalDate) -> String {
        guard let value = date.date(in: calendarState.calendar) else { return "" }
        return value.formatted(.dateTime.weekday(.narrow).locale(Locale(identifier: "en")))
    }

    private func shortDateLabel(for date: LocalDate) -> String {
        guard let value = date.date(in: calendarState.calendar) else { return date.description }
        return value.formatted(.dateTime.month(.abbreviated).day().locale(Locale(identifier: "en")))
    }

    private func fullDateLabel(for date: LocalDate) -> String {
        guard let value = date.date(in: calendarState.calendar) else { return date.description }
        return value.formatted(.dateTime.weekday(.wide).month(.wide).day().year().locale(Locale(identifier: "en")))
    }

    private func statusLabel(_ status: WorkoutStatus) -> String {
        ProgramDayState.workout(status).label
    }

    private var calendarState: ProgramCalendarState {
        ProgramCalendarState(
            selectedDate: viewModel.selectedDate,
            currentDate: viewModel.currentDate,
            calendar: viewModel.calendar,
            workouts: viewModel.workouts
        )
    }
    private var orderedExercises: [WorkoutExercise] {
        viewModel.orderedExercises(on: calendarState.selectedDate)
    }

    private var isHistorical: Bool { calendarState.selectedDate < viewModel.currentDate }

    private func dayStateColor(_ state: ProgramDayState) -> Color {
        state.statusColor
    }

    private func moveWeek(by offset: Int) {
        viewModel.moveWeek(by: offset)
    }

    private func moveMonth(by offset: Int) {
        guard let date = displayedMonth.adding(months: offset, calendar: viewModel.calendar) else { return }
        displayedMonth = date
    }

    private func persistOrder(_ ids: [WorkoutExerciseID]) {
        do {
            try viewModel.reorderExercises(ids, on: calendarState.selectedDate)
        } catch {
            showsMutationError = true
        }
    }

    private func persistSetOrder(_ ids: [WorkoutSetID], in exerciseID: WorkoutExerciseID) {
        do {
            try viewModel.reorderSets(ids, in: exerciseID, on: calendarState.selectedDate)
        } catch {
            showsMutationError = true
        }
    }

    private func addSet(to exerciseID: WorkoutExerciseID) {
        do {
            try viewModel.addSet(to: exerciseID, on: calendarState.selectedDate)
        } catch {
            showsMutationError = true
        }
    }

    private func exerciseSetType(_ exercise: WorkoutExercise) -> WorkoutSetType {
        let sets = viewModel.orderedSets(for: exercise.id, on: calendarState.selectedDate)
        let configured = sets.first {
            $0.reps > 0 || $0.weight > 0 || $0.timeSeconds > 0
        }
        return configured?.type ?? sets.first?.type ?? WorkoutSetType.defaultForNewSet
    }

    /// VoiceOver cannot drag, so the handle offers Move up / Move down (GYM-30).
    private func moveSet(_ setID: WorkoutSetID, by offset: Int, in exerciseID: WorkoutExerciseID, sets: [WorkoutSet]) {
        var order = sets.map(\.id)
        guard let index = order.firstIndex(of: setID), order.indices.contains(index + offset) else { return }
        order.swapAt(index, index + offset)
        persistSetOrder(order, in: exerciseID)
    }
}

/// GYM-45: maps a native List move (offsets) onto the persisted set order.
enum ProgramSetOrder {
    static func moved(_ ids: [WorkoutSetID], fromOffsets source: IndexSet, toOffset destination: Int) -> [WorkoutSetID] {
        var order = ids
        order.move(fromOffsets: source, toOffset: destination)
        return order
    }
}

private struct ExerciseReorderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var exercises: [WorkoutExercise]
    private let initialOrder: [WorkoutExerciseID]
    let exerciseName: (WorkoutExercise) -> String
    let onReorder: ([WorkoutExerciseID]) -> Void

    init(
        exercises: [WorkoutExercise],
        exerciseName: @escaping (WorkoutExercise) -> String,
        onReorder: @escaping ([WorkoutExerciseID]) -> Void
    ) {
        _exercises = State(initialValue: exercises)
        initialOrder = exercises.map(\.id)
        self.exerciseName = exerciseName
        self.onReorder = onReorder
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(exercises) { exercise in
                    Text(exerciseName(exercise))
                        .accessibilityLabel("Reorder \(exerciseName(exercise))")
                        .accessibilityIdentifier("programReorderExercise-\(exercise.id.rawValue.uuidString)")
                }
                .onMove { source, destination in
                    exercises.move(fromOffsets: source, toOffset: destination)
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reorder exercises")
            // GYM-30: the order is saved once on Done, and Cancel discards it.
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: dismiss.callAsFunction)
                        .accessibilityIdentifier("programReorderCancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if exercises.map(\.id) != initialOrder { onReorder(exercises.map(\.id)) }
                        dismiss()
                    }
                }
            }
            .interactiveDismissDisabled(exercises.map(\.id) != initialOrder)
        }
    }
}

private enum CalendarMode: CaseIterable, Hashable {
    case week, month

    var title: String {
        switch self {
        case .week: "Week"
        case .month: "Month"
        }
    }
}

private struct ExercisePickerRoute: Identifiable {
    let workoutDate: LocalDate
    var id: LocalDate { workoutDate }
}

private struct HistoricalActualEditorRoute: Identifiable {
    let workoutDate: LocalDate
    let exercise: WorkoutExercise
    let workoutSet: WorkoutSet

    var id: WorkoutSetID { workoutSet.id }
}

private struct PendingExerciseDeletion {
    let workoutDate: LocalDate
    let id: WorkoutExerciseID
    let name: String
}

private struct PendingSetDeletion {
    let workoutDate: LocalDate
    let exerciseID: WorkoutExerciseID
    let setID: WorkoutSetID
    let setNumber: Int
}

private struct SetEditorRoute: Identifiable {
    let workoutDate: LocalDate
    let exercise: WorkoutExercise
    let set: WorkoutSet?

    var id: String {
        "\(workoutDate.description)-\(exercise.id.rawValue.uuidString)-\(set?.id.rawValue.uuidString ?? "new")"
    }
}

private struct CopyWorkoutRoute: Identifiable {
    let destinationDate: LocalDate

    var id: LocalDate { destinationDate }
}

private struct RepeatWorkoutRoute: Identifiable {
    let sourceDate: LocalDate
    var id: LocalDate { sourceDate }
}

private enum ProgramSheetRoute: Identifiable {
    case exercisePicker(ExercisePickerRoute)
    case setEditor(SetEditorRoute)
    case historicalActual(HistoricalActualEditorRoute)
    case copy(CopyWorkoutRoute)
    case repeatWorkout(RepeatWorkoutRoute)
    case reorderExercises

    var id: String {
        switch self {
        case let .exercisePicker(route): "exercise-picker-\(route.id)"
        case let .setEditor(route): "set-editor-\(route.id)"
        case let .historicalActual(route): "actual-editor-\(route.id.rawValue.uuidString)"
        case let .copy(route): "copy-\(route.id)"
        case let .repeatWorkout(route): "repeat-\(route.id)"
        case .reorderExercises: "reorder-exercises"
        }
    }
}

/// GYM-60: what the series dialog was opened for.
private enum ProgramSeriesAction {
    case delete(LocalDate)
    case applyPlan(LocalDate)
    case move(LocalDate)

    var title: String {
        switch self {
        case .delete: "Delete repeating workout?"
        case .applyPlan: "Apply this plan to later workouts?"
        case .move: "Move this and later workouts?"
        }
    }

    var message: String {
        switch self {
        case .delete:
            "This workout is part of a repeat series. Started and completed workouts are always kept."
        case .applyPlan:
            "Later planned workouts in this series get the same exercises and sets. Started and completed workouts are not changed."
        case .move:
            "Planned workouts in this series move to the chosen day of their week. Days that already have a workout are skipped."
        }
    }
}

/// GYM-60: the result of a series action, shown once it is done.
private struct ProgramSeriesSummary {
    let title: String
    let message: String

    init(action: ProgramSeriesAction, result: WorkoutSeriesChangeResult) {
        let changed = result.changedDates.count
        let kept = result.keptDates.count
        let workouts = { (count: Int) in count == 1 ? "1 workout" : "\(count) workouts" }
        switch action {
        case .delete:
            title = "Deleted \(workouts(changed))"
            message = kept == 0
                ? "The repeat series was removed from this day on."
                : "\(workouts(kept)) already started or completed \(kept == 1 ? "was" : "were") kept."
        case .applyPlan:
            title = "Updated \(workouts(changed))"
            message = kept == 0
                ? "Later workouts in this series now use this plan."
                : "\(workouts(kept)) already started or completed \(kept == 1 ? "was" : "were") not changed."
        case .move:
            title = "Moved \(workouts(changed))"
            message = kept == 0
                ? "The series now repeats on the new day."
                : "\(workouts(kept)) stayed in place: the day was taken, had passed, or the workout had started."
        }
    }
}

private enum ProgramConfirmation {
    case workout(LocalDate)
    case exercise(PendingExerciseDeletion)
    case set(PendingSetDeletion)

    var title: String {
        switch self {
        case .workout: "Delete this workout?"
        case let .exercise(deletion): "Delete \(deletion.name)?"
        case .set: "Delete this set?"
        }
    }

    var message: String {
        switch self {
        case .workout:
            "All exercises, sets, and recorded results for this date will be removed."
        case .exercise:
            "Its configured sets will be removed. You can re-add the exercise later."
        case .set:
            "This set will be removed from the workout."
        }
    }

    var destructiveActionTitle: String {
        switch self {
        case .workout: "Delete workout"
        case .exercise: "Delete"
        case .set: "Delete set"
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .workout: "programConfirmDeleteWorkout"
        case .exercise: "programConfirmDeleteExercise"
        case .set: "programConfirmDeleteSet"
        }
    }
}

/// GYM-45: Copy opens on the workout closest before the destination (usually
/// last week's), not on the latest planned one, which can be months ahead.
enum CopyWorkoutSourceDefault {
    static func date(for destination: LocalDate, among dates: [LocalDate]) -> LocalDate {
        let candidates = dates.filter { $0 != destination }
        if let previous = candidates.filter({ $0 < destination }).max() { return previous }
        return candidates.filter { $0 > destination }.min() ?? destination
    }
}

private struct CopyWorkoutSheet: View {
    private enum DestinationChoice: String, CaseIterable, Identifiable {
        case add = "Add exercises"
        case replace = "Replace exercises"

        var id: Self { self }
        var strategy: WorkoutCopyStrategy {
            self == .add ? .addExercises : .replaceExercises
        }
    }

    let destinationDate: LocalDate
    let currentDate: LocalDate
    let calendar: Calendar
    let availableWorkouts: [Workout]
    let destinationState: (LocalDate) -> WorkoutCopyDestinationState
    let onCopy: (LocalDate, LocalDate, WorkoutCopyStrategy) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedSourceDateValue: Date
    @State private var sourceMonth: LocalDate
    @State private var destination: Date
    @State private var destinationChoice: DestinationChoice = .add
    @State private var showsReplaceConfirmation = false
    @State private var showsCopyError = false

    init(
        destinationDate: LocalDate,
        currentDate: LocalDate,
        calendar: Calendar,
        availableWorkouts: [Workout],
        destinationState: @escaping (LocalDate) -> WorkoutCopyDestinationState,
        onCopy: @escaping (LocalDate, LocalDate, WorkoutCopyStrategy) throws -> Void
    ) {
        self.destinationDate = destinationDate
        self.currentDate = currentDate
        self.calendar = calendar
        self.availableWorkouts = availableWorkouts
        self.destinationState = destinationState
        self.onCopy = onCopy
        let initialSource = CopyWorkoutSourceDefault.date(
            for: destinationDate,
            among: availableWorkouts.map(\.localDate)
        )
        _selectedSourceDateValue = State(initialValue: initialSource.date(in: calendar) ?? Date())
        _sourceMonth = State(initialValue: initialSource)
        _destination = State(initialValue: destinationDate.date(in: calendar) ?? Date())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Button { moveSourceMonth(by: -1) } label: {
                            Image(systemName: "chevron.left").frame(width: GymTheme.touchMin, height: GymTheme.touchMin)
                        }
                        // GYM-45: without a borderless style a Form row with two
                        // buttons sends every tap to the row, so the month never changed.
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Previous source month")
                        .accessibilityIdentifier("copyWorkoutPreviousMonth")
                        Spacer()
                        Text(sourceMonthLabel)
                            .font(.headline)
                        Spacer()
                        Button { moveSourceMonth(by: 1) } label: {
                            Image(systemName: "chevron.right").frame(width: GymTheme.touchMin, height: GymTheme.touchMin)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Next source month")
                        .accessibilityIdentifier("copyWorkoutNextMonth")
                    }

                    sourceCalendar

                    HStack(spacing: GymTheme.spacing12) {
                        Image(systemName: "doc.on.doc")
                            .font(.title3)
                            .frame(width: GymTheme.iconTileSize, height: GymTheme.iconTileSize)
                            .foregroundStyle(GymTheme.accentForeground)
                            .background(GymTheme.accentSoft, in: RoundedRectangle(cornerRadius: GymTheme.radiusControl, style: .continuous))
                        VStack(alignment: .leading, spacing: GymTheme.spacing2) {
                            Text(fullDateLabel(for: selectedSourceDate))
                                .font(.headline)
                                .accessibilityIdentifier("copyWorkoutSourceDate")
                            Text(sourceSummary)
                                .foregroundStyle(GymTheme.textSecondary)
                                .accessibilityIdentifier("copyWorkoutSummary")
                        }
                    }
                } header: {
                    GymSectionHeader(title: "Source")
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("copyWorkoutSourcePicker")

                if availableSourceWorkouts.isEmpty {
                    if !sourceExists {
                        Text("No other workout is available to copy.")
                            .font(.subheadline)
                            .foregroundStyle(GymTheme.destructive)
                            .accessibilityIdentifier("copyWorkoutSourceMessage")
                    }
                }

                Section {
                    DatePicker("Destination date", selection: $destination, displayedComponents: .date)
                        .datePickerStyle(.compact)
                        .accessibilityIdentifier("copyWorkoutDestination")

                    // GYM-49: no explanatory line for a new or empty
                    // destination; only errors and an existing plan are shown.
                    if let destinationSummary {
                        Text(destinationSummary)
                            .font(.subheadline)
                            .foregroundStyle(destinationMessage == nil ? GymTheme.textSecondary : GymTheme.destructive)
                            .accessibilityIdentifier("copyWorkoutDestinationMessage")
                    }

                    if case .populated = currentDestinationState, destinationMessage == nil {
                        Picker("Existing workout", selection: $destinationChoice) {
                            ForEach(DestinationChoice.allCases) { choice in
                                Text(choice.rawValue).tag(choice)
                            }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("copyWorkoutDestinationChoice")
                    }
                } header: {
                    GymSectionHeader(title: "Destination")
                }

            }
            // GYM-49: the form scrolls only when it does not fit, and the
            // sections sit closer so Destination clears the pinned button.
            .listSectionSpacing(GymTheme.spacing12)
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button {
                    requestCopy()
                } label: {
                    Text(copyActionTitle)
                        .frame(maxWidth: .infinity, minHeight: GymTheme.buttonPrimaryHeight)
                }
                .buttonStyle(GymPrimaryButtonStyle())
                .disabled(destinationMessage != nil)
                .opacity(destinationMessage != nil ? 0.55 : 1)
                .accessibilityIdentifier("copyWorkoutAction")
                .padding(.horizontal, GymTheme.spacing16)
                .padding(.vertical, GymTheme.spacing12)
                .frame(maxWidth: .infinity)
                .background(GymTheme.surfaceBase)
            }
            .gymPageBackground()
            .navigationTitle("Copy workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(GymTheme.accentForeground)
                        .accessibilityIdentifier("copyWorkoutCancel")
                }
            }
            .alert("Workout could not be copied", isPresented: $showsCopyError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Review the source and destination, then try again.")
            }
            .alert("Replace exercises?", isPresented: $showsReplaceConfirmation) {
                Button("Replace exercises", role: .destructive) {
                    performCopy(strategy: .replaceExercises)
                }
                .accessibilityIdentifier("copyWorkoutConfirmReplace")
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Existing exercises and their recorded results on \(fullDateLabel(for: selectedDestinationDate)) will be removed.")
            }
        }
    }

    private var selectedSourceDate: LocalDate {
        LocalDate(date: selectedSourceDateValue, calendar: calendar)
    }

    private var selectedDestinationDate: LocalDate {
        LocalDate(date: destination, calendar: calendar)
    }

    private var availableSourceWorkouts: [Workout] {
        availableWorkouts.filter { $0.localDate != selectedDestinationDate }
    }

    private var sourceExists: Bool {
        availableWorkouts.contains(where: { $0.localDate == selectedSourceDate })
    }

    private var currentDestinationState: WorkoutCopyDestinationState {
        destinationState(selectedDestinationDate)
    }

    private var sourceSummary: String {
        guard let source = availableWorkouts.first(where: { $0.localDate == selectedSourceDate }) else {
            return "No workout on this date"
        }
        let exercises = source.exercises.count
        let sets = source.exercises.flatMap(\.sets).count
        return "\(exercises) \(exercises == 1 ? "exercise" : "exercises") · \(sets) \(sets == 1 ? "set" : "sets")"
    }

    private var destinationMessage: String? {
        if !sourceExists {
            return "Choose a source date that has a workout."
        }
        if selectedDestinationDate == selectedSourceDate {
            return "Choose a different date."
        }
        return nil
    }

    private var destinationSummary: String? {
        if let destinationMessage { return destinationMessage }
        switch currentDestinationState {
        case .missing, .empty:
            return nil
        case let .populated(exerciseCount, setCount):
            return "Existing: \(exerciseCount) \(exerciseCount == 1 ? "exercise" : "exercises") · \(setCount) \(setCount == 1 ? "set" : "sets")."
        }
    }

    private var copyActionTitle: String {
        if case .populated = currentDestinationState {
            return destinationChoice.rawValue
        }
        return "Copy exercises"
    }

    private var sourceMonthLabel: String {
        guard let date = sourceMonth.date(in: calendar) else { return "Source month" }
        return date.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "en")))
    }

    private var sourceCalendar: some View {
        let state = ProgramCalendarState(
            selectedDate: selectedSourceDate,
            currentDate: currentDate,
            calendar: calendar,
            workouts: availableWorkouts
        )
        let dates = state.monthDates(containing: sourceMonth)
        return VStack(spacing: GymTheme.spacing6) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: GymTheme.calendarCellMin)), count: 7), spacing: GymTheme.spacing4) {
                ForEach(Array(["M", "T", "W", "T", "F", "S", "S"].enumerated()), id: \.offset) { _, day in
                    Text(day)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(GymTheme.textSecondary)
                }
                ForEach(dates, id: \.self) { date in
                    sourceDateButton(date, state: state.dayState(for: date))
                }
            }
        }
    }

    private func sourceDateButton(_ date: LocalDate, state: ProgramDayState) -> some View {
        let workout = availableWorkouts.first(where: { $0.localDate == date })
        let isAvailable = workout != nil && date != selectedDestinationDate
        let isSelected = date == selectedSourceDate
        let isCurrentMonth = date.month == sourceMonth.month && date.year == sourceMonth.year
        return Button {
            selectedSourceDateValue = date.date(in: calendar) ?? selectedSourceDateValue
        } label: {
            VStack(spacing: GymTheme.spacing2) {
                Text("\(date.day)")
                    .font(.caption.weight(isSelected ? .bold : .regular))
                Image(systemName: workout == nil ? "circle" : (state.systemImage ?? "circle"))
                    .font(.caption2)
                    .opacity(workout == nil ? 0 : 1)
            }
            .frame(maxWidth: .infinity, minHeight: GymTheme.touchMin)
            .foregroundStyle(isAvailable ? sourceStateColor(state) : GymTheme.statusEmpty)
            .background(isSelected ? GymTheme.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: GymTheme.radiusBadge, style: .continuous))
            .opacity(isCurrentMonth ? 1 : 0.45)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isAvailable)
        .accessibilityLabel(fullDateLabel(for: date))
        .accessibilityValue(workout.map { "\(state.label), \($0.exercises.count) exercises, \($0.exercises.flatMap(\.sets).count) sets" } ?? "No workout")
        .accessibilityIdentifier("copyWorkoutSourceDate-\(date.description)")
    }

    private func moveSourceMonth(by offset: Int) {
        guard let next = sourceMonth.adding(months: offset, calendar: calendar) else { return }
        sourceMonth = next
    }

    private func sourceStateColor(_ state: ProgramDayState) -> Color {
        state.statusColor
    }

    private func requestCopy() {
        guard destinationMessage == nil else { return }
        if case .populated = currentDestinationState, destinationChoice == .replace {
            showsReplaceConfirmation = true
        } else {
            performCopy(strategy: currentDestinationState.isPopulated ? destinationChoice.strategy : .replaceExercises)
        }
    }

    private func performCopy(strategy: WorkoutCopyStrategy) {
        do {
            try onCopy(selectedSourceDate, selectedDestinationDate, strategy)
            dismiss()
        } catch {
            showsCopyError = true
        }
    }

    private func fullDateLabel(for date: LocalDate) -> String {
        guard let value = date.date(in: calendar) else { return date.description }
        return value.formatted(.dateTime.weekday(.wide).month(.wide).day().year().locale(Locale(identifier: "en")))
    }
}

private extension WorkoutCopyDestinationState {
    var isPopulated: Bool {
        if case .populated = self { return true }
        return false
    }
}

private struct RepeatWorkoutSheet: View {
    private enum Duration: String, CaseIterable, Identifiable {
        case fourWeeks = "4 weeks"
        case eightWeeks = "8 weeks"
        case untilDate = "Until date"

        var id: Self { self }
        var weeks: Int? {
            switch self {
            case .fourWeeks: 4
            case .eightWeeks: 8
            case .untilDate: nil
            }
        }
    }

    let sourceDate: LocalDate
    let exerciseCount: Int
    let setCount: Int
    let calendar: Calendar
    let isDestinationOccupied: (LocalDate) -> Bool
    let onRepeat: (LocalDate, WorkoutRepeatCadence) throws -> WorkoutRepeatResult

    @Environment(\.dismiss) private var dismiss
    @State private var duration: Duration = .fourWeeks
    @State private var cadenceWeeks = 1
    @State private var untilDate: Date
    @State private var showsRepeatError = false

    init(
        sourceDate: LocalDate,
        exerciseCount: Int,
        setCount: Int,
        calendar: Calendar,
        isDestinationOccupied: @escaping (LocalDate) -> Bool,
        onRepeat: @escaping (LocalDate, WorkoutRepeatCadence) throws -> WorkoutRepeatResult
    ) {
        self.sourceDate = sourceDate
        self.exerciseCount = exerciseCount
        self.setCount = setCount
        self.calendar = calendar
        self.isDestinationOccupied = isDestinationOccupied
        self.onRepeat = onRepeat
        _untilDate = State(initialValue: sourceDate.adding(weeks: 4, calendar: calendar)?.date(in: calendar) ?? Date())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: GymTheme.spacing20) {
                    GymSectionHeader(title: "Source workout")
                    HStack(spacing: GymTheme.spacing12) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.title3)
                            .frame(width: GymTheme.iconTileSize, height: GymTheme.iconTileSize)
                            .foregroundStyle(GymTheme.accentForeground)
                            .background(GymTheme.accentSoft, in: RoundedRectangle(cornerRadius: GymTheme.radiusControl, style: .continuous))
                        VStack(alignment: .leading, spacing: GymTheme.spacing2) {
                    Text(fullDateLabel(for: sourceDate))
                                .font(.headline)
                        .accessibilityIdentifier("repeatWorkoutSourceDate")
                    Text("\(exerciseCount) \(exerciseCount == 1 ? "exercise" : "exercises") · \(setCount) \(setCount == 1 ? "set" : "sets")")
                        .foregroundStyle(GymTheme.textSecondary)
                        .accessibilityIdentifier("repeatWorkoutSourceSummary")
                        }
                        Spacer()
                    }
                    .gymCard()

                    GymSectionHeader(title: "Schedule")
                    VStack(alignment: .leading, spacing: GymTheme.spacing12) {
                    Text("Cadence").font(.subheadline.weight(.medium))
                    Picker("Cadence", selection: $cadenceWeeks) {
                        ForEach(1...4, id: \.self) { weeks in
                            // GYM-28: short labels so segments are not truncated.
                            Text(weeks == 1 ? "Weekly" : "\(weeks) wk").tag(weeks)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("repeatWorkoutCadence")
                    Divider()
                    Text("Duration").font(.subheadline.weight(.medium))
                    Picker("Duration", selection: $duration) {
                        ForEach(Duration.allCases) { duration in
                            Text(duration.rawValue).tag(duration)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("repeatWorkoutDuration")
                    if duration == .untilDate {
                        DatePicker("Repeat until", selection: $untilDate, displayedComponents: .date)
                            .accessibilityIdentifier("repeatWorkoutUntilDate")
                    }
                    }
                    .gymCard()

                    // GYM-49: no separate Result card. The count is on the button;
                    // only skipped or impossible dates get a short note.
                    if let scheduleNote {
                        VStack(alignment: .leading, spacing: GymTheme.spacing4) {
                            Text(scheduleNote)
                                .accessibilityIdentifier("repeatWorkoutSummary")
                            ForEach(occupiedDates, id: \.self) { date in
                                Text("Skip existing workout: \(fullDateLabel(for: date))")
                                    .accessibilityIdentifier("repeatWorkoutSkip-\(date.description)")
                            }
                        }
                        .font(.footnote)
                        .foregroundStyle(GymTheme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, GymTheme.spacing4)
                    }

                    Button {
                        do {
                            _ = try onRepeat(endDate, WorkoutRepeatCadence(intervalWeeks: cadenceWeeks))
                            dismiss()
                        } catch {
                            showsRepeatError = true
                        }
                    } label: {
                        Text(createActionTitle)
                            .frame(maxWidth: .infinity, minHeight: GymTheme.buttonPrimaryHeight)
                    }
                    .buttonStyle(GymPrimaryButtonStyle())
                    .disabled(candidateDates.isEmpty || availableDates.isEmpty)
                    .opacity(candidateDates.isEmpty || availableDates.isEmpty ? 0.55 : 1)
                    .accessibilityIdentifier("repeatWorkoutAction")
                }
                .padding(GymTheme.spacing16)
            }
            .gymPageBackground()
            .navigationTitle("Repeat workout")
            .navigationBarTitleDisplayMode(.large)
            .accessibilityIdentifier("repeatWorkoutSheet")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(GymTheme.accentForeground)
                        .accessibilityIdentifier("repeatWorkoutCancel")
                }
            }
            .alert("Workout could not be repeated", isPresented: $showsRepeatError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Choose another duration and try again.")
            }
        }
    }

    private var endDate: LocalDate {
        if let weeks = duration.weeks {
            return sourceDate.adding(weeks: weeks, calendar: calendar) ?? sourceDate
        }
        return LocalDate(date: untilDate, calendar: calendar)
    }

    private var candidateDates: [LocalDate] {
        guard endDate > sourceDate else { return [] }
        var dates: [LocalDate] = []
        var date = sourceDate
        while let nextDate = date.adding(weeks: cadenceWeeks, calendar: calendar), nextDate <= endDate {
            dates.append(nextDate)
            date = nextDate
        }
        return dates
    }

    private var availableDates: [LocalDate] {
        candidateDates.filter { !isDestinationOccupied($0) }
    }

    private var occupiedDates: [LocalDate] {
        candidateDates.filter { isDestinationOccupied($0) }
    }

    /// Shown only when some dates are skipped or nothing can be created.
    private var scheduleNote: String? {
        guard !candidateDates.isEmpty else {
            return "Choose an end date that includes at least one repetition."
        }
        let occupiedCount = occupiedDates.count
        guard !availableDates.isEmpty else {
            return "Every selected week already has a workout. Nothing will be replaced."
        }
        if occupiedCount > 0 {
            return "\(occupiedCount) occupied \(occupiedCount == 1 ? "week" : "weeks") will be skipped."
        }
        return nil
    }

    private var createActionTitle: String {
        let count = availableDates.count
        guard count > 0 else { return "Create" }
        return "Create \(count) \(count == 1 ? "workout" : "workouts")"
    }

    private func fullDateLabel(for date: LocalDate) -> String {
        guard let value = date.date(in: calendar) else { return date.description }
        return value.formatted(.dateTime.weekday(.wide).month(.wide).day().year().locale(Locale(identifier: "en")))
    }
}

private struct ProgramSetEditorSheet: View {
    let set: WorkoutSet?
    let exerciseName: String
    let weightUnit: WeightUnit
    /// Saves (type, reps, canonical kilograms, seconds). A changed type applies
    /// to every set of the exercise.
    let onSave: (WorkoutSetType, Int, Double, Int) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var repsText: String
    @State private var weightText: String
    @State private var timeText: String
    @State private var selectedType: WorkoutSetType
    @State private var showsValidationError = false
    @FocusState private var focusedField: SetEditorField?
    @State private var showsSaveError = false
    private let initialRepsText: String
    private let initialWeightText: String
    private let initialTimeText: String
    private let initialType: WorkoutSetType

    init(
        set: WorkoutSet?,
        exerciseName: String,
        weightUnit: WeightUnit,
        onSave: @escaping (WorkoutSetType, Int, Double, Int) throws -> Void
    ) {
        self.set = set
        self.exerciseName = exerciseName
        self.weightUnit = weightUnit
        self.onSave = onSave
        let repsText = String(set?.reps ?? 0) == "0" ? "" : String(set?.reps ?? 0)
        let weightText = DecimalInputText.text(for: weightUnit.displayWeight(fromCanonicalKilograms: set?.weight ?? 0))
        let timeText = String(set?.timeSeconds ?? 0) == "0" ? "" : String(set?.timeSeconds ?? 0)
        let type = set?.type ?? WorkoutSetType.defaultForNewSet
        initialRepsText = repsText
        initialWeightText = weightText
        initialTimeText = timeText
        initialType = type
        _repsText = State(initialValue: repsText)
        _weightText = State(initialValue: weightText)
        _timeText = State(initialValue: timeText)
        _selectedType = State(initialValue: type)
    }

    private var reps: Int { Int(repsText) ?? 0 }
    private var timeSeconds: Int { Int(timeText) ?? 0 }
    private var weightInKilograms: Double? {
        DecimalInputText.canonicalKilograms(
            from: weightText, initialText: initialWeightText,
            initialKilograms: set?.weight ?? 0, unit: weightUnit
        )
    }
    private var inputsAreValid: Bool {
        (repsText.isEmpty || Int(repsText) != nil)
            && (timeText.isEmpty || Int(timeText) != nil)
            && weightInKilograms != nil
    }
    /// Legacy mixed sets keep their marker selectable so opening one never
    /// silently converts it.
    private var typeOptions: [WorkoutSetType] {
        initialType == .legacyMixed ? WorkoutSetType.editableCases + [.legacyMixed] : WorkoutSetType.editableCases
    }
    private var supportsReps: Bool { selectedType != .timed }
    private var supportsWeight: Bool { selectedType == .weighted || selectedType == .legacyMixed }
    private var supportsTime: Bool { selectedType == .timed || selectedType == .legacyMixed }
    private var hasUnsavedChanges: Bool {
        repsText != initialRepsText || weightText != initialWeightText
            || timeText != initialTimeText || selectedType != initialType
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Set type", selection: $selectedType) {
                        ForEach(typeOptions, id: \.self) { type in
                            Text(type.shortTitle).tag(type)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("programSetEditorType")
                } footer: {
                    Text("Applies to every set of \(exerciseName).")
                }
                // GYM-24: only the fields of the selected type are shown, so a
                // field is never visible yet silently disabled.
                Section(set?.isCompleted == true ? "\(exerciseName) plan" : exerciseName) {
                    if supportsReps {
                        LabeledContent("Reps") {
                            TextField("0", text: $repsText)
                                .multilineTextAlignment(.trailing)
                                .keyboardType(.numberPad)
                                .accessibilityIdentifier("programSetEditorReps")
                                .focused($focusedField, equals: .reps)
                        }
                    }
                    if supportsWeight {
                        LabeledContent("Weight (\(weightUnit.rawValue))") {
                            TextField("0", text: $weightText)
                                .multilineTextAlignment(.trailing)
                                .keyboardType(.decimalPad)
                                .accessibilityIdentifier("programSetEditorWeight")
                        }
                    }
                    if supportsTime {
                        LabeledContent("Time (sec)") {
                            TextField("0", text: $timeText)
                                .multilineTextAlignment(.trailing)
                                .keyboardType(.numberPad)
                                .accessibilityIdentifier("programSetEditorTime")
                                .focused($focusedField, equals: .time)
                        }
                    }
                }
            }
            .navigationTitle(set?.isCompleted == true ? "Edit plan" : "Edit set")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                    .accessibilityIdentifier("programSetEditorSave")
                }
            }
            .alert("Set values must be non-negative", isPresented: $showsValidationError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Enter valid reps, weight, and time values.")
            }
            .alert("Set wasn’t saved", isPresented: $showsSaveError) {
                Button("Retry Save") { save() }
                Button("Keep Editing", role: .cancel) {}
            } message: {
                Text("Your values are still here. Try saving again.")
            }
            .interactiveDismissDisabled(hasUnsavedChanges)
            .task {
                // GYM-25: the keyboard opens on the first field right away.
                // UI tests type into fields themselves; a delayed focus change races with them.
                guard !FirebaseBootstrap.isRunningTests() else { return }
                try? await Task.sleep(for: .milliseconds(400))
                // Only if the user has not already tapped a field meanwhile.
                if focusedField == nil { focusedField = supportsReps ? .reps : .time }
            }
        }
    }

    private func save() {
        // GYM-29: Save without edits must not rewrite (and round) the set.
        guard hasUnsavedChanges else { dismiss(); return }
        guard inputsAreValid, let weightInKilograms else { showsValidationError = true; return }
        do {
            try onSave(selectedType, reps, weightInKilograms, timeSeconds)
            dismiss()
        } catch {
            if let planningError = error as? ProgramPlanningError,
               planningError == .invalidSetValues {
                showsValidationError = true
            } else {
                showsSaveError = true
            }
        }
    }
}

/// The first value field a set editor focuses when it opens.
enum SetEditorField: Hashable {
    case reps
    case time
}

extension WorkoutSetType {
    /// Short segment labels that fit a segmented control at large text sizes.
    var shortTitle: String {
        switch self {
        case .weighted: "Weighted"
        case .repsOnly: "Reps"
        case .timed: "Timed"
        case .legacyMixed: "Mixed"
        }
    }

    /// GYM-47: the exercise header shows the type as an icon, not a text chip.
    var systemImage: String {
        switch self {
        case .weighted: "dumbbell.fill"
        case .repsOnly: "repeat"
        case .timed: "stopwatch"
        case .legacyMixed: "square.stack"
        }
    }
}

private struct HistoricalActualEditorSheet: View {
    let route: HistoricalActualEditorRoute
    let weightUnit: WeightUnit
    let onSave: (Int, Double, Int) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var repsText: String
    @State private var weightText: String
    @State private var timeText: String
    @State private var showsValidationError = false
    @FocusState private var focusedField: SetEditorField?
    @State private var showsSaveError = false
    private let initialRepsText: String
    private let initialWeightText: String
    private let initialTimeText: String

    init(
        route: HistoricalActualEditorRoute,
        weightUnit: WeightUnit,
        onSave: @escaping (Int, Double, Int) throws -> Void
    ) {
        self.route = route
        self.weightUnit = weightUnit
        self.onSave = onSave
        let repsText = String(route.workoutSet.displayedReps) == "0" ? "" : String(route.workoutSet.displayedReps)
        let weightText = DecimalInputText.text(
            for: weightUnit.displayWeight(fromCanonicalKilograms: route.workoutSet.displayedWeight)
        )
        let timeText = String(route.workoutSet.displayedTimeSeconds) == "0" ? "" : String(route.workoutSet.displayedTimeSeconds)
        initialRepsText = repsText
        initialWeightText = weightText
        initialTimeText = timeText
        _repsText = State(initialValue: repsText)
        _weightText = State(initialValue: weightText)
        _timeText = State(initialValue: timeText)
    }

    private var reps: Int { Int(repsText) ?? 0 }
    private var timeSeconds: Int { Int(timeText) ?? 0 }
    private var weightInKilograms: Double? {
        DecimalInputText.canonicalKilograms(
            from: weightText, initialText: initialWeightText,
            initialKilograms: route.workoutSet.displayedWeight, unit: weightUnit
        )
    }
    private var inputsAreValid: Bool {
        (repsText.isEmpty || Int(repsText) != nil)
            && (timeText.isEmpty || Int(timeText) != nil)
            && weightInKilograms != nil
    }
    private var hasUnsavedChanges: Bool {
        repsText != initialRepsText || weightText != initialWeightText || timeText != initialTimeText
    }
    private var supportsReps: Bool { route.workoutSet.displayedType != .timed }
    private var supportsWeight: Bool {
        route.workoutSet.displayedType == .weighted || route.workoutSet.displayedType == .legacyMixed
    }
    private var supportsTime: Bool {
        route.workoutSet.displayedType == .timed || route.workoutSet.displayedType == .legacyMixed
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Actual results") {
                    Text(route.workoutSet.displayedType.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(GymTheme.textSecondary)
                    if supportsReps {
                        LabeledContent("Reps") {
                            TextField("0", text: $repsText)
                                .multilineTextAlignment(.trailing)
                                .keyboardType(.numberPad)
                                .accessibilityIdentifier("programHistoryActualEditorReps")
                                .focused($focusedField, equals: .reps)
                        }
                    }
                    if supportsWeight {
                        LabeledContent("Weight (\(weightUnit.rawValue))") {
                            TextField("0", text: $weightText)
                                .multilineTextAlignment(.trailing)
                                .keyboardType(.decimalPad)
                                .accessibilityIdentifier("programHistoryActualEditorWeight")
                        }
                    }
                    if supportsTime {
                        LabeledContent("Time (sec)") {
                            TextField("0", text: $timeText)
                                .multilineTextAlignment(.trailing)
                                .keyboardType(.numberPad)
                                .accessibilityIdentifier("programHistoryActualEditorTime")
                                .focused($focusedField, equals: .time)
                        }
                    }
                }
            }
            .navigationTitle("Edit actual")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("programHistoryActualEditorCancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                    .accessibilityIdentifier("programHistoryActualEditorSave")
                }
            }
            .alert("Set values must be non-negative", isPresented: $showsValidationError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Enter valid reps, weight, and time values.")
            }
            .alert("Couldn't confirm this change", isPresented: $showsSaveError) {
                Button("Retry Save") { save() }
                Button("Keep Editing", role: .cancel) {}
            } message: {
                Text("Your values are still here. Try saving again.")
            }
            .interactiveDismissDisabled(hasUnsavedChanges)
            .task {
                // GYM-25: the keyboard opens on the first field right away.
                // UI tests type into fields themselves; a delayed focus change races with them.
                guard !FirebaseBootstrap.isRunningTests() else { return }
                try? await Task.sleep(for: .milliseconds(400))
                // Only if the user has not already tapped a field meanwhile.
                if focusedField == nil { focusedField = supportsReps ? .reps : .time }
            }
        }
    }

    private func save() {
        // GYM-29: Save without edits must not rewrite (and round) the actuals.
        guard hasUnsavedChanges else { dismiss(); return }
        guard inputsAreValid, let weightInKilograms else { showsValidationError = true; return }
        do {
            try onSave(reps, weightInKilograms, timeSeconds)
            dismiss()
        } catch {
            if let planningError = error as? ProgramPlanningError,
               planningError == .invalidSetValues {
                showsValidationError = true
            } else {
                showsSaveError = true
            }
        }
    }
}

extension ProgramDayState {
    /// One status palette for the week strip, month grid, legend and the
    /// Copy/Repeat date pickers (GYM-57). Always paired with a distinct symbol.
    var statusColor: Color {
        switch self {
        case .empty: GymTheme.statusEmpty
        case .workout(.planned): GymTheme.statusPlanned
        case .workout(.completed): GymTheme.statusCompleted
        case .workout(.partial): GymTheme.statusPartial
        case .workout(.incomplete): GymTheme.statusIncomplete
        }
    }
}
