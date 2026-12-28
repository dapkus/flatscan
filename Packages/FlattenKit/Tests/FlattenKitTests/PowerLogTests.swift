import XCTest
@testable import FlattenKit

final class PowerLogTests: XCTestCase {
    private func session(level: Double? = 0.80, state: String = "unplugged", thermal: String = "nominal") -> PowerSession {
        PowerSession(openedAt: 1_766_900_000, now: 100, batteryLevel: level, batteryState: state,
                     thermalState: thermal, appCPUSeconds: 7)
    }
    private func photo(level: Double? = 0.75, state: String = "unplugged", thermal: String = "fair") -> PowerRecord.Photo {
        PowerRecord.Photo(batteryLevel: level, batteryState: state, thermalState: thermal, lowPowerMode: false,
                          brightness: 0.5, torchOn: true, torchLevel: 0.4)
    }

    func testDropPerMinute() {
        XCTAssertEqual(PowerSession.dropPerMinute(from: 0.80, to: 0.75, seconds: 600), 0.005)
        XCTAssertEqual(PowerSession.dropPerMinute(from: 0.80, to: 0.80, seconds: 600), 0)
        XCTAssertNil(PowerSession.dropPerMinute(from: 0.80, to: 0.79, seconds: 299), "one step in a short session says nothing")
        XCTAssertNil(PowerSession.dropPerMinute(from: nil, to: 0.79, seconds: 600))
        XCTAssertNil(PowerSession.dropPerMinute(from: 0.80, to: nil, seconds: 600))
    }

    func testWorstThermalState() {
        var s = session()
        for state in ["fair", "serious", "nominal", "unknown"] { s.thermal(state) }
        XCTAssertEqual(s.record(photo: photo(), now: 200, appCPUSeconds: nil).session.worstThermalState, "serious")
        // The photo's own reading counts too.
        XCTAssertEqual(session().record(photo: photo(thermal: "critical"), now: 200, appCPUSeconds: nil)
            .session.worstThermalState, "critical")
        XCTAssertEqual(PowerSession.worse("unknown", "nominal"), "nominal")
    }

    func testRunSecondsLeaveOutTheStops() {
        var s = session()
        s.started(at: 101)
        s.started(at: 105)      // started again while running: the first stands
        s.stopped(at: 131)
        s.stopped(at: 140)
        s.started(at: 150)
        let r = s.record(photo: photo(), now: 160, appCPUSeconds: 27.5).session
        XCTAssertEqual(r.runSeconds, 40)
        XCTAssertEqual(r.openSeconds, 60)
        XCTAssertEqual(r.appCPUSeconds, 20.5)
        XCTAssertNil(r.dropPerMinute)
    }

    func testAChargerLeavesNoDrop() {
        let long = session().record(photo: photo(), now: 700, appCPUSeconds: nil)
        XCTAssertEqual(long.session.dropPerMinute, 0.005)
        XCTAssertFalse(long.session.charged)
        var s = session()
        s.battery(state: "charging")
        s.battery(state: "unplugged")
        let r = s.record(photo: photo(), now: 700, appCPUSeconds: nil)
        XCTAssertTrue(r.session.charged)
        XCTAssertNil(r.session.dropPerMinute)
        XCTAssertTrue(session(state: "full").record(photo: nil, now: 700, appCPUSeconds: nil).session.charged)
    }

    func testAnUnknownLevelIsLeftOut() {
        let r = session(level: -1).record(photo: photo(level: -1), now: 700, appCPUSeconds: nil)
        XCTAssertNil(r.session.openBatteryLevel)
        XCTAssertNil(r.photo?.batteryLevel)
        XCTAssertNil(r.session.dropPerMinute)
        // A Float's 0.8 is written as 0.8.
        XCTAssertEqual(session(level: Double(Float(0.8))).record(photo: nil, now: 101, appCPUSeconds: nil)
            .session.openBatteryLevel, 0.8)
    }

    func testSearchesAndTheFieldNames() throws {
        var s = session()
        s.searched(cpuSeconds: 0.01, wallSeconds: 0.05)
        s.searched(cpuSeconds: 0.02, wallSeconds: 0.05)
        s.setVideo(width: 1920, height: 1440, fps: 60)
        let record = s.record(photo: photo(), now: 700, appCPUSeconds: 20)
        let data = try JSONEncoder().encode(record)
        XCTAssertEqual(try JSONDecoder().decode(PowerRecord.self, from: data), record)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
        XCTAssertEqual(json["session"]?.keys.sorted(), [
            "appCPUSeconds", "charged", "dropPerMinute", "openBatteryLevel", "openSeconds", "openedAt", "runSeconds",
            "searchCPUSeconds", "searchSeconds", "searches", "videoFPS", "videoHeight", "videoWidth", "worstThermalState"])
        XCTAssertEqual(json["photo"]?.keys.sorted(), [
            "batteryLevel", "batteryState", "brightness", "lowPowerMode", "thermalState", "torchLevel", "torchOn"])
        XCTAssertEqual(json["session"]?["searches"] as? Int, 2)
        XCTAssertEqual(record.session.searchCPUSeconds, 0.03)
    }
}
