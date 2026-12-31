import AVFoundation
import Foundation

@main
enum AudioChecks {
    static func sine(_ hz: Double, _ rate: Double, _ start: Int, _ count: Int) -> [Float] {
        let step = 2 * Double.pi * hz / rate
        return (0..<count).map { Float(0.7 * sin(Double(start + $0) * step)) }
    }

    static func checkInput() {
        var reader = PitchInput()
        let formats: [AVAudioCommonFormat] = [.pcmFormatFloat32, .pcmFormatFloat64,
                                              .pcmFormatInt16, .pcmFormatInt32]
        for format in formats {
            for interleaved in [false, true] {
                let layout = AVAudioFormat(commonFormat: format, sampleRate: 48000,
                                           channels: 2, interleaved: interleaved)!
                let pcm = AVAudioPCMBuffer(pcmFormat: layout, frameCapacity: 8)!
                precondition(reader.read(pcm) == nil)
                pcm.frameLength = 8
                let channels = UnsafeMutableAudioBufferListPointer(pcm.mutableAudioBufferList)
                for channel in 0..<2 {
                    let bytes = channels[interleaved ? 0 : channel].mData!
                    for sample in 0..<8 {
                        let i = interleaved ? sample * 2 + channel : sample
                        let x = channel == 0 ? (sample % 2 == 0 ? 0.25 : -0.5) : 0.75
                        switch format {
                        case .pcmFormatFloat32: bytes.assumingMemoryBound(to: Float.self)[i] = Float(x)
                        case .pcmFormatFloat64: bytes.assumingMemoryBound(to: Double.self)[i] = x
                        case .pcmFormatInt16: bytes.assumingMemoryBound(to: Int16.self)[i] = Int16(x * 32768)
                        case .pcmFormatInt32: bytes.assumingMemoryBound(to: Int32.self)[i] = Int32(x * 2147483648)
                        default: preconditionFailure()
                        }
                    }
                }
                precondition(reader.read(pcm) == [0.25, -0.5, 0.25, -0.5, 0.25, -0.5, 0.25, -0.5])
                pcm.frameLength = 2
                precondition(reader.read(pcm) == [0.25, -0.5])
            }
        }
        print("All 8 PCM channel layouts passed")
    }

    static func main() {
        checkInput()
        var hold = PitchHold()
        for n in 0...12 {
            precondition(!hold.update(target: 69, inTune: true, at: Double(n) / 20))
        }
        precondition(hold.update(target: 69, inTune: true, at: 0.65))
        precondition(!hold.update(target: 70, inTune: true, at: 0.70))
        precondition(!hold.update(target: 70, inTune: true, at: 1.55))
        precondition(!hold.update(target: nil, inTune: false, at: 1.65))
        precondition(!hold.update(target: 70, inTune: true, at: 1.75))
        let detector = PitchDetector()
        for rate in [44100.0, 48000.0, 96000.0] {
            for hz in [110.0, 440.0, 442.0, 1567.9817] {
                let input = sine(hz, rate, 0, 8192)
                let result = detector.detect(samples: input, sampleRate: rate,
                    minFreq: 60, maxFreq: 2200, rmsGate: 0.009)
                guard let measured = result.frequency else { fatalError("Rejected \(hz) Hz") }
                let error = abs(1200 * log2(measured / hz))
                print("Rate \(rate), Hz \(hz), absolute cents \(error)")
                precondition(error <= 0.020)
            }
        }
        let settings = TunerSettings()
        let sr = 48000.0
        for offset in [-10.0, 0.0, 10.0] {
            let tracker = StrobePhaseTracker()
            let hz = settings.a4 * pow(2.0, offset / 1200.0)
            func step(_ index: Int, _ hop: Int, silent: Bool = false) -> StrobeState {
                let w = sine(silent ? 0 : hz, sr, index * 512, 4096)
                let d = detector.detect(samples: w, sampleRate: sr, minFreq: 100,
                    maxFreq: 1500, rmsGate: 0.009)
                if silent { precondition(d.frequency == nil && d.rejectedByGate) }
                return tracker.process(window: w, hopSamples: hop, detection: d,
                    targetMidi: 69, settings: settings, sampleRate: sr, now: Double(index * 512) / sr)
            }
            var current = step(0, 4096)
            for n in 1...24 { current = step(n, 512) }
            let expected = 2 * Double.pi * (hz - settings.a4)
            precondition(abs(current.angularRate - expected) < 0.02)
            var index = 24
            for lost in [1, 2, 5, 10] {
                index += lost + 1
                current = step(index, (lost + 1) * 512)
                precondition(abs(current.angularRate - expected) < 0.02)
            }
            let frozen = step(index + 1, 512, silent: true)
            precondition(!frozen.hasSignal && frozen.phase == current.phase)
            precondition(step(index + 2, 512).phase == frozen.phase)
        }
        print("All audio checks passed")
    }
}
