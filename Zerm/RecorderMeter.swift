import Accelerate
import Foundation
import os

/// The writer measures interleaved input outside the real-time callback.
/// Readers see one consistent pair of levels and session totals.
final class RecorderMeter: Sendable {
    private struct State {
        var average: Float = -160
        var peak: Float = -160
        var sessionPeak: Float = -160
        var averageSum: Double = 0
        var count: UInt64 = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var average: Float { state.withLock { $0.average } }
    var peak: Float { state.withLock { $0.peak } }

    var session: (peak: Float, average: Float) {
        state.withLock {
            ($0.sessionPeak, $0.count == 0 ? -160 : Float($0.averageSum / Double($0.count)))
        }
    }

    func resetLevels() {
        state.withLock {
            $0.average = -160
            $0.peak = -160
        }
    }

    func resetSession() {
        state.withLock {
            $0.sessionPeak = -160
            $0.averageSum = 0
            $0.count = 0
        }
    }

    func measure(_ samples: UnsafeBufferPointer<Float>) {
        guard let base = samples.baseAddress, !samples.isEmpty else { return }
        var rms: Float = 0
        var maximum: Float = 0
        let count = vDSP_Length(samples.count)
        vDSP_rmsqv(base, 1, &rms, count)
        vDSP_maxmgv(base, 1, &maximum, count)
        let averageDB = 20 * log10(max(rms, 0.000001))
        let peakDB = 20 * log10(max(maximum, 0.000001))
        state.withLock {
            $0.average = averageDB
            $0.peak = peakDB
            $0.sessionPeak = max($0.sessionPeak, peakDB)
            $0.averageSum += Double(averageDB)
            $0.count += 1
        }
    }
}
