import Foundation
import Testing

@testable import Zerm

struct RecorderMeterTests {
    @Test func interleavedInputAndSessionResets() {
        let meter = RecorderMeter()
        let channels: [Float] = [0, -1, 0, 1]
        channels.withUnsafeBufferPointer { meter.measure($0) }
        #expect(abs(meter.average + 3.0103) < 0.001)
        #expect(meter.peak == 0)
        let silent = [Float](repeating: 0, count: 1024)
        silent.withUnsafeBufferPointer { meter.measure($0) }
        #expect(abs(meter.peak + 120) < 0.001)
        #expect(abs(meter.session.average + 61.50515) < 0.001)
        #expect(meter.session.peak == 0)
        meter.resetLevels()
        #expect(meter.peak == -160)
        #expect(meter.session.peak == 0)
        meter.resetSession()
        meter.measure(UnsafeBufferPointer(start: nil, count: 0))
        #expect(meter.session.average == -160)
        #expect(meter.session.peak == -160)
    }

    @Test(arguments: [1, 7, 64, 441, 1024, 4096, 8192])
    func matchesScalarReference(count: Int) {
        let samples = (0..<count).map { Float(sin(Double($0) * 0.03)) * 0.7 }
        let meter = RecorderMeter()
        samples.withUnsafeBufferPointer { meter.measure($0) }
        let sum = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
        let rms = sqrt(sum / Double(count))
        let peak = samples.map { abs(Double($0)) }.max() ?? 0
        #expect(abs(Double(meter.average) - 20 * log10(max(rms, 0.000001))) < 0.001)
        #expect(abs(Double(meter.peak) - 20 * log10(max(peak, 0.000001))) < 0.001)
    }
}
