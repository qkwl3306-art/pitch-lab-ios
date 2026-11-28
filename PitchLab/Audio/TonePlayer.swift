import AVFoundation
import Foundation

extension AVAudioSession.CategoryOptions {
    static var practiceDuplex: Self {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { return [.defaultToSpeaker, .allowBluetoothHFP] }
        #endif
        return [.defaultToSpeaker, .allowBluetooth]
    }
}

@MainActor
final class TonePlayer {
    private let engine = AVAudioEngine()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private var players: [Int: AVAudioPlayerNode] = [:]
    private var phrasePlayer: AVAudioPlayerNode?

    func noteOn(midi: Int, duringCapture: Bool = false) {
        guard players[midi] == nil else { return }
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        do {
            try startPlayback(duringCapture: duringCapture)
            let buffer = makeBuffer(midi: midi)
            player.volume = 0.22
            player.scheduleBuffer(buffer, at: nil, options: .loops)
            player.play()
            players[midi] = player
        } catch {
            engine.detach(player)
            // Audio route errors leave the key silent; the next key retries activation.
        }
    }

    func noteOff(midi: Int) {
        guard let player = players.removeValue(forKey: midi) else { return }
        player.stop()
        engine.detach(player)
    }

    @discardableResult
    func playPhrase(_ samples: [Float], duringCapture: Bool) -> Bool {
        stopPhrase()
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return false }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            guard let baseAddress = source.baseAddress else { return }
            buffer.floatChannelData![0].update(from: baseAddress, count: samples.count)
        }

        let player: AVAudioPlayerNode
        if let phrasePlayer {
            player = phrasePlayer
        } else {
            player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            phrasePlayer = player
        }
        do {
            try startPlayback(duringCapture: duringCapture)
            player.volume = 0.62
            player.scheduleBuffer(buffer, at: nil, options: [])
            player.play()
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    func playCueNote(midi: Int, duration: Double = 0.32, duringCapture: Bool) -> Bool {
        playPhrase(ToneSequenceRenderer.renderCue(midi: midi, duration: duration, sampleRate: format.sampleRate),
                   duringCapture: duringCapture)
    }

    func stopPhrase() {
        phrasePlayer?.stop()
    }

    private func startPlayback(duringCapture: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        if duringCapture || session.category == .playAndRecord {
            let alreadyDuplex = session.category == .playAndRecord
            let options = alreadyDuplex ? session.categoryOptions.union(.practiceDuplex) : .practiceDuplex
            if !alreadyDuplex || session.categoryOptions != options {
                try session.setCategory(.playAndRecord, mode: alreadyDuplex ? session.mode : .default, options: options)
            }
        } else if session.category != .playback || session.mode != .default || session.categoryOptions != [.mixWithOthers] {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        }
        try session.setActive(true)
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }

    func stopAll() {
        for midi in Array(players.keys) { noteOff(midi: midi) }
        stopPhrase()
        engine.stop()
    }

    private func makeBuffer(midi: Int) -> AVAudioPCMBuffer {
        let frequency = NoteMath.frequency(midi: midi)
        let cycles = 128.0
        let frames = Int((cycles * format.sampleRate / frequency).rounded())
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        let samples = buffer.floatChannelData![0]
        for index in 0..<frames {
            let phase = 2 * Double.pi * cycles * Double(index) / Double(frames)
            samples[index] = Float(sin(phase))
        }
        return buffer
    }
}
