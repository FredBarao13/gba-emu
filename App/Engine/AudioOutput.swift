import Foundation
import AVFoundation
import os

/// Holds the core the audio thread renders from. `render` holds a lock while the core
/// is being used, and `set` takes the same lock, so after `set(nil)` returns the audio
/// thread is guaranteed not to touch the old core any more (safe to destroy it).
final class AudioHandleBox {
    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private var handle: OpaquePointer?

    init() {
        lock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
    }

    deinit {
        lock.deallocate()
    }

    func set(_ newHandle: OpaquePointer?) {
        os_unfair_lock_lock(lock)
        handle = newHandle
        os_unfair_lock_unlock(lock)
    }

    /// Runs `body` with the current core. Returns false (without running it) when there is none.
    func render(_ body: (OpaquePointer) -> Void) -> Bool {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        guard let current = handle else { return false }
        body(current)
        return true
    }
}

/// Plays the game's audio. The emulation speed is paced by this audio callback (the
/// bridge blocks the core until the audio buffer needs more samples), so the callback
/// must keep running while a game is: if the audio engine cannot start, a timer calls the
/// same render function at the real-time rate instead (silent, but correctly paced).
final class AudioOutput {
    private let box = AudioHandleBox()
    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var fallbackTimer: DispatchSourceTimer?
    private let scratchFrames = 2048
    private let scratch: UnsafeMutablePointer<Int16>
    private var observers: [NSObjectProtocol] = []
    private var wantsRunning = false

    private(set) var sampleRate: Double = 48000
    var respectSilentSwitch = false

    /// true = an interruption began (call, Siri...), false = it ended.
    var onInterruption: ((Bool) -> Void)?

    init() {
        scratch = UnsafeMutablePointer<Int16>.allocate(capacity: scratchFrames * 2)
        scratch.initialize(repeating: 0, count: scratchFrames * 2)
    }

    deinit {
        stop()
        scratch.deallocate()
    }

    /// The core the audio is taken from (and paced by). Pass nil before destroying it.
    func setHandle(_ handle: OpaquePointer?) {
        box.set(handle)
    }

    func start() {
        wantsRunning = true
        configureSession()
        if !startEngine() {
            startFallback()
        }
        installObservers()
    }

    /// Call when the app comes back to the foreground: restarts the engine if the system
    /// stopped it while the app was away.
    func ensureRunning() {
        guard wantsRunning else { return }
        if let running = engine, running.isRunning {
            return
        }
        configureSession()
        if !startEngine() {
            startFallback()
        }
    }

    func stop() {
        wantsRunning = false
        stopFallback()
        if let running = engine {
            running.stop()
            if let node = sourceNode {
                running.detach(node)
            }
        }
        engine = nil
        sourceNode = nil
        removeObservers()
        // Lets music from other apps continue after the game is closed.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Applies the silent-switch preference to the running session.
    func refreshSession() {
        guard wantsRunning else { return }
        configureSession()
    }

    // MARK: - Engine

    private func configureSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            if respectSilentSwitch {
                try session.setCategory(.ambient, mode: .default, options: [])
            } else {
                try session.setCategory(.playback, mode: .default, options: [])
            }
            try session.setActive(true)
        } catch {
            // The engine start below decides whether audio works.
        }
    }

    private func startEngine() -> Bool {
        stopFallback()
        if let old = engine {
            old.stop()
            if let node = sourceNode {
                old.detach(node)
            }
            engine = nil
            sourceNode = nil
        }

        let newEngine = AVAudioEngine()
        var rate = newEngine.outputNode.outputFormat(forBus: 0).sampleRate
        if rate < 8000 || rate > 192000 {
            rate = 48000
        }
        sampleRate = rate
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: false) else {
            return false
        }

        let box = self.box
        let scratch = self.scratch
        let capacity = scratchFrames
        let outputRate = UInt32(rate)

        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let frames = Int(frameCount)
            guard buffers.count >= 2,
                  let leftRaw = buffers[0].mData,
                  let rightRaw = buffers[1].mData else {
                return noErr
            }
            let left = leftRaw.assumingMemoryBound(to: Float.self)
            let right = rightRaw.assumingMemoryBound(to: Float.self)
            var done = 0
            let rendered = box.render { core in
                while done < frames {
                    let count = min(capacity, frames - done)
                    _ = gbab_audio_render(core, scratch, count, outputRate)
                    for i in 0..<count {
                        left[done + i] = Float(scratch[2 * i]) * (1.0 / 32768.0)
                        right[done + i] = Float(scratch[2 * i + 1]) * (1.0 / 32768.0)
                    }
                    done += count
                }
            }
            if !rendered {
                for i in 0..<frames {
                    left[i] = 0
                    right[i] = 0
                }
            }
            return noErr
        }

        newEngine.attach(node)
        newEngine.connect(node, to: newEngine.mainMixerNode, format: format)
        do {
            try newEngine.start()
        } catch {
            newEngine.detach(node)
            return false
        }
        engine = newEngine
        sourceNode = node
        return true
    }

    // MARK: - Fallback pacing (no sound)

    private func startFallback() {
        stopFallback()
        let frames = 512
        let rate = 48000
        let queue = DispatchQueue(label: "gbaemu.audio.fallback", qos: .userInteractive)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let interval = DispatchTimeInterval.nanoseconds(Int(Double(frames) / Double(rate) * 1_000_000_000))
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .microseconds(300))
        let box = self.box
        let scratch = self.scratch
        timer.setEventHandler {
            _ = box.render { core in
                _ = gbab_audio_render(core, scratch, frames, UInt32(rate))
            }
        }
        timer.resume()
        fallbackTimer = timer
    }

    private func stopFallback() {
        fallbackTimer?.cancel()
        fallbackTimer = nil
    }

    // MARK: - Interruptions and route changes

    private func installObservers() {
        removeObservers()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            self?.handleInterruption(note)
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
            self?.restartIfNeeded()
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            self?.restartIfNeeded()
        })
    }

    private func removeObservers() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
    }

    private func restartIfNeeded() {
        guard wantsRunning else { return }
        configureSession()
        if !startEngine() {
            startFallback()
        }
    }

    private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else {
            return
        }
        switch type {
        case .began:
            onInterruption?(true)
        case .ended:
            restartIfNeeded()
            onInterruption?(false)
        @unknown default:
            break
        }
    }
}
