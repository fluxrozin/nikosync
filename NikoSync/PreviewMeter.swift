import Foundation

struct PreviewSample: Codable {
    var elapsedMS = 0
    var received = 0
    var drawn = 0
    var receiveFPS = 0.0
    var drawFPS = 0.0
    var receiveP05: Int?
    var drawP05: Int?
    var renderP50MS: Int?
    var renderP95MS: Int?
    var firstDrawMS: Int?
    var maxRenderMS = 0
    var maxGapMS = 0
    var maxGapEndMS: Int?
    var staleMS = 0
    var recoveries = 0
    var lastRecoveryMS: Int?
}

// Histogram of completed observations, not a list of frames. Keep exact
// millisecond durations and the zero-FPS windows during an interruption.
private struct Distribution {
    var bins: [Int: Int] = [:]
    var count = 0

    mutating func add(_ value: Int, times: Int = 1) {
        guard times > 0 else { return }
        bins[value, default: 0] += times
        count += times
    }

    func percentile(_ percent: Int) -> Int? {
        var rank = (count * percent + 99) / 100
        for key in bins.keys.sorted() {
            rank -= bins[key, default: 0]
            if rank <= 0 { return key }
        }
        return nil
    }
}

private struct FrameWindows {
    private var distribution = Distribution()
    private var second = 0
    private var frames = 0

    mutating func advance(to time: Int) {
        let next = time / 1000
        guard next > second else { return }
        distribution.add(frames)
        distribution.add(0, times: next - second - 1)
        frames = 0
        second = next
    }

    mutating func record(at time: Int) {
        advance(to: time)
        frames += 1
    }

    func lowerFifth(at time: Int) -> Int? {
        var copy = self
        copy.advance(to: time)
        return copy.distribution.percentile(5)
    }
}

struct PreviewMeter {
    private var values = PreviewSample()
    private var arrivals = FrameWindows()
    private var draws = FrameWindows()
    private var renderTimes = Distribution()
    private var lastSequence = 0
    private var lastDrawMS: Int?
    private static let stallMS = 1_000

    @discardableResult
    mutating func receive(at time: Int = 0) -> Int {
        arrivals.record(at: time)
        values.received += 1
        return values.received
    }

    mutating func draw(sequence: Int, receivedMS: Int, at time: Int) {
        guard sequence > lastSequence, sequence <= values.received else { return }
        lastSequence = sequence
        if let lastDrawMS {
            let gap = time - lastDrawMS
            if gap > values.maxGapMS {
                values.maxGapMS = gap
                values.maxGapEndMS = time
            }
            if gap >= Self.stallMS {
                values.recoveries += 1
                values.lastRecoveryMS = gap
            }
        } else {
            values.firstDrawMS = time
        }
        lastDrawMS = time
        draws.record(at: time)
        renderTimes.add(time - receivedMS)
        values.maxRenderMS = max(values.maxRenderMS, time - receivedMS)
        values.drawn += 1
    }

    func sample(at time: Int) -> PreviewSample {
        var result = values
        result.elapsedMS = time
        result.receiveP05 = arrivals.lowerFifth(at: time)
        result.drawP05 = draws.lowerFifth(at: time)
        result.renderP50MS = renderTimes.percentile(50)
        result.renderP95MS = renderTimes.percentile(95)
        if time > 0 {
            result.receiveFPS = Double(values.received) * 1000 / Double(time)
            result.drawFPS = Double(values.drawn) * 1000 / Double(time)
        }
        if let lastDrawMS {
            let gap = time - lastDrawMS
            if gap > values.maxGapMS {
                result.maxGapMS = gap
                result.maxGapEndMS = time
            }
            result.staleMS = gap >= Self.stallMS ? gap : 0
        }
        return result
    }
}
