import RunSteadyKit
import SwiftData
import SwiftUI

/// Post-run check-in as a short chat. The structured answers (effort slider, comfort, the complaint score (T6),
/// reasons for deviations, one-off or not; after the week-6 test or the goal run: ran it whole, the talk test
/// and the complaint score (T13)) feed the rule layer; the coach (`ProxyCoach`) only words the wrap-up and answers
/// follow-ups. A typed answer instead of a button counts as no tap for the rules; it goes to the coach and the note
/// extractor (F12). Complaints always get a score, also with a typed answer (T16).
///
/// Without the coach (free tier, offline, a limit: PX8) nothing reads free text, so there are no text fields: buttons
/// after the wrap-up, which the app writes itself (`CoachText`).
///
/// Once the answers are in, the conversation lives on the session (G11, H10): closing keeps it, and a
/// wrap-up that arrives after closing is still there. From then on the next session waits for a
/// choice: the pinned card at the bottom (H4) with "Use this" / "Keep mine", or "OK" when there is
/// nothing to choose (H9). Until then Today offers to reopen the conversation at its end.
struct CheckInView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \StoredSession.startedAt, order: .reverse) private var sessions: [StoredSession]
    @Query private var plans: [StoredPlan]
    let session: StoredSession

    private enum Step: Equatable { case whole, talk, effort, comfort, complaint, reason(Deviation), easier, wrapUp, chat, hurts }
    /// A free-text answer to one of the questions, with the question it answered.
    private struct TypedAnswer { let question: String; let text: String }
    @State private var step = Step.effort
    /// The conversation until the answers are saved; from then on it is `session.chat`.
    @State private var messages: [ChatMessage] = []
    /// G5: nil until the slider is dragged.
    @State private var effort: Int?
    @State private var feeling = Feeling.okay
    @State private var comfortable = true
    /// T6: the slider (nil until dragged), and the answer.
    @State private var complaintSlider: Int?
    @State private var complaint = 1
    /// T13: after a test or the goal run. nil: not asked, or answered in words (the watch's view counts).
    @State private var testPassed: Bool?
    @State private var talk: TalkTest?
    /// Today's notable deviations, and those still to ask about.
    @State private var deviations: [Deviation] = []
    @State private var questions: [Deviation] = []
    @State private var reasons: [Deviation.ID: DeviationReason] = [:]
    @State private var askEasier = false
    @State private var keepEasier: Bool?
    @State private var draft = ""
    @State private var typedAnswer = ""
    @State private var typedAnswers: [TypedAnswer] = []
    /// PX8: whether the question on screen has a text field. Set when it comes up and not changed under the runner's
    /// thumb: a field appearing later would move the buttons.
    @State private var canType = false
    /// Chat messages the note extractor has read, so "Try again" doesn't ask twice.
    @State private var notesRead: Set<UUID> = []
    @State private var lastFailure: CoachUnavailable?
    /// "Something hurts" after the wrap-up: its own slider.
    @State private var hurtSlider: Int?
    @State private var closingNote: CoachNote?
    @State private var showCoachInfo = false
    @FocusState private var typing: Bool
    /// `onAppear` can come again (e.g. after the keyboard or a sheet); start or resume only once.
    @State private var begun = false

    private var transcript: [ChatMessage] { session.checkIn == nil ? messages : session.chat }
    /// H10: also true when this check-in was closed and reopened while its wrap-up was loading.
    private var wrappingUp: Bool { model.wrappingUp.contains(session.id) }
    private var thinking: Bool { model.replying.contains(session.id) }
    private var wrapUpDone: Bool { session.checkIn != nil && session.wrapUpPending != true && !wrappingUp }

    /// H4 / H9: the next session, pinned at the bottom until it is chosen or confirmed.
    private var choice: NextChoice? {
        // Reading the plan makes this view follow it.
        guard wrapUpDone, session.openChoice != nil, plans.first?.updatedAt != nil else { return nil }
        return currentChoice()
    }

    /// J3: what the card offers, and so what Steady names. `finish` clears an older dismissal, so every check-in
    /// proposes the rules' session again.
    private func currentChoice() -> NextChoice {
        model.proposal(for: session).map(model.card) ?? .confirm(model.storedPlan.plan)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(transcript) { Bubble(message: $0) }
                        if thinking || wrappingUp { TypingBubble() }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(16)
                }
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                // J2: the room changing (keyboard, answer buttons) keeps the end in view.
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .scrollDismissesKeyboard(.interactively)
                // G6: at (or near) the bottom, stay there when the content or the room for it changes:
                // a new message, answer buttons or the pinned card appearing, the keyboard.
                // Scrolled up: leave it alone.
                .onScrollGeometryChange(for: ScrollMetrics.self) { geo in
                    ScrollMetrics(content: geo.contentSize.height, container: geo.containerSize.height,
                                  inset: geo.contentInsets.bottom,
                                  toBottom: geo.contentSize.height + geo.contentInsets.bottom - geo.visibleRect.maxY)
                } action: { old, new in
                    guard old.toBottom <= 60,
                          old.content != new.content || old.container != new.container || old.inset != new.inset else { return }
                    withAnimation(.snappy) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                // H4: the answers, the pinned card and the chat field sit over the end of the
                // conversation, which scrolls behind them and ends just above them.
                .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
                // H3: the wrap-up and the next session always come into view, wherever the runner was.
                .onChange(of: wrapUpDone) { _, done in if done { scrollToEnd(proxy) } }
                .onChange(of: choice?.key) { _, key in if key != nil { scrollToEnd(proxy) } }
                // J2: our own messages and every step always come into view, whatever G6 measured mid-scroll
                // (a tall typed answer, the keyboard closing and the next question arrive close together).
                .onChange(of: transcript.count) { scrollToEnd(proxy) }
                .onChange(of: step) {
                    canType = coachAvailable
                    scrollToEnd(proxy)
                }
                .onChange(of: thinking || wrappingUp) { scrollToEnd(proxy) }
            }
            .background(Color.pageBackground)
            .navigationTitle("Check-in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // G11 / H10: closing settles nothing; Today brings the conversation back while a choice is open.
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.heavy)).foregroundStyle(.primary)
                            .frame(width: 34, height: 34)
                            .background(Color(.tertiarySystemFill), in: Circle())
                    }
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("checkInClose")
                }
            }
        }
        .fontDesign(.rounded)
        .onAppear(perform: begin)
        // A check-in left open: the server may be asleep again, so wake it before the runner types.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            Task { await model.checkCoach() }
        }
        .alert("Close the note?", isPresented: Binding(get: { closingNote != nil }, set: { if !$0 { closingNote = nil } }),
               presenting: closingNote) { note in
            Button("Close it") { itsOver(note) }
            Button("Keep it", role: .cancel) {}
        } message: { Text("“\($0.text)”") }
        .sheet(isPresented: $showCoachInfo) { CoachInfoSheet() }
        // DR3: closing makes a report the runner chatted on in final.
        .onDisappear { model.reports.closed(session) }
    }

    private struct ScrollMetrics: Equatable {
        var content: CGFloat
        var container: CGFloat
        var inset: CGFloat
        var toBottom: CGFloat
    }

    /// After the layout settled (the pinned card changes the room at the bottom), and once more after the
    /// keyboard has finished closing (J2), which changes the room again.
    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        Task {
            for delay in [150, 450] {
                try? await Task.sleep(for: .milliseconds(delay))
                withAnimation(.snappy) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    // MARK: Conversation

    private func begin() {
        guard let record = session.record else { return }
        Store.resolveStaleNotes(in: context)
        // DR2: plan and progress before this run counts, once.
        model.reports.opened(session) { model.planSnapshot(before: record) }
        guard !begun else { return }
        begun = true
        canType = coachAvailable // from an earlier check-in
        Task { await model.checkCoach() }
        if let checkIn = session.checkIn {
            resume(record: record, checkIn: checkIn)
            return
        }
        // A non-stop run (test, goal) has one round: name the run, not "1 rounds".
        let rounds = record.roundsDone == 1 ? "One run" : "\(record.roundsDone) rounds"
        var intro = "Welcome back! \(rounds), \(Format.km(meters: record.distanceMeters)) km in \(Format.clock(record.duration))."
        if record.extraRounds > 0 { intro += " That's \(record.extraRounds) more than planned." }
        say(intro)
        if record.role?.isTest == true {
            say(CheckInQuestions.test(record))
            step = .whole
        } else {
            say("How hard did it feel? 1 is very easy, 10 is all out.")
        }
    }

    /// G11 / H10: back into a check-in whose answers are saved, at the end of the conversation, with
    /// the next session pinned while it's still open. Closed before the wrap-up arrived and it isn't
    /// on its way any more (the app quit): get it now.
    private func resume(record: SessionRecord, checkIn: CheckIn) {
        effort = checkIn.effort
        feeling = checkIn.feeling
        comfortable = checkIn.comfortable
        complaint = checkIn.complaintScore
        testPassed = checkIn.testPassed
        talk = checkIn.talk
        reasons = checkIn.reasons ?? [:]
        deviations = RunAnalysis.deviations(in: record, plannedSchedule: plannedSchedule(for: record))
        step = .chat
        if session.wrapUpPending == true, !wrappingUp {
            step = .wrapUp
            Task { await wrapUp(record: record, checkIn: checkIn) }
        } else if transcript.isEmpty {
            say("Your check-in is saved.")
        }
    }

    private func say(_ text: String) { post(ChatMessage(role: .coach, text: text)) }

    private func answer(_ text: String, typed: Bool = false) { post(ChatMessage(role: .user, text: text, typed: typed)) }

    /// After the answers are saved, messages go straight onto the session (G11, H10), so a reply that
    /// arrives after the sheet was closed is there next time, and a reopened sheet shows it as it comes.
    private func post(_ message: ChatMessage) {
        guard session.checkIn != nil else {
            withAnimation(.snappy) { messages.append(message) }
            return
        }
        withAnimation(.snappy) { session.chat.append(message) }
        try? context.save()
    }

    /// F11 / G5: the slider's score sets Great / Okay / Tough for the rules.
    private func chooseEffort() {
        guard let score = effort else { return }
        feeling = Feeling(effort: score)
        CheckInReminder.markStarted(sessionID: session.id)
        answer("\(score) · \(Effort.label(score))")
        say("Was the pace comfortable? Could you have kept chatting?")
        step = .comfort
    }

    private func choose(comfortable value: Bool, typed: Bool = false) {
        comfortable = value
        if !typed { answer(value ? "Yes, comfortable" : "Not really") }
        askComplaints()
    }

    /// T13: ran the test's run block whole or not.
    private func choose(whole value: Bool?, typed: Bool = false) {
        testPassed = value
        CheckInReminder.markStarted(sessionID: session.id)
        if !typed, let value { answer(value ? "Yes, non-stop" : "Not quite") }
        say("How did the end feel? Could you still talk?")
        step = .talk
    }

    /// T13: the talk test is the effort answer for a test.
    private func choose(talk value: TalkTest?, typed: Bool = false) {
        talk = value
        if let value {
            if !typed { answer(value.title) }
            effort = value.effort
            feeling = Feeling(effort: value.effort)
            comfortable = value != .outOfBreath
        }
        askComplaints()
    }

    private func askComplaints() {
        say(CheckInQuestions.complaints(openInjury: Store.openInjury(in: context)?.text))
        step = .complaint
    }

    private func choose(complaint value: Int) {
        complaint = min(max(value, Complaint.range.lowerBound), Complaint.range.upperBound)
        answer(complaint == 1 ? "None" : complaintText(complaint))
        guard let record = session.record else { return }
        deviations = RunAnalysis.deviations(in: record, plannedSchedule: plannedSchedule(for: record))
        questions = CheckInQuestions.select(deviations)
        askEasier = CheckInQuestions.asksEasier(deviations)
        askNext()
    }

    private func complaintText(_ score: Int) -> String { "\(Complaint.face(score)) \(score) · \(Complaint.label(score))" }

    private func choose(reason: DeviationReason?, for deviation: Deviation, typed: Bool = false) {
        if !typed { answer(reason?.title ?? "Skip") }
        reasons[deviation.id] = reason
        askNext()
    }

    private func choose(keepEasier value: Bool?, typed: Bool = false) {
        if !typed, let value { answer(value ? "Keep it easier" : "One-off") }
        keepEasier = value
        askNext()
    }

    /// F12: a typed answer moves on as if nothing was tapped (comfortable, no reason, back to the plan), so
    /// it never changes the schedule. The coach reads it, and the note extractor may turn it into a note (an
    /// injury note only makes the plan more careful). T16: complaints are the exception. Words never count as
    /// "none": a slider that was moved is the answer, else the check-in asks for the score.
    private func sendTypedAnswer() {
        let text = typedAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isTooLong(text) else { return }
        typedAnswer = ""
        typing = false
        typedAnswers.append(TypedAnswer(question: messages.last(where: { $0.role == .coach })?.text ?? "", text: text))
        answer(text, typed: true)
        switch step {
        case .comfort: choose(comfortable: true, typed: true)
        case .whole: choose(whole: nil, typed: true)
        case .talk: choose(talk: nil, typed: true)
        case .complaint:
            if let score = complaintSlider { choose(complaint: score) } else { say(CheckInQuestions.complaintScore) }
        case .reason(let deviation): choose(reason: nil, for: deviation, typed: true)
        case .easier: choose(keepEasier: nil, typed: true)
        case .effort, .wrapUp, .chat, .hurts: break
        }
    }

    /// At most two reason questions, then "One-off or keep it easier?" after an easier manual run.
    private func askNext() {
        if !questions.isEmpty {
            let next = questions.removeFirst()
            say(CheckInQuestions.prompt(for: next))
            step = .reason(next)
        } else if askEasier, let easier = deviations.first(where: { $0.kind == .easierThanPlan }) {
            askEasier = false
            say(CheckInQuestions.prompt(for: easier))
            step = .easier
        } else {
            finish()
        }
    }

    private func finish() {
        guard let record = session.record, effort != nil || record.role?.isTest == true else { return }
        var checkIn = CheckIn(feeling: feeling, comfortable: comfortable, complaint: complaint)
        checkIn.reasons = reasons.isEmpty ? nil : reasons
        checkIn.effort = effort
        checkIn.testPassed = testPassed
        checkIn.talk = talk
        let typed = typedAnswers
        if !typed.isEmpty { checkIn.note = typed.map(\.text).joined(separator: " ") }
        // A run before this one still waiting for its choice: this check-in is the answer.
        model.settleUnanswered(before: session.startedAt)
        let late = model.isLate(session)
        session.checkIn = checkIn
        Store.noteComplaint(complaint, sessionID: session.id, late: late, in: context)
        // H13 / J3: a "Keep mine" holds for the check-in it was given in. A new run proposes again, also
        // over a schedule of the runner's own.
        let stored = model.storedPlan
        if !late { stored.dismissedSuggestion = nil }
        // H9: every check-in ends with a choice or an OK; until then Today keeps its card.
        session.openChoice = "open"
        let suggestion = currentSuggestion()
        session.openChoice = suggestion.key
        Diag.log("CheckIn", "\(record.shortID) (\(record.stageIndex == nil ? "own schedule" : record.title)): "
            + "effort \(effort.map(String.init) ?? "-"), \(feeling), comfortable \(comfortable), complaints \(complaint), "
            + (record.role?.isTest == true ? "passed \(testPassed.map(String.init) ?? "-") (watch \(record.testDoneOnWatch)), "
                + "talk \(talk?.rawValue ?? "-"), " : "")
            + "ran \(record.runs.reduce(0, +)) of \(record.schedule.totalRunSeconds) s"
            + " → rules say\(late ? " (late check-in)" : "") \(suggestion.logLabel): \(suggestion.reason) Plan \(stored.plan.title)")
        // G11 / H10: from here on the conversation is kept, and closing keeps everything.
        session.chat = messages
        session.wrapUpPending = true
        try? context.save()
        if let effort { EffortWriter.shared.save(score: effort, for: record) }
        step = .wrapUp
        model.wrapUp(session.id, running: true)
        Task {
            // Typed answers first: a note they open (an injury) can still make the plan more careful.
            // Once one fails, the rest would only keep the runner waiting.
            for answer in typed where await !extractNotes(from: answer.text, previous: answer.question) { break }
            await wrapUp(record: record, checkIn: checkIn)
        }
    }

    // MARK: The coach

    private var coachAvailable: Bool {
        if case .available = model.coachAvailability { true } else { false }
    }

    private var messageChars: Int {
        if case .available(let limit) = model.coachAvailability { limit } else { CoachCall.messageChars }
    }

    private func isTooLong(_ text: String) -> Bool { CoachCall.length(text) > messageChars }

    /// The runner's last chat message got no answer: this time, or before the app quit.
    private var unanswered: Bool {
        guard step == .chat, !thinking, let last = transcript.last else { return false }
        return last.role == .user && last.typed == true
    }

    /// One call, also counted for the reports. Throws `CoachUnavailable`.
    private func ask(_ purpose: CoachCall.Purpose, facts: String, messages: [CoachCall.Message],
                     within seconds: Double) async throws -> CoachAnswer {
        if case .unavailable(let reason) = model.coachAvailability { throw reason }
        if session.coachCheckInID == nil { session.coachCheckInID = UUID() }
        let call = CoachCall(purpose, checkInID: session.coachCheckInID ?? UUID(), facts: facts, messages: messages,
                             messageChars: messageChars)
        let coach = model.coach
        do {
            let answer = try await withDeadline(seconds) { try await coach.ask(call) }
            (session.coachModel, session.coachVersion) = (answer.model, answer.version)
            return answer
        } catch {
            let reason = error as? CoachUnavailable ?? .unreachable
            model.coachRefused(reason)
            throw reason
        }
    }

    private func reply(_ purpose: CoachCall.Purpose, _ context: CoachContext) async throws -> String {
        let chat = transcript.map { CoachCall.Message($0.role == .coach ? .coach : .runner, $0.text) }
        // A minute: what the server may take, with a cold start. Longer, and the runner is gone.
        guard let text = try await ask(purpose, facts: CoachFacts.text(context), messages: chat, within: 60).text else {
            throw CoachUnavailable.modelFailed
        }
        return text
    }

    /// PX7: at most 25 s: the model's 12 s on the server, and room for a cold start. What it finds later is dropped.
    /// - Returns: whether the text was read.
    private func extractNotes(from text: String, previous: String?) async -> Bool {
        let open = CoachFacts.openNotes(Store.openNotes(in: context).map(brief))
        let messages = [previous.map { CoachCall.Message(.coach, $0) }, CoachCall.Message(.runner, text)].compactMap { $0 }
        guard let notes = try? await ask(.extract, facts: open, messages: messages, within: 25).notes else { return false }
        Store.apply(notes, sessionID: session.id, late: model.isLate(session), in: context)
        return true
    }

    /// The rule layer decides; the coach explains. Runs on after the sheet is closed (H10): what it
    /// says lands on the session, and the pinned card follows from the session and the plan.
    private func wrapUp(record: SessionRecord, checkIn: CheckIn) async {
        let id = session.id
        model.wrapUp(id, running: true)
        Store.closeHealedNotes(in: context)
        let suggestion = currentSuggestion()
        switch keepEasier {
        case true?:
            Diag.log("CheckIn", "\(record.shortID): keep it easier, stays on \(model.storedPlan.plan.title)")
            model.keepEasier(true, suggestion)
        case false?:
            Diag.log("CheckIn", "\(record.shortID): one-off, back to \(suggestion.logLabel)")
            model.keepEasier(false, suggestion)
        case nil: break
        }
        let wrapContext = makeContext(record: record, checkIn: checkIn)
        Diag.log("CheckIn", "\(record.shortID): Steady names \(wrapContext.card.logLabel)"
            + (wrapContext.recovery.shortRecovery ? ", short recovery (\(wrapContext.recovery.cause ?? "?"))" : "")
            + (wrapContext.sore ? ", sore" : ""))
        do {
            say(try await reply(.wrapUp, wrapContext))
        } catch {
            Diag.log("CheckIn", "\(record.shortID): wrap-up without AI (\((error as? CoachUnavailable)?.rawValue ?? "?"))")
            // Not at once: as if it was said.
            try? await Task.sleep(for: .milliseconds(900))
            say(CoachText.wrapUp(wrapContext))
        }
        session.wrapUpPending = nil
        try? context.save()
        step = .chat
        model.wrapUp(id, running: false)
    }

    /// The facts as they are now. Made new for every call (PX7), so Steady always names what the card shows (J3).
    private func makeContext(record: SessionRecord, checkIn: CheckIn) -> CoachContext {
        let notes = Store.openNotes(in: context)
        return CoachContext(
            record: record, checkIn: checkIn, suggestion: currentSuggestion(), card: currentChoice(),
            plan: model.storedPlan.plan, hasOpenInjury: hasOpenInjury,
            // J4: tapped soreness, or an injury note opened or mentioned since the answers (typed).
            sore: checkIn.complaintScore > Complaint.goOn || notes.contains { $0.kind == .injury && $0.lastMentionedAt >= checkIn.date },
            recovery: RecoveryFacts(record, earlier: others.compactMap(\.record)),
            deviations: deviations,
            notes: notes.map(brief),
            recentRuns: RunSummary.recent(others.compactMap { s in s.record.map { ($0, s.checkIn) } }, now: .now),
            keepEasier: keepEasier,
            easyTaken: PlanFacts.easyTaken(before: record, earlier: others.compactMap(\.record)))
    }

    /// H9: nothing to choose; OK locks the next session in, closes the check-in and goes back to Today.
    private func confirmNext() {
        if case .confirm(let plan) = choice { model.choose(.ok(plan), for: session) }
        dismiss()
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isTooLong(text) else { return }
        draft = ""
        answer(text, typed: true)
        if var checkIn = session.checkIn {
            checkIn.note = [checkIn.note, text].compactMap { $0 }.joined(separator: " ")
            session.checkIn = checkIn
            try? context.save()
        }
        Task { await answerChat() }
    }

    /// PX7: first the note in the message, then the rules, then Steady's reply with what came out of them. A newly noted
    /// injury holds a step up that's on the table: the pinned card follows, and Steady knows. A session already chosen
    /// stays: one step per check-in. When the notes fail or take too long, Steady answers anyway.
    private func answerChat() async {
        guard let message = transcript.last, message.role == .user, let record = session.record else { return }
        let id = session.id, reports = model.reports
        // DR3: part of the Q&A; a report that was final waits for the close again, and for the reply and notes.
        reports.chatsOn(id)
        reports.began(id)
        model.reply(id, running: true)
        lastFailure = nil
        if !notesRead.contains(message.id) {
            let previous = transcript.dropLast().last(where: { $0.role == .coach })?.text
            if await extractNotes(from: message.text, previous: previous) { notesRead.insert(message.id) }
        }
        do {
            guard let checkIn = session.checkIn else { throw CoachUnavailable.modelFailed }
            say(try await reply(.reply, makeContext(record: record, checkIn: checkIn)))
        } catch {
            // The message stays, with "Try again" where that can help.
            lastFailure = error as? CoachUnavailable ?? .unreachable
        }
        model.reply(id, running: false)
        reports.ended(id)
    }

    private func tryAgain() {
        let again = unanswered
        Task {
            if !coachAvailable { await model.checkCoach() }
            if again, coachAvailable { await answerChat() }
        }
    }

    // MARK: Without the coach (PX8)

    /// "Something hurts", after the wrap-up: a higher complaint score than the one given counts as the check-in's, for
    /// the rules and the notes, and the card follows. A lower one changes nothing (`CheckIn.raiseComplaint`).
    private func itHurts(_ score: Int) {
        step = .chat
        guard let record = session.record, var checkIn = session.checkIn else { return }
        model.reports.chatsOn(session.id)
        answer(score == Complaint.range.lowerBound ? "Nothing after all" : complaintText(score))
        guard checkIn.raiseComplaint(to: score) else {
            say("OK, nothing changes.")
            return
        }
        complaint = score
        session.checkIn = checkIn
        Store.noteComplaint(score, sessionID: session.id, late: model.isLate(session), in: context)
        Diag.log("CheckIn", "\(record.shortID): complaints now \(score) → rules say \(currentSuggestion().logLabel)")
        if session.openChoice != nil {
            say(CoachText.wrapUp(makeContext(record: record, checkIn: checkIn)))
        } else {
            say("Noted. Your next session stays as you chose it. Rest first, and if it lasts or turns sharp, see a professional.")
        }
    }

    /// The note "It's over" closes: the one the complaint question names. Not when this check-in just said it hurts, or
    /// is about an older run.
    private var closableNote: CoachNote? {
        guard let checkIn = session.checkIn, checkIn.complaintScore <= Complaint.goOn, !model.isLate(session) else { return nil }
        return Store.openInjury(in: context)
    }

    private func itsOver(_ note: CoachNote) {
        model.reports.chatsOn(session.id)
        let before = currentChoice().key
        Store.close(note, in: context)
        answer("It's over")
        let after = currentChoice()
        say("Good to hear! I've closed the note." + (after.key == before ? "" : " \(CoachText.nextUp(after))"))
    }

    // MARK: Helpers

    /// All sessions except this one.
    private var others: [StoredSession] { sessions.filter { $0.id != session.id } }

    /// A manual run is compared with what the plan had for it, to spot an easier one.
    private func plannedSchedule(for record: SessionRecord) -> Schedule? {
        record.stageIndex == nil ? session.before?.suggestion.schedule : nil
    }

    /// What this check-in leads to; once that's chosen, what's next.
    private func currentSuggestion() -> Suggestion {
        model.proposal(for: session)?.suggestion(at: .now) ?? model.state.next(at: .now)
    }

    private var hasOpenInjury: Bool { model.hasOpenInjury }

    private func brief(_ note: CoachNote) -> NoteBrief {
        let days = Calendar.current.dateComponents([.day], from: note.createdAt, to: .now).day ?? 0
        return NoteBrief(id: note.shortID, kind: note.kind, text: note.text, ageDays: max(0, days))
    }

    // MARK: Input

    /// H4: pinned over the end of the conversation: the answer buttons, or the next session's card
    /// above the chat field.
    private var bottomBar: some View {
        VStack(spacing: 10) {
            if let choice, step == .chat { pinnedCard(choice) }
            inputBar
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background {
            Rectangle().fill(.ultraThinMaterial)
                .overlay(Color.pageBackground.opacity(0.6))
                .ignoresSafeArea(edges: .bottom)
        }
        .animation(.snappy, value: step)
        .animation(.snappy, value: choice?.key)
    }

    @ViewBuilder private func pinnedCard(_ choice: NextChoice) -> some View {
        Group {
            switch choice {
            case .decide(let suggestion):
                // Either choice settles the next session, closes the check-in and goes back to Today.
                SuggestionCard(suggestion: suggestion, style: .pinned, session: session) { dismiss() }
            case .confirm(let plan):
                NextSessionConfirmCard(plan: plan, onOK: confirmNext)
            }
        }
        .shadow(color: .black.opacity(0.08), radius: 10, y: 2)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    @ViewBuilder private var inputBar: some View {
        switch step {
        case .effort:
            EffortPicker(effort: $effort, onDone: chooseEffort)
        case .comfort:
            HStack(spacing: 8) {
                Button("Yes, comfortable") { choose(comfortable: true) }
                    .buttonStyle(ReplyStyle(color: .brand)).accessibilityIdentifier("comfort-yes")
                Button("Not really") { choose(comfortable: false) }
                    .buttonStyle(ReplyStyle(color: .warmColor)).accessibilityIdentifier("comfort-no")
            }
            typedAnswerRow
        case .whole:
            let watchSaysDone = session.record?.testDoneOnWatch ?? true
            HStack(spacing: 8) {
                Button("Yes, non-stop") { choose(whole: true) }
                    .buttonStyle(ReplyStyle(color: watchSaysDone ? .brand : .secondary)).accessibilityIdentifier("whole-yes")
                Button("Not quite") { choose(whole: false) }
                    .buttonStyle(ReplyStyle(color: watchSaysDone ? .secondary : .warmColor)).accessibilityIdentifier("whole-no")
            }
            typedAnswerRow
        case .talk:
            HStack(spacing: 8) {
                ForEach(TalkTest.allCases, id: \.self) { value in
                    Button(value.title) { choose(talk: value) }
                        .buttonStyle(ReplyStyle(color: EffortPicker.color(value.effort)))
                        .accessibilityIdentifier("talk-\(value.rawValue)")
                }
            }
            typedAnswerRow
        case .complaint:
            ComplaintPicker(score: $complaintSlider) { choose(complaint: $0) }
            typedAnswerRow
        case .reason(let deviation):
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(CheckInQuestions.reasons(for: deviation.kind), id: \.self) { reason in
                    Button(reason.title) { choose(reason: reason, for: deviation) }
                        .buttonStyle(ReplyStyle(color: reason.isPhysical ? .warmColor : .brand))
                        .accessibilityIdentifier("reason-\(reason.rawValue)")
                }
                Button("Skip") { choose(reason: nil, for: deviation) }
                    .buttonStyle(ReplyStyle(color: .secondary))
                    .accessibilityIdentifier("reason-skip")
            }
            typedAnswerRow
        case .easier:
            HStack(spacing: 8) {
                Button("One-off") { choose(keepEasier: false) }
                    .buttonStyle(ReplyStyle(color: .brand)).accessibilityIdentifier("easier-oneoff")
                Button("Keep it easier") { choose(keepEasier: true) }
                    .buttonStyle(ReplyStyle(color: .coolColor)).accessibilityIdentifier("easier-keep")
            }
            typedAnswerRow
        case .wrapUp:
            EmptyView()
        case .chat:
            if unanswered { withoutCoach(lastFailure ?? .modelFailed) }
            else if case .unavailable(let reason) = model.coachAvailability { withoutCoach(reason) }
            else { chatRow }
        case .hurts:
            ComplaintPicker(score: $hurtSlider, onDone: itHurts)
        }
    }

    private var chatRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isTooLong(draft) { tooLongLine(draft) }
            HStack(spacing: 8) {
                // Until the server answered: the field's room, so the card above it doesn't move.
                TextField(coachAvailable ? "Anything to add or ask?" : "Looking for Steady…", text: $draft, axis: .vertical)
                    .focused($typing)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .accessibilityIdentifier("chatField")
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.headline.weight(.heavy)).foregroundStyle(.white)
                        .frame(width: 44, height: 44).background(Color.brand, in: Circle())
                }
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || isTooLong(draft) || thinking || wrappingUp)
                .accessibilityIdentifier("chatSend")
            }
            .disabled(!coachAvailable)
        }
    }

    /// PX8: why there's no text field, and what the runner can still tell, by button.
    private func withoutCoach(_ reason: CoachUnavailable) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: reason.needsCoach ? 0 : 10) {
                Text(reason.line)
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("noCoachLine")
                if reason.needsCoach {
                    Button("More…") { showCoachInfo = true }
                        .font(.footnote.weight(.bold)).foregroundStyle(Color.brand)
                        .padding(.horizontal, 5).padding(.vertical, 8).contentShape(Rectangle())
                        .accessibilityLabel("More about the AI coach")
                        .accessibilityIdentifier("moreAboutCoach")
                }
                Spacer(minLength: 0)
                if reason.canRetry {
                    Button("Try again", action: tryAgain)
                        .font(.footnote.weight(.bold)).buttonStyle(.bordered).buttonBorderShape(.capsule)
                        .accessibilityIdentifier("tryAgain")
                }
            }
            HStack(spacing: 8) {
                Button("Something hurts") {
                    hurtSlider = nil
                    step = .hurts
                }
                .buttonStyle(ReplyStyle(color: .warmColor)).accessibilityIdentifier("somethingHurts")
                if let note = closableNote {
                    Button("It's over") { closingNote = note }
                        .buttonStyle(ReplyStyle(color: .brand)).accessibilityIdentifier("itsOver")
                }
            }
        }
    }

    private func tooLongLine(_ text: String) -> some View {
        Text("Too long for Steady: \(CoachCall.length(text)) characters, at most \(messageChars).")
            .font(.footnote).foregroundStyle(Color.heart)
            .accessibilityIdentifier("tooLong")
    }

    /// F12: next to the answer buttons, room to say it in your own words. Only when Steady can read it (PX8).
    @ViewBuilder private var typedAnswerRow: some View {
        if canType {
            if isTooLong(typedAnswer) { tooLongLine(typedAnswer) }
            HStack(spacing: 8) {
                TextField("Or type your answer", text: $typedAnswer)
                    .focused($typing)
                    .submitLabel(.send)
                    .onSubmit(sendTypedAnswer)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .accessibilityIdentifier("typedAnswerField")
                if !typedAnswer.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button(action: sendTypedAnswer) {
                        Image(systemName: "arrow.up").font(.subheadline.weight(.heavy)).foregroundStyle(.white)
                            .frame(width: 38, height: 38).background(Color.brand, in: Circle())
                    }
                    .disabled(isTooLong(typedAnswer))
                    .accessibilityIdentifier("typedAnswerSend")
                }
            }
        }
    }
}

struct ReplyStyle: ButtonStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.bold))
            .lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 48)
            .padding(.horizontal, 6)
            .background(color, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

private struct Bubble: View {
    let message: ChatMessage

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if message.role == .coach {
                TortoiseView().frame(width: 34).padding(.bottom, 2)
            } else {
                Spacer(minLength: 50)
            }
            Text(message.text)
                .font(.body)
                .foregroundStyle(message.role == .user ? .white : .primary)
                .padding(.horizontal, 15).padding(.vertical, 11)
                .background(message.role == .user ? Color.brand : Color.cardBackground,
                            in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            if message.role == .coach { Spacer(minLength: 30) }
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

private struct TypingBubble: View {
    @State private var phase = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TortoiseView().frame(width: 34).padding(.bottom, 2)
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    Circle().fill(Color.secondary.opacity(0.6)).frame(width: 8, height: 8)
                        .offset(y: phase ? -3 : 3)
                        .animation(.easeInOut(duration: 0.5).repeatForever().delay(Double(index) * 0.15), value: phase)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 16)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            Spacer()
        }
        .onAppear { phase = true }
    }
}
