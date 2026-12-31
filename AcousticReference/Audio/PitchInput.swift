import AVFoundation

/// Used synchronously on the audio tap. Keep the same first-channel policy on
/// planar and interleaved interfaces. Never retain an AVAudioEngine tap buffer.
struct PitchInput {
    private var scratch: [Float] = []

    mutating func read(_ buffer: AVAudioPCMBuffer) -> [Float]? {
        let count = Int(buffer.frameLength)
        let stride = buffer.stride
        guard count > 0, stride > 0, buffer.format.channelCount > 0 else { return nil }
        if scratch.count != count { scratch = [Float](repeating: 0, count: count) }
        if let input = buffer.floatChannelData?[0] {
            if stride == 1 {
                scratch.withUnsafeMutableBufferPointer {
                    $0.baseAddress!.update(from: input, count: count)
                }
            } else {
                for i in 0..<count { scratch[i] = input[i * stride] }
            }
        } else if let input = buffer.int16ChannelData?[0] {
            for i in 0..<count { scratch[i] = Float(input[i * stride]) / 32768 }
        } else if let input = buffer.int32ChannelData?[0] {
            for i in 0..<count { scratch[i] = Float(input[i * stride]) / 2147483648 }
        } else if buffer.format.commonFormat == .pcmFormatFloat64,
                  let data = buffer.audioBufferList.pointee.mBuffers.mData {
            let input = data.assumingMemoryBound(to: Double.self)
            for i in 0..<count { scratch[i] = Float(input[i * stride]) }
        } else {
            return nil
        }
        return scratch
    }
}
