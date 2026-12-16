// The phone's raw motion readings, kept beside a scan (motion.bin).
//
// Recorded only: nothing reads them yet. They are here so that rolling
// shutter (the sensor reads its rows one after another while the hand
// moves) can be corrected later; a scan taken without them can never be.
//
// Clock: CMLogItem.timestamp is seconds since the phone booted, the same
// clock as ARFrame.timestamp. SourceFrame.timestamp is ARFrame.timestamp
// unchanged, and DepthFrameRecord/StillRecord store it unchanged, so a motion
// row's `t` can be compared with a frame's `timestamp` directly.
//
// Imports CoreMotion and Foundation only. The file layout is in CaptureFormat.swift.

import CoreMotion
import Foundation

final class MotionLog {
    /// Asked for, in samples a second.
    static let requestedHz = 100.0
    /// The newest samples kept; older ones are dropped (120 s at 100 Hz).
    static let maxSamples = 12_000

    private let manager = CMMotionManager()
    /// The handler's own queue, so motion never waits for the recorder's.
    private let handlerQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.flatscan.capture.motion"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInitiated
        return q
    }()

    // Touched only with `lock` held: written on the handler queue, read and
    // cleared by stop().
    private let lock = NSLock()
    private var active = false
    /// `CaptureFormat.motionFields.count` numbers a sample, one sample after another.
    private var values: [Double] = []

    /// Starts the readings. Does nothing where there is no device motion (the
    /// simulator) or when already started. Any thread.
    func start() {
        lock.lock()
        if active { lock.unlock(); return }
        guard manager.isDeviceMotionAvailable else { lock.unlock(); return }
        active = true
        values.removeAll(keepingCapacity: true)
        lock.unlock()

        manager.deviceMotionUpdateInterval = 1.0 / Self.requestedHz
        manager.startDeviceMotionUpdates(to: handlerQueue) { [weak self] motion, _ in
            guard let self, let motion else { return }
            self.append(motion)
        }
    }

    /// Stops the readings and hands over what was kept (empty if none), oldest
    /// first. Safe to call when not started. Any thread.
    func stop() -> [Double] {
        manager.stopDeviceMotionUpdates()
        lock.lock()
        defer { lock.unlock() }
        active = false
        let kept = values
        values.removeAll(keepingCapacity: false)
        return kept
    }

    deinit {
        manager.stopDeviceMotionUpdates()
    }

    /// Handler queue.
    private func append(_ m: CMDeviceMotion) {
        let width = CaptureFormat.motionFields.count
        lock.lock()
        defer { lock.unlock() }
        // A reading that arrives after stop() is dropped.
        guard active else { return }
        values.append(m.timestamp)
        values.append(m.rotationRate.x); values.append(m.rotationRate.y); values.append(m.rotationRate.z)
        values.append(m.userAcceleration.x); values.append(m.userAcceleration.y); values.append(m.userAcceleration.z)
        values.append(m.gravity.x); values.append(m.gravity.y); values.append(m.gravity.z)
        values.append(m.attitude.quaternion.w); values.append(m.attitude.quaternion.x)
        values.append(m.attitude.quaternion.y); values.append(m.attitude.quaternion.z)
        // Past the cap, drop the oldest in chunks (so the copy is rare).
        let cap = Self.maxSamples * width
        if values.count > cap + 600 * width {
            values.removeFirst(values.count - cap)
        }
    }
}
