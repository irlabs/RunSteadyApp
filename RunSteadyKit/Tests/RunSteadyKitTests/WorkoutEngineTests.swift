import Testing
@testable import RunSteadyKit

private let schedule = Schedule(name: "Test", warmUp: 300, run: 60, walk: 120, rounds: 2, coolDown: 300)

@Suite struct WorkoutEngineTests {
    @Test func startsInWarmUp() {
        let engine = WorkoutEngine(schedule: schedule)
        #expect(engine.current.kind == .warmUp)
        #expect(engine.current.target == 300)
        #expect(engine.current.elapsed == 0)
    }

    @Test func keepsCountingPastTargetUntilNext() {
        var engine = WorkoutEngine(schedule: schedule)
        engine.next() // -> run 1
        _ = engine.tick(60)
        _ = engine.tick(25)
        #expect(engine.current.kind == .run)
        #expect(engine.current.elapsed == 85)
        #expect(engine.current.overrun == 25)
        engine.next()
        #expect(engine.current.kind == .walk)
        #expect(engine.current.elapsed == 0)
        #expect(engine.completed.last?.actual == 85)
        #expect(engine.completed.last?.overrun == 25)
    }

    @Test func targetReachedFiresExactlyOnce() {
        var engine = WorkoutEngine(schedule: schedule)
        engine.next()
        #expect(engine.tick(59) == [])
        #expect(engine.tick(1) == [.targetReached(.run)])
        #expect(engine.tick(10) == [])
    }

    @Test func pauseStopsTheClock() {
        var engine = WorkoutEngine(schedule: schedule)
        _ = engine.tick(10)
        engine.pause()
        _ = engine.tick(100)
        #expect(engine.current.elapsed == 10)
        engine.resume()
        _ = engine.tick(5)
        #expect(engine.current.elapsed == 15)
    }

    @Test func startRunEarlyRecordsShortWarmUp() {
        var engine = WorkoutEngine(schedule: schedule)
        _ = engine.tick(120)
        engine.next()
        #expect(engine.current.kind == .run)
        #expect(engine.current.round == 1)
        #expect(engine.completed == [SegmentRecord(kind: .warmUp, round: 0, target: 300, actual: 120)])
    }

    @Test func roundsAlternateAndExtraRoundsAreCounted() {
        var engine = WorkoutEngine(schedule: schedule)
        engine.next() // run 1
        engine.next() // walk 1
        engine.next() // run 2
        #expect(engine.current.round == 2)
        #expect(engine.isInFinalPlannedRoundOrBeyond)
        engine.next() // walk 2
        engine.next() // run 3 (extra)
        #expect(engine.current.kind == .run)
        #expect(engine.current.round == 3)
        #expect(engine.extraRounds == 1)
    }

    @Test func coolDownThenNextFinishes() {
        var engine = WorkoutEngine(schedule: schedule)
        _ = engine.tick(300)
        engine.next()
        _ = engine.tick(60)
        engine.beginCoolDown()
        #expect(engine.current.kind == .coolDown)
        _ = engine.tick(300)
        engine.next()
        #expect(engine.isFinished)
        #expect(engine.completed.map(\.kind) == [.warmUp, .run, .coolDown])
    }

    @Test func finishAnytimeRecordsCurrentSegment() {
        var engine = WorkoutEngine(schedule: schedule)
        engine.next()
        _ = engine.tick(30)
        engine.finish()
        #expect(engine.isFinished)
        #expect(engine.completed.last == SegmentRecord(kind: .run, round: 1, target: 60, actual: 30))
        _ = engine.tick(30)
        #expect(engine.totalElapsed == 30)
    }

    /// T13: a non-stop run (test, goal) has no walk and no extra rounds: next is the cool-down.
    @Test func nonStopRunGoesToCoolDown() {
        let continuous = Schedule(name: "30", warmUp: 300, run: 1800, walk: 0, rounds: 1, coolDown: 300)
        var engine = WorkoutEngine(schedule: continuous)
        engine.next() // run 1
        #expect(engine.upcoming?.kind == .coolDown)
        engine.next()
        #expect(engine.current.kind == .coolDown)
        engine.next()
        #expect(engine.isFinished)
    }

    @Test func runsWithoutWalksStillGetExtraRounds() {
        var engine = WorkoutEngine(schedule: Schedule(name: "R", warmUp: 0, run: 60, walk: 0, rounds: 2, coolDown: 60))
        engine.next() // run 2 (no warm-up: the engine starts in run 1)
        engine.next() // extra run
        #expect(engine.current.kind == .run)
        #expect(engine.current.round == 3)
    }

    @Test func scheduleTotals() {
        // G7: no walk after the last run.
        #expect(schedule.totalSeconds == 300 + 60 + 120 + 60 + 300)
        #expect(schedule.plannedSegments.map(\.kind) == [.warmUp, .run, .walk, .run, .coolDown])
    }

    @Test func formatting() {
        #expect(Format.clock(65) == "1:05")
        #expect(Format.clock(3725) == "1:02:05")
        #expect(Format.pace(secondsPerKm: 462) == "7:42")
        #expect(Format.pace(secondsPerKm: nil) == "–:––")
        #expect(Format.km(meters: 2340) == "2.34")
        #expect(Format.minutes(90) == "1:30 min")
        #expect(Format.minutes(120) == "2 min")
    }

    // MARK: F4 repeating cue

    @Test func remindsEveryIntervalAfterTargetUntilNext() {
        var engine = WorkoutEngine(schedule: schedule, reminderEvery: 6)
        engine.next() // -> run 1 (target 60)
        #expect(engine.tick(60) == [.targetReached(.run)])
        #expect(engine.tick(5) == [])
        #expect(engine.tick(1) == [.reminder(.run)])   // 66
        #expect(engine.tick(5.5) == [])
        #expect(engine.tick(0.5) == [.reminder(.run)]) // 72
        engine.next() // -> walk: reminders stop
        #expect(engine.tick(100) == [])
    }

    @Test func oneReminderPerTickEvenAfterALongGap() {
        var engine = WorkoutEngine(schedule: schedule, reminderEvery: 6)
        engine.next()
        _ = engine.tick(60)
        #expect(engine.tick(20) == [.reminder(.run)]) // 80: skipped ones are not replayed
        #expect(engine.tick(3) == [])                  // next one due at 86
        #expect(engine.tick(3) == [.reminder(.run)])
    }

    @Test func noRemindersWhilePaused() {
        var engine = WorkoutEngine(schedule: schedule, reminderEvery: 6)
        engine.next()
        _ = engine.tick(60)
        engine.pause()
        #expect(engine.tick(30) == [])
        engine.resume()
        #expect(engine.tick(6) == [.reminder(.run)])
    }

    @Test func noRemindersByDefault() {
        var engine = WorkoutEngine(schedule: schedule)
        engine.next()
        _ = engine.tick(60)
        #expect(engine.tick(30) == [])
    }
}

/// M2: the engine follows the blocks.
@Suite struct BlockEngineTests {
    private let mix = Schedule(name: "Mix", warmUp: 300, blocks: [
        .runWalk(rounds: 2, run: 300, walk: 120),
        .exercise(target: 300),
        .runWalk(rounds: 2, run: 480, walk: 180),
    ], coolDown: 300)

    private func walkThrough(_ engine: inout WorkoutEngine, steps: Int) -> [String] {
        var seen = ["\(engine.current.kind.rawValue)\(engine.current.round):\(engine.current.target)"]
        for _ in 0..<steps {
            engine.next()
            seen.append("\(engine.current.kind.rawValue)\(engine.current.round):\(engine.current.target)")
        }
        return seen
    }

    @Test func targetsComeFromEachBlock() {
        var engine = WorkoutEngine(schedule: mix)
        #expect(walkThrough(&engine, steps: 9) == [
            "warmUp0:300",
            "run1:300", "walk1:120", "run2:300",
            "exercise2:300",
            "run3:480", "walk3:180", "run4:480",
            // Extra rounds repeat the last run-walk block.
            "walk4:180", "run5:480",
        ])
        #expect(engine.extraRounds == 1)
    }

    @Test func upcomingPreviewsAcrossBlocks() {
        var engine = WorkoutEngine(schedule: mix)
        engine.next(); engine.next(); engine.next() // run 2
        #expect(engine.upcoming == PlannedSegment(kind: .exercise, round: 2, target: 300))
        engine.next() // exercise
        #expect(engine.upcoming == PlannedSegment(kind: .run, round: 3, target: 480))
        engine.beginCoolDown()
        #expect(engine.upcoming == nil)
    }

    @Test func blockProgress() {
        var engine = WorkoutEngine(schedule: mix)
        #expect(engine.blockProgress == nil) // warm-up
        engine.next()
        #expect(engine.blockProgress?.index == 0)
        engine.next(); engine.next(); engine.next() // exercise
        #expect(engine.blockProgress?.index == 1)
        engine.next() // run 3
        #expect(engine.blockProgress?.index == 2)
        #expect(engine.blockProgress?.count == 3)
        let single = WorkoutEngine(schedule: Schedule(name: "W", warmUp: 0, run: 60, walk: 60, rounds: 2, coolDown: 0))
        #expect(single.blockProgress == nil)
    }

    @Test func exerciseUsesTheSoftReminder() {
        var engine = WorkoutEngine(schedule: mix, reminderEvery: 6, softReminderEvery: 30)
        engine.next(); engine.next(); engine.next(); engine.next() // exercise, target 300
        #expect(engine.tick(300) == [.targetReached(.exercise)])
        #expect(engine.tick(6) == [])
        #expect(engine.tick(24) == [.reminder(.exercise)]) // 330
        engine.next() // run 3: back to 6 s
        _ = engine.tick(480)
        #expect(engine.tick(6) == [.reminder(.run)])
    }

    @Test func plusOneMinuteExtendsExerciseAndWaitsForTheNewTarget() {
        var engine = WorkoutEngine(schedule: mix, reminderEvery: 6, softReminderEvery: 30)
        engine.next(); engine.next(); engine.next(); engine.next() // exercise
        _ = engine.tick(200)
        engine.extendTarget()
        #expect(engine.current.target == 360)
        #expect(engine.tick(150) == [])                         // 350
        #expect(engine.tick(10) == [.targetReached(.exercise)]) // 360
    }

    @Test func plusOneMinuteWhenOverTargetCountsFromNow() {
        var engine = WorkoutEngine(schedule: mix, reminderEvery: 6, softReminderEvery: 30)
        engine.next(); engine.next(); engine.next(); engine.next()
        _ = engine.tick(340)
        engine.extendTarget()
        #expect(engine.current.target == 400)
        #expect(engine.tick(30) == []) // no reminders until the new target
        #expect(engine.tick(30) == [.targetReached(.exercise)])
    }

    @Test func plusOneMinuteExtendsTheCoolDown() {
        var engine = WorkoutEngine(schedule: mix, reminderEvery: 6)
        engine.next()
        engine.beginCoolDown()
        engine.extendTarget()
        #expect(engine.current.kind == .coolDown)
        #expect(engine.current.target == 360)
    }

    @Test func plusOneMinuteDoesNothingWhileRunning() {
        var engine = WorkoutEngine(schedule: mix)
        engine.next()
        engine.extendTarget()
        #expect(engine.current.target == 300)
    }

    @Test func exerciseIsRecordedAsOneSegment() {
        var engine = WorkoutEngine(schedule: mix)
        engine.next(); engine.next(); engine.next(); engine.next()
        _ = engine.tick(420)
        engine.next()
        #expect(engine.completed.last == SegmentRecord(kind: .exercise, round: 2, target: 300, actual: 420))
    }

    @Test func noWarmUpStartsWithTheFirstInterval() {
        let s = Schedule(name: "E", warmUp: 0, blocks: [.exercise(target: 120), .runWalk(rounds: 1, run: 60, walk: 0)], coolDown: 0)
        let engine = WorkoutEngine(schedule: s)
        #expect(engine.current.kind == .exercise)
    }

    @Test func defaultIntervals() {
        #expect(WorkoutEngine.reminderInterval == 6)
        #expect(WorkoutEngine.softReminderInterval == 30)
    }
}
