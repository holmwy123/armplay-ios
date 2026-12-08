import Foundation
import AVFoundation

/// Sound out: the core hands over 16-bit stereo; AVAudioEngine pulls it at the core's sample rate through a small ring buffer.
final class AudioOut {
    private let engine = AVAudioEngine()
    private var node: AVAudioSourceNode?
    private let cap: Int                                  // frames in the ring
    private let buf: UnsafeMutablePointer<Int16>
    private var rd = 0, wr = 0, count = 0
    private var lock = os_unfair_lock()
    private var muted = false

    init(sampleRate: Double) {
        cap = max(8192, Int(sampleRate * 0.4))
        buf = UnsafeMutablePointer<Int16>.allocate(capacity: cap * 2)
        buf.initialize(repeating: 0, count: cap * 2)
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { Log.note("audio session: \(error)") }
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false)!
        let n = AVAudioSourceNode(format: fmt) { [unowned self] _, _, frames, abl -> OSStatus in
            let list = UnsafeMutableAudioBufferListPointer(abl)
            guard list.count >= 2,
                  let l = list[0].mData?.assumingMemoryBound(to: Float.self),
                  let r = list[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            os_unfair_lock_lock(&self.lock)
            for i in 0..<Int(frames) {
                if self.count > 0 && !self.muted {
                    l[i] = Float(self.buf[self.rd * 2]) / 32768
                    r[i] = Float(self.buf[self.rd * 2 + 1]) / 32768
                    self.rd = (self.rd + 1) % self.cap; self.count -= 1
                } else { l[i] = 0; r[i] = 0 }
            }
            os_unfair_lock_unlock(&self.lock)
            return noErr
        }
        node = n
        engine.attach(n)
        engine.connect(n, to: engine.mainMixerNode, format: fmt)
        do { try engine.start() } catch { Log.note("audio engine: \(error)") }
    }

    func push(_ data: UnsafePointer<Int16>, frames: Int) {
        os_unfair_lock_lock(&lock)
        for i in 0..<frames {
            if count >= cap { rd = (rd + 1) % cap; count -= 1 }          // too far ahead: drop the oldest
            buf[wr * 2] = data[i * 2]; buf[wr * 2 + 1] = data[i * 2 + 1]
            wr = (wr + 1) % cap; count += 1
        }
        os_unfair_lock_unlock(&lock)
    }

    func setMuted(_ m: Bool) { os_unfair_lock_lock(&lock); muted = m; os_unfair_lock_unlock(&lock) }

    func stop() {
        engine.stop()
        if let n = node { engine.detach(n) }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        buf.deallocate()
    }
}
