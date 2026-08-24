import Testing
import Foundation
import AppKit
@testable import PixelplaneCore

@Suite
struct PixelplaneCoreTests {

    // MARK: - Progress computation

    @Test func progressBeforeDepartureIsZero() {
        let departure = Date(timeIntervalSince1970: 1000)
        let arrival = Date(timeIntervalSince1970: 2000)
        let now = Date(timeIntervalSince1970: 500)
        #expect(flightProgress(now: now, departure: departure, arrival: arrival) == 0)
    }

    @Test func progressAtMidpointIsApproximatelyHalf() {
        let departure = Date(timeIntervalSince1970: 1000)
        let arrival = Date(timeIntervalSince1970: 2000)
        let now = Date(timeIntervalSince1970: 1500)
        let progress = flightProgress(now: now, departure: departure, arrival: arrival)
        #expect(abs(progress - 0.5) < 0.001)
    }

    @Test func progressAfterArrivalIsOne() {
        let departure = Date(timeIntervalSince1970: 1000)
        let arrival = Date(timeIntervalSince1970: 2000)
        let now = Date(timeIntervalSince1970: 5000)
        #expect(flightProgress(now: now, departure: departure, arrival: arrival) == 1)
    }

    // MARK: - Delay classification

    @Test func delayOfAtLeastFiveMinutesIsClassifiedDelayed() {
        let scheduled = Date(timeIntervalSince1970: 0)
        let estimated = scheduled.addingTimeInterval(5 * 60)
        let info = classifyDelay(scheduled: scheduled, revisedOrActual: estimated)
        #expect(info.isDelayed)
        #expect(info.minutes == 5)
    }

    @Test func largeDelayReportsCorrectMinuteCount() {
        let scheduled = Date(timeIntervalSince1970: 0)
        let estimated = scheduled.addingTimeInterval(42 * 60)
        let info = classifyDelay(scheduled: scheduled, revisedOrActual: estimated)
        #expect(info.isDelayed)
        #expect(info.minutes == 42)
    }

    @Test func withinFiveMinutesIsOnTime() {
        let scheduled = Date(timeIntervalSince1970: 0)
        let estimated = scheduled.addingTimeInterval(4 * 60)
        let info = classifyDelay(scheduled: scheduled, revisedOrActual: estimated)
        #expect(!info.isDelayed)
        #expect(info.minutes == 4)
    }

    @Test func earlyIsOnTime() {
        let scheduled = Date(timeIntervalSince1970: 0)
        let estimated = scheduled.addingTimeInterval(-10 * 60)
        let info = classifyDelay(scheduled: scheduled, revisedOrActual: estimated)
        #expect(!info.isDelayed)
        #expect(info.minutes == -10)
    }

    // MARK: - API JSON decoding, against a fixture matching the real response shape
    // (verified against https://doc.aerodatabox.com/docs/openapi-rapidapi-v1.json,
    // components.schemas.FlightContract — see AeroDataBoxClient.swift)

    private func fixtureData() throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../Fixtures/flight-status-response.json")
            .standardizedFileURL
        return try Data(contentsOf: url)
    }

    @Test func decodesFixtureIntoFlightContracts() throws {
        let data = try fixtureData()
        let flights = try JSONDecoder().decode([FlightContract].self, from: data)
        #expect(flights.count == 1)
        let flight = flights[0]
        #expect(flight.number == "DL 1234")
        #expect(flight.status == .enRoute)
        #expect(flight.departure.airport.iata == "MCO")
        #expect(flight.arrival.airport.iata == "ATL")
        #expect(flight.departure.scheduledTime?.local == "2026-08-23T14:00:00+04:00")
        #expect(flight.departure.revisedTime?.local == "2026-08-23T14:20:00+04:00")
    }

    @Test func decodedFixtureProducesDelayedChipFromRealTimestamps() throws {
        let data = try fixtureData()
        let flights = try JSONDecoder().decode([FlightContract].self, from: data)
        let flight = try #require(selectLeg(from: flights, trackedDateLocal: "2026-08-23"))
        // status is EnRoute in the fixture, so the chip reflects flight
        // progress, not the pre-departure delay path in statusChip(for:).
        #expect(statusChip(for: flight) == .enRoute)
        let scheduled = try #require(flight.departure.scheduledTime?.utcDate)
        let revised = try #require(flight.departure.revisedTime?.utcDate)
        let delay = classifyDelay(scheduled: scheduled, revisedOrActual: revised)
        #expect(delay.isDelayed)
        #expect(delay.minutes == 20)
    }

    @Test func selectLegPrefersMatchingScheduledDate() throws {
        let data = try fixtureData()
        let flights = try JSONDecoder().decode([FlightContract].self, from: data)
        let match = selectLeg(from: flights, trackedDateLocal: "2026-08-23")
        #expect(match?.number == "DL 1234")
        // No leg matches an unrelated date: falls back to the first leg.
        let fallback = selectLeg(from: flights, trackedDateLocal: "1999-01-01")
        #expect(fallback?.number == "DL 1234")
    }

    // MARK: - localHHmm extraction (used by FlightDisplayState for the
    // "airport's local time" requirement)

    @Test func localHHmmReadsWallClockDirectlyFromTheString() {
        let dt = DateTimeContract(utc: "2026-08-23T18:00:00Z", local: "2026-08-23T14:00:00+04:00")
        #expect(dt.localHHmm == "14:00")
    }

    // MARK: - Real-response date format regression (2026-08-24)
    //
    // The live AeroDataBox response uses "yyyy-MM-dd HH:mmZ"/"±HH:mm" (space
    // separator, no seconds) — NOT the `T`-separated ISO8601 the OpenAPI
    // spec's bare `format: date-time` implied. A parse failure on this
    // format used to fall through to a `?? now` default, which made a
    // flight departing the next morning look permanently "departing right
    // now" and poll every 5 minutes all night. These tests pin the real
    // shape so that regression can't come back silently.

    @Test func utcDateParsesTheRealSpaceSeparatedFormat() throws {
        let dt = DateTimeContract(utc: "2026-08-24 12:25Z", local: "2026-08-24 08:25-04:00")
        let parsed = try #require(dt.utcDate)
        let expected = try #require(FlightDateParsing.spaceSeparatedNoSeconds.date(from: "2026-08-24 12:25Z"))
        #expect(parsed == expected)
    }

    @Test func localHHmmReadsTheRealSpaceSeparatedFormat() {
        let dt = DateTimeContract(utc: "2026-08-24 12:25Z", local: "2026-08-24 08:25-04:00")
        #expect(dt.localHHmm == "08:25")
    }

    @Test func activeWindowTimesIsNilRatherThanFabricatingNowWhenUnparseable() {
        let flight = FlightContract(
            number: "x", status: .expected,
            departure: .init(airport: .init(icao: nil, iata: "AAA", name: nil, timeZone: nil), scheduledTime: .init(utc: "not-a-date", local: nil), revisedTime: nil),
            arrival: .init(airport: .init(icao: nil, iata: "BBB", name: nil, timeZone: nil), scheduledTime: nil, revisedTime: nil)
        )
        #expect(flight.activeWindowTimes == nil)
    }

    @Test func activeWindowTimesParsesARealFarFutureDepartureAsNotActiveTonight() throws {
        // Mirrors the actual DL2569 cached response: departs tomorrow
        // morning, fetched the night before. Must NOT read as active.
        let flight = FlightContract(
            number: "DL 2569", status: .expected,
            departure: .init(airport: .init(icao: "KJAX", iata: "JAX", name: nil, timeZone: "America/New_York"), scheduledTime: .init(utc: "2026-08-24 12:25Z", local: "2026-08-24 08:25-04:00"), revisedTime: nil),
            arrival: .init(airport: .init(icao: "KATL", iata: "ATL", name: nil, timeZone: "America/New_York"), scheduledTime: .init(utc: "2026-08-24 13:42Z", local: "2026-08-24 09:42-04:00"), revisedTime: nil)
        )
        let (departure, arrival) = try #require(flight.activeWindowTimes)
        // "Now" = the night before, ~8 hours before departure.
        let now = departure.addingTimeInterval(-8 * 60 * 60)
        #expect(!PollScheduler.isActive(now: now, scheduledDeparture: departure, revisedOrEstimatedArrival: arrival))
    }

    // MARK: - Flight queue (added for the full-desktop-overlay + queue spec)

    @Test func reconcileQueueAddsOnlyNewConfigEntries() {
        let existing = [QueuedFlight(designator: "DL1178", date: "2026-08-24")]
        let fromConfig = [
            QueuedFlight(designator: "DL1178", date: "2026-08-24"), // dup, case differs on designator
            QueuedFlight(designator: "dl5986", date: "2026-08-28"),
        ]
        let merged = reconcileQueue(existing: existing, fromConfig: fromConfig)
        #expect(merged.count == 2)
        #expect(merged.contains { $0.designator == "dl5986" && $0.date == "2026-08-28" })
    }

    @Test func pruneLandedFlightsDropsOnlyPastPostArrivalWindow() {
        let now = Date()
        let stillWithinGrace = QueuedFlight(designator: "DL1", date: "2026-08-23")
        let longLanded = QueuedFlight(designator: "DL2", date: "2026-08-23")
        let neverFetched = QueuedFlight(designator: "DL3", date: "2026-08-23")

        func contract(arrival: Date) -> FlightContract {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime]
            let s = iso.string(from: arrival)
            return FlightContract(
                number: "x", status: .arrived,
                departure: .init(airport: .init(icao: nil, iata: "AAA", name: nil, timeZone: nil), scheduledTime: nil, revisedTime: nil),
                arrival: .init(airport: .init(icao: nil, iata: "BBB", name: nil, timeZone: nil), scheduledTime: .init(utc: s, local: s), revisedTime: nil)
            )
        }

        let cache: [String: FlightContract] = [
            queueKey(stillWithinGrace): contract(arrival: now.addingTimeInterval(-10 * 60)), // landed 10 min ago, within 30min grace
            queueKey(longLanded): contract(arrival: now.addingTimeInterval(-60 * 60)), // landed an hour ago
        ]

        let survivors = pruneLandedFlights(queue: [stillWithinGrace, longLanded, neverFetched], now: now, cachedByKey: cache)
        #expect(survivors.contains(stillWithinGrace))
        #expect(survivors.contains(neverFetched), "no cached data yet -> never pruned")
        #expect(!survivors.contains(longLanded))
    }

    @Test func selectFromQueuePrefersEarliestDateWhenNoneActive() {
        let later = QueuedFlight(designator: "DL2", date: "2026-09-01")
        let sooner = QueuedFlight(designator: "DL1", date: "2026-08-24")
        let selection = selectFromQueue(queue: [later, sooner], now: Date(), cachedByKey: [:])
        #expect(selection == .selected(sooner))
    }

    // MARK: - Prune/active-window prefer runwayTime (DL176 fix, 2026-08-24)
    //
    // AeroDataBox can leave `revisedTime` pointing at a pre-landing estimate
    // even after the flight has actually landed. Both activeWindowTimes and
    // pruneLandedFlights must prefer `runwayTime` (the real touchdown) when
    // it's present, or a flight that landed early keeps polling/queued long
    // past its true arrival + 30min.

    @Test func pruneLandedFlightsPrefersRunwayTimeOverStaleRevisedEstimate() {
        let now = Date()
        let flight = QueuedFlight(designator: "DL176", date: "2026-08-23")
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        // revisedTime still says arrival is 20 min in the future (a stale
        // pre-landing estimate); runwayTime says it actually touched down an
        // hour ago. Only honoring runwayTime prunes this.
        let staleRevised = iso.string(from: now.addingTimeInterval(20 * 60))
        let actualTouchdown = iso.string(from: now.addingTimeInterval(-60 * 60))
        let cached = FlightContract(
            number: "DL176", status: .arrived,
            departure: .init(airport: .init(icao: nil, iata: "AAA", name: nil, timeZone: nil), scheduledTime: nil, revisedTime: nil),
            arrival: .init(
                airport: .init(icao: nil, iata: "BBB", name: nil, timeZone: nil),
                scheduledTime: nil,
                revisedTime: .init(utc: staleRevised, local: staleRevised),
                runwayTime: .init(utc: actualTouchdown, local: actualTouchdown)
            )
        )
        let survivors = pruneLandedFlights(queue: [flight], now: now, cachedByKey: [queueKey(flight): cached])
        #expect(survivors.isEmpty, "runwayTime proves this landed over an hour ago, past the 30min grace")
    }

    @Test func activeWindowTimesPrefersRunwayTimeForArrival() throws {
        let departure = Date(timeIntervalSince1970: 0)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let staleRevised = iso.string(from: departure.addingTimeInterval(3 * 60 * 60))
        let actualTouchdown = iso.string(from: departure.addingTimeInterval(90 * 60))
        let flight = FlightContract(
            number: "DL176", status: .arrived,
            departure: .init(airport: .init(icao: nil, iata: "AAA", name: nil, timeZone: nil), scheduledTime: .init(utc: iso.string(from: departure), local: nil), revisedTime: nil),
            arrival: .init(
                airport: .init(icao: nil, iata: "BBB", name: nil, timeZone: nil),
                scheduledTime: nil,
                revisedTime: .init(utc: staleRevised, local: staleRevised),
                runwayTime: .init(utc: actualTouchdown, local: actualTouchdown)
            )
        )
        let (_, arrival) = try #require(flight.activeWindowTimes)
        #expect(arrival == departure.addingTimeInterval(90 * 60))
    }

    // MARK: - Flyby scheduling (ambient/flyby presentation, 2026-08-24)

    @Test func flybyIsDueOnFirstObservation() {
        #expect(FlybyScheduler.isDue(now: Date(), lastFlyby: nil, interval: FlybyInterval.fifteen.seconds))
    }

    @Test func flybyNotDueBeforeIntervalElapses() {
        let now = Date()
        let interval = FlybyInterval.fifteen.seconds!
        let lastFlyby = now.addingTimeInterval(-interval + 60)
        #expect(!FlybyScheduler.isDue(now: now, lastFlyby: lastFlyby, interval: interval))
    }

    @Test func flybyDueAfterIntervalElapses() {
        let now = Date()
        let interval = FlybyInterval.fifteen.seconds!
        let lastFlyby = now.addingTimeInterval(-interval - 1)
        #expect(FlybyScheduler.isDue(now: now, lastFlyby: lastFlyby, interval: interval))
    }

    // MARK: - Flyby interval selection (2026-08-25 spec: "Flyby" submenu)

    @Test func flybyIntervalSecondsMatchesEachDisplayedOption() {
        // Expected values are explicitly TimeInterval? here (not inline
        // integer literals in the #expect calls below): the macro's
        // expression-capturing evaluates each side somewhat independently
        // for its diff output, and an inline `5 * 60` on the right of
        // `Optional<Double> ==` can get typed as Int in that separate
        // capture even though the combined expression type-checks as
        // Double — a real false failure observed while writing this test.
        let expectations: [(FlybyInterval, TimeInterval?)] = [
            (.five, 300), (.fifteen, 900), (.thirty, 1800), (.sixty, 3600), (.off, nil),
        ]
        for (interval, expectedSeconds) in expectations {
            #expect(interval.seconds == expectedSeconds)
        }
    }

    @Test func flybyNeverDueWhenIntervalIsOffEvenOnFirstObservation() {
        // "Off" must win outright, even for the "never happened yet" case
        // that would otherwise read as due.
        #expect(!FlybyScheduler.isDue(now: Date(), lastFlyby: nil, interval: FlybyInterval.off.seconds))
    }

    @Test func flybyNeverDueWhenIntervalIsOffNoMatterHowLongSinceLastFlyby() {
        let now = Date()
        let lastFlyby = now.addingTimeInterval(-10_000_000)
        #expect(!FlybyScheduler.isDue(now: now, lastFlyby: lastFlyby, interval: FlybyInterval.off.seconds))
    }

    @Test func flybyDueAfterAShorterConfiguredInterval() {
        let now = Date()
        let lastFlyby = now.addingTimeInterval(-FlybyInterval.five.seconds! - 1)
        // Due at the 5-minute mark, even though it wouldn't be due yet
        // under the old fixed 15-minute constant this replaces.
        #expect(FlybyScheduler.isDue(now: now, lastFlyby: lastFlyby, interval: FlybyInterval.five.seconds))
    }

    @Test func chipChangeDoesNotTriggerOnFirstObservation() {
        #expect(!chipChangeTriggersFlyby(previous: nil, current: .onTime))
    }

    @Test func chipChangeDoesNotTriggerWhenUnchanged() {
        #expect(!chipChangeTriggersFlyby(previous: .enRoute, current: .enRoute))
    }

    @Test func chipChangeTriggersOnOnTimeToDelayed() {
        #expect(chipChangeTriggersFlyby(previous: .onTime, current: .delayed(minutes: 12)))
    }

    @Test func chipChangeTriggersOnDelayMinutesIncrease() {
        #expect(chipChangeTriggersFlyby(previous: .delayed(minutes: 5), current: .delayed(minutes: 10)))
    }

    @Test func chipChangeTriggersOnDepartedAndLanded() {
        #expect(chipChangeTriggersFlyby(previous: .boarding, current: .departed))
        #expect(chipChangeTriggersFlyby(previous: .enRoute, current: .landed))
    }

    // MARK: - Flyby re-entrancy (2026-08-24 crash investigation, pid 23670)
    //
    // The crash itself was a CoreText font-churn issue (see
    // PixelFlightView's ambientLabelFont/flybyLabelFont comment), not a
    // re-entrancy bug — the log showed each flyby's began/ended pair was
    // already cleanly sequential. These tests cover the re-entrancy policy
    // anyway, hardened and centralized as part of the same investigation.

    @Test func flybyShouldStartWhenNoneRunning() {
        #expect(shouldStartFlyby(isAlreadyRunning: false))
    }

    @Test func flybyShouldNotStartWhenOneAlreadyRunning() {
        #expect(!shouldStartFlyby(isAlreadyRunning: true))
    }

    /// End-to-end rapid-double-trigger check against a real FlybyDriver:
    /// calling triggerNow() twice back-to-back (simulating two triggers
    /// arriving before the first sweep finishes, the scenario the crash
    /// investigation asked to guard against) must not crash and must leave
    /// the overlay in one consistent state, not toggling or double-raising.
    @MainActor
    @Test func rapidDoubleTriggerDoesNotCrashOrLeaveInconsistentState() {
        let view = PixelFlightView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let panel = OverlayPanel(view: view)
        let driver = FlybyDriver(panel: panel, view: view)

        let flight = FlightDisplayState(
            flightNumber: "DL1",
            origin: .init(code: "AAA", scheduledHHmm: "10:00", revisedHHmm: nil),
            destination: .init(code: "BBB", scheduledHHmm: "12:00", revisedHHmm: nil),
            progress: 0.5,
            chip: .enRoute,
            isStale: false
        )
        driver.update(state: .flying(flight)) // activates, no flyby yet (first observation)
        driver.triggerNow()
        #expect(panel.level == OverlayPanel.flybyLevel, "first trigger should raise the overlay")

        // Second trigger while the first sweep is still in progress.
        driver.triggerNow()
        driver.update(state: .flying(flight))
        driver.update(state: .flying(flight))

        #expect(panel.level == OverlayPanel.flybyLevel, "still mid-sweep, still raised — not corrupted by the extra triggers")
    }

    // MARK: - Flight phase selection (2026-08-24 runway-scene spec)
    //
    // This is the logic that can silently misfire (wrong scene, wrong
    // side, animation that never plays), so it's covered directly against
    // synthetic times rather than only indirectly through rendering.

    private static let d = Date(timeIntervalSince1970: 1_000_000) // arbitrary fixed departure
    private static let a = d.addingTimeInterval(2 * 60 * 60) // 2h flight

    @Test func phaseIsPreDepartureLongBeforeDeparture() {
        let now = Self.d.addingTimeInterval(-3 * 60 * 60)
        #expect(flightPhase(now: now, departure: Self.d, arrival: Self.a, status: .expected) == .preDeparture)
    }

    @Test func phaseIsPreDepartureRightUpToTheInstantOfDeparture() {
        let now = Self.d.addingTimeInterval(-1)
        #expect(flightPhase(now: now, departure: Self.d, arrival: Self.a, status: .expected) == .preDeparture)
    }

    @Test func phaseIsTakeoffAtTheInstantOfDeparture() {
        #expect(flightPhase(now: Self.d, departure: Self.d, arrival: Self.a, status: .departed) == .takeoff)
    }

    @Test func phaseIsTakeoffJustBeforeTakeoffDurationElapses() {
        let now = Self.d.addingTimeInterval(RunwayScene.takeoffDuration - 1)
        #expect(flightPhase(now: now, departure: Self.d, arrival: Self.a, status: .enRoute) == .takeoff)
    }

    @Test func phaseIsCruiseRightAfterTakeoffDurationElapses() {
        let now = Self.d.addingTimeInterval(RunwayScene.takeoffDuration + 1)
        #expect(flightPhase(now: now, departure: Self.d, arrival: Self.a, status: .enRoute) == .cruise)
    }

    @Test func phaseIsCruiseAtTheMidpoint() {
        let now = Self.d.addingTimeInterval((Self.a.timeIntervalSince(Self.d)) / 2)
        #expect(flightPhase(now: now, departure: Self.d, arrival: Self.a, status: .enRoute) == .cruise)
    }

    @Test func phaseIsLandingRightAsTheWindowOpens() {
        let now = Self.a.addingTimeInterval(-RunwayScene.landingWindow + 1)
        #expect(flightPhase(now: now, departure: Self.d, arrival: Self.a, status: .enRoute) == .landing)
    }

    @Test func phaseIsCruiseJustBeforeTheLandingWindowOpens() {
        let now = Self.a.addingTimeInterval(-RunwayScene.landingWindow - 1)
        #expect(flightPhase(now: now, departure: Self.d, arrival: Self.a, status: .enRoute) == .cruise)
    }

    @Test func phaseIsLandingOnApproachingStatusEvenOutsideTheTimeWindow() {
        // An early/ahead-of-schedule approach: status says approaching well
        // before the normal 10-minute time window would trigger it.
        let now = Self.a.addingTimeInterval(-45 * 60)
        #expect(flightPhase(now: now, departure: Self.d, arrival: Self.a, status: .approaching) == .landing)
    }

    @Test func phaseIsLandedOnArrivedStatusEvenBeforeTheArrivalAnchor() {
        // Landed early relative to a stale estimate: status is the
        // stronger signal and wins outright.
        let now = Self.a.addingTimeInterval(-5 * 60)
        #expect(flightPhase(now: now, departure: Self.d, arrival: Self.a, status: .arrived) == .landed)
    }

    @Test func phaseIsLandedOncePastTheArrivalAnchorRegardlessOfStatus() {
        let now = Self.a.addingTimeInterval(60)
        #expect(flightPhase(now: now, departure: Self.d, arrival: Self.a, status: .enRoute) == .landed)
    }

    @Test func phaseTreatsAirborneStatusAsAlreadyDepartedDespiteAStaleDepartureAnchor() {
        // scheduledTime (the only anchor we had) says departure is still
        // 20 minutes out, but the API already reports EnRoute — trust the
        // status, don't show a parked plane for an airborne flight.
        let now = Self.d.addingTimeInterval(-20 * 60)
        #expect(flightPhase(now: now, departure: Self.d, arrival: Self.a, status: .enRoute) == .takeoff)
    }

    @Test func phaseIsPreDepartureBeforeDepartureWithNoAirborneStatusSignal() {
        let now = Self.d.addingTimeInterval(-20 * 60)
        #expect(flightPhase(now: now, departure: Self.d, arrival: Self.a, status: .checkIn) == .preDeparture)
    }

    // MARK: - Cruise vertical profile (2026-08-24 vertical-profile spec)

    @Test func cruiseAltitudeFractionIsZeroAtProgressZero() {
        #expect(CruiseVerticalProfile.altitudeFraction(progress: 0) == 0)
    }

    @Test func cruiseAltitudeFractionIsFullPartwayThroughTheClimb() {
        let fraction = CruiseVerticalProfile.altitudeFraction(progress: CruiseVerticalProfile.climbFraction / 2)
        #expect(abs(fraction - 0.5) < 0.001)
    }

    @Test func cruiseAltitudeFractionIsOneJustAfterTheClimbWindow() {
        #expect(CruiseVerticalProfile.altitudeFraction(progress: CruiseVerticalProfile.climbFraction + 0.01) == 1)
    }

    @Test func cruiseAltitudeFractionIsOneAtTheMidpoint() {
        #expect(CruiseVerticalProfile.altitudeFraction(progress: 0.5) == 1)
    }

    @Test func cruiseAltitudeFractionIsOneJustBeforeTheDescentWindow() {
        #expect(CruiseVerticalProfile.altitudeFraction(progress: 1 - CruiseVerticalProfile.climbFraction - 0.01) == 1)
    }

    @Test func cruiseAltitudeFractionIsZeroAtProgressOne() {
        #expect(CruiseVerticalProfile.altitudeFraction(progress: 1) == 0)
    }

    @Test func cruiseAltitudeFractionIsSymmetricPartwayThroughTheDescent() {
        let progress = 1 - CruiseVerticalProfile.climbFraction / 2
        let fraction = CruiseVerticalProfile.altitudeFraction(progress: progress)
        #expect(abs(fraction - 0.5) < 0.001)
    }

    // MARK: - Sprite pose selection (2026-08-24 vertical-profile spec)
    //
    // The user's explicit aesthetic rule is that nose-down is NEVER shown
    // (looks morbid) — enforced structurally by SpritePose having no
    // `.descent` case, so every one of these assertions is also, by
    // construction, proof the descent pose can never be selected.

    @Test func poseIsLevelAtPreDeparture() {
        #expect(spritePose(phase: .preDeparture, progress: 0, subPhaseProgress: 0) == .level)
    }

    @Test func poseIsLevelDuringTakeoffRoll() {
        let justBeforeRollEnd = RunwayScene.takeoffRollFraction - 0.01
        #expect(spritePose(phase: .takeoff, progress: 0, subPhaseProgress: justBeforeRollEnd) == .level)
    }

    @Test func poseIsLevelExactlyAtTheRollEndBoundary() {
        #expect(spritePose(phase: .takeoff, progress: 0, subPhaseProgress: RunwayScene.takeoffRollFraction) == .level)
    }

    @Test func poseIsClimbDuringTakeoffClimbOut() {
        let justAfterRollEnd = RunwayScene.takeoffRollFraction + 0.01
        #expect(spritePose(phase: .takeoff, progress: 0, subPhaseProgress: justAfterRollEnd) == .climb)
    }

    @Test func poseIsClimbDuringTheCruiseCrossingsClimbingSegment() {
        let midClimb = CruiseVerticalProfile.climbFraction / 2
        #expect(spritePose(phase: .cruise, progress: midClimb, subPhaseProgress: 0) == .climb)
    }

    @Test func poseIsLevelAtCruiseMidpoint() {
        #expect(spritePose(phase: .cruise, progress: 0.5, subPhaseProgress: 0) == .level)
    }

    @Test func poseIsLevelDuringTheCruiseCrossingsDescendingSegmentNotDescent() {
        let midDescent = 1 - CruiseVerticalProfile.climbFraction / 2
        #expect(spritePose(phase: .cruise, progress: midDescent, subPhaseProgress: 0) == .level)
    }

    @Test func poseIsLevelDuringLandingApproachBeforeTheFlare() {
        let justBeforeFlare = RunwayScene.landingFlareFraction - 0.01
        #expect(spritePose(phase: .landing, progress: 0, subPhaseProgress: justBeforeFlare) == .level)
    }

    @Test func poseIsClimbAtTheFlareBoundary() {
        #expect(spritePose(phase: .landing, progress: 0, subPhaseProgress: RunwayScene.landingFlareFraction) == .climb)
    }

    @Test func poseIsClimbAtTouchdown() {
        #expect(spritePose(phase: .landing, progress: 0, subPhaseProgress: 1) == .climb)
    }

    @Test func poseIsLevelAtLanded() {
        #expect(spritePose(phase: .landed, progress: 1, subPhaseProgress: 0) == .level)
    }

    // MARK: - Phase-based status label (2026-08-24 phase-vocabulary spec)

    @Test func labelIsAtGateBeforeDeparture() {
        #expect(phaseLabel(phase: .preDeparture, chip: .onTime) == "AT GATE")
    }

    @Test func labelIsAtGateAfterArrival() {
        #expect(phaseLabel(phase: .landed, chip: .landed) == "AT GATE")
    }

    @Test func labelIsTakingOffDuringTakeoffPhase() {
        #expect(phaseLabel(phase: .takeoff, chip: .departed) == "TAKING OFF")
    }

    @Test func labelIsEnRouteDuringCruise() {
        #expect(phaseLabel(phase: .cruise, chip: .enRoute) == "EN ROUTE")
    }

    @Test func labelIsLandingDuringLandingPhase() {
        #expect(phaseLabel(phase: .landing, chip: .enRoute) == "LANDING")
    }

    @Test func labelAppendsDelaySuffixInsteadOfReplacingTheBaseText() {
        #expect(phaseLabel(phase: .cruise, chip: .delayed(minutes: 15)) == "EN ROUTE +15M")
    }

    @Test func labelHasNoSuffixWhenNotDelayed() {
        #expect(phaseLabel(phase: .cruise, chip: .onTime) == "EN ROUTE")
    }

    @Test func labelIsCancelledRegardlessOfPhase() {
        #expect(phaseLabel(phase: .cruise, chip: .cancelled) == "CANCELLED")
        #expect(phaseLabel(phase: .preDeparture, chip: .cancelled) == "CANCELLED")
    }

    // MARK: - On-screen bounds (2026-08-24 clipping-fix pass)
    //
    // A review of the six verification screenshots found the departure
    // tower's code board half off the left screen edge, the arrival
    // tower's clipped on the right, and the takeoff label starting
    // off-screen. These pin every ground-state rect (plane parked/
    // touchdown position, the runway box itself, the tower's code board,
    // and the label) inside [0, boundsWidth] at both screen edges, across
    // a couple of plausible screen widths — not just the 1440pt one the
    // screenshots happened to use.

    private static let testSpriteWidthPx: CGFloat = 192 // both sprite liveries are 192pt wide
    private static let testScreenWidths: [CGFloat] = [1440, 1024, 800]

    @MainActor
    @Test func groundOriginXStaysFullyOnScreenAtBothEdges() {
        for width in Self.testScreenWidths {
            for side in [PixelFlightView.RunwaySide.left, .right] {
                let originX = PixelFlightView.groundOriginX(side: side, boundsWidth: width, spriteWidthPx: Self.testSpriteWidthPx)
                #expect(originX >= 0, "\(side) at width \(width): plane origin is off the left edge")
                #expect(originX + Self.testSpriteWidthPx <= width, "\(side) at width \(width): plane extends past the right edge")
            }
        }
    }

    @MainActor
    @Test func runwaySceneStaysFullyOnScreenAtBothEdges() {
        for width in Self.testScreenWidths {
            for side in [PixelFlightView.RunwaySide.left, .right] {
                let range = PixelFlightView.runwaySceneXRange(side: side, boundsWidth: width)
                #expect(range.lowerBound >= 0, "\(side) at width \(width): runway box starts off the left edge")
                #expect(range.upperBound <= width, "\(side) at width \(width): runway box extends past the right edge")
            }
        }
    }

    @MainActor
    @Test func towerSignBoardStaysFullyOnScreenAtBothEdges() {
        // The regression this guards: the departure tower's sign used to
        // span roughly [-13, 31] at a 1440pt-wide screen — well off the
        // left edge.
        for width in Self.testScreenWidths {
            for side in [PixelFlightView.RunwaySide.left, .right] {
                let range = PixelFlightView.towerSignXRange(side: side, boundsWidth: width)
                #expect(range.lowerBound >= 0, "\(side) at width \(width): tower sign starts off the left edge")
                #expect(range.upperBound <= width, "\(side) at width \(width): tower sign extends past the right edge")
            }
        }
    }

    @MainActor
    @Test func labelClampsOnScreenEvenWhenRawPositionIsOffLeftEdge() {
        // Mirrors the takeoff-climb regression: as the plane climbs out
        // toward its off-screen-left cruise entry point, the raw
        // plane-centered x goes negative.
        let x = PixelFlightView.clampedLabelX(rawX: -220, labelWidth: 260, boundsWidth: 1440)
        #expect(x >= 0)
        #expect(x + 260 <= 1440)
    }

    @MainActor
    @Test func labelClampsOnScreenEvenWhenRawPositionIsOffRightEdge() {
        let x = PixelFlightView.clampedLabelX(rawX: 1300, labelWidth: 260, boundsWidth: 1440)
        #expect(x >= 0)
        #expect(x + 260 <= 1440)
    }

    @MainActor
    @Test func labelClampStaysOnScreenAcrossScreenWidths() {
        for width in Self.testScreenWidths {
            for rawX: CGFloat in [-300, 0, width / 2, width + 50] {
                let x = PixelFlightView.clampedLabelX(rawX: rawX, labelWidth: 260, boundsWidth: width)
                #expect(x >= 0, "width \(width), rawX \(rawX): label starts off the left edge")
                #expect(x + 260 <= width, "width \(width), rawX \(rawX): label extends past the right edge")
            }
        }
    }

    @MainActor
    @Test func labelBelowGrassSitsClearOfTheGrassStripWithTheFixedGap() {
        // Guards the "never overlapping scene pixels" rule: the label's
        // top edge (grassBottomY - gap - textHeight, i.e. its lowest-Y
        // extent... rather, its highest point since text is drawn upward
        // from its origin) must stay strictly below grassBottomY.
        let flightPathY: CGFloat = 700
        let grassBottomY = PixelFlightView.grassBottomY(flightPathY: flightPathY)
        let labelHeight: CGFloat = 18
        let labelY = max(0, grassBottomY - PixelFlightView.labelSceneGap - labelHeight) // mirrors drawLabel's own formula
        #expect(labelY + labelHeight <= grassBottomY, "label's top edge reaches into the grass strip")
    }

    // MARK: - Altitude fraction migration (2026-08-25 drag-to-place spec)
    //
    // A wrong mapping here would silently relocate whatever position
    // someone had already dialed in with the old High/Middle/Low picker,
    // so each of the three old stops gets pinned individually.

    @Test func migratesHighToItsExactOldFraction() {
        #expect(migrateAltitudeFraction(storedRawValue: "high") == 0.13)
    }

    @Test func migratesMiddleToItsExactOldFraction() {
        #expect(migrateAltitudeFraction(storedRawValue: "middle") == 0.5)
    }

    @Test func migratesLowToItsExactOldFraction() {
        #expect(migrateAltitudeFraction(storedRawValue: "low") == 0.85)
    }

    @Test func migratesNilToTheDefaultFraction() {
        // Nothing was ever stored (fresh install, or upgrading from before
        // the altitude picker existed at all) — same default the old enum
        // used for "never set."
        #expect(migrateAltitudeFraction(storedRawValue: nil) == 0.13)
    }

    @Test func migratesAnUnrecognizedValueToTheDefaultFraction() {
        #expect(migrateAltitudeFraction(storedRawValue: "garbage") == 0.13)
    }

    // MARK: - Background-plane rendering predicate (2026-08-25 spec)

    @Test func ambientPlaneRendersWhenBackgroundEnabledAndNotFlying() {
        #expect(shouldRenderAmbientPlane(backgroundPlaneEnabled: true, isFlyby: false))
    }

    @Test func ambientPlaneHiddenWhenBackgroundDisabledAndNotFlying() {
        #expect(!shouldRenderAmbientPlane(backgroundPlaneEnabled: false, isFlyby: false))
    }

    @Test func flybyStillRendersWhenBackgroundDisabled() {
        // The toggle only gates the AMBIENT path — a flyby always shows
        // the full sweep regardless of this setting.
        #expect(shouldRenderAmbientPlane(backgroundPlaneEnabled: false, isFlyby: true))
    }

    @Test func flybyStillRendersWhenBackgroundEnabledToo() {
        #expect(shouldRenderAmbientPlane(backgroundPlaneEnabled: true, isFlyby: true))
    }

    // MARK: - "Move Plane" drag re-lock invariant (2026-08-25 spec)
    //
    // Click-through is a hard invariant of this app: the overlay must
    // never stay interactive indefinitely. These pin the pure timeout
    // predicate MovePlaneController's Timer enforces by construction.

    @MainActor
    @Test func moveModeDoesNotReLockBeforeTheTimeoutElapses() {
        #expect(!moveModeShouldReLock(secondsSinceLastInteraction: MovePlaneController.interactionTimeout - 1, timeout: MovePlaneController.interactionTimeout))
    }

    @MainActor
    @Test func moveModeReLocksExactlyAtTheTimeout() {
        #expect(moveModeShouldReLock(secondsSinceLastInteraction: MovePlaneController.interactionTimeout, timeout: MovePlaneController.interactionTimeout))
    }

    @MainActor
    @Test func moveModeReLocksWellPastTheTimeout() {
        #expect(moveModeShouldReLock(secondsSinceLastInteraction: MovePlaneController.interactionTimeout + 120, timeout: MovePlaneController.interactionTimeout))
    }

    // MARK: - Control button menu shape (2026-08-25 consolidation pass)
    //
    // Refresh Now, the Flyby interval submenu, and the Background Plane
    // toggle moved to FlightsWindow's settings strip; the menu itself
    // should be exactly these four items, in this order, and nothing else.

    @MainActor
    @Test func controlButtonMenuIsExactlyFourItems() {
        #expect(ControlButtonView.itemTitles.count == 4)
    }

    @MainActor
    @Test func controlButtonMenuTitlesMatchTheConsolidatedSpec() {
        #expect(ControlButtonView.itemTitles == ["Flights & Settings\u{2026}", "Flyby Now", "Move Plane", "Quit"])
    }

    @MainActor
    @Test func controlButtonMenuNoLongerListsTheMovedItems() {
        let titles = Set(ControlButtonView.itemTitles)
        #expect(!titles.contains("Refresh Now"))
        #expect(!titles.contains("Flyby"))
        #expect(!titles.contains("Background Plane"))
    }

    // MARK: - FlightsWindow height derivation (2026-08-25 fix)
    //
    // Not a pinned pixel value — the whole point of this fix is that the
    // height comes FROM the layout instead of a hand-picked constant that
    // drifts out of sync with it, so hardcoding an exact expectation here
    // would just reintroduce the same problem one level up. This pins the
    // observable regression instead: the settings strip landed and the
    // window didn't grow to fit it (compact content, way under the old
    // guesses), and the fix didn't collapse it to near-zero either.

    @MainActor
    @Test func flightsWindowHeightIsDerivedNotOvershotLikeTheOldFixedGuesses() {
        let window = FlightsWindow()
        let height = window.window?.frame.height ?? 0
        #expect(height > 200, "window collapsed near zero — fittingSize likely measured before layout completed")
        #expect(height < 430, "window still at (or past) the old fixed guess that left a dead band below the settings strip")
    }
}
