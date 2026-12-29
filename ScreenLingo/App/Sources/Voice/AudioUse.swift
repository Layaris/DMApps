import AVFoundation

/// What ScreenLingo needs the sound of the iPhone for.
nonisolated enum AudioUse {
    /// The floating window, which counts as a video but makes no sound itself.
    case window
    /// Texts read aloud.
    case reading
    /// Recordings played again.
    case playing
    /// The microphone, with or without the iPhone's own voice taken out of what it hears.
    case listening(cancelsEcho: Bool)

    /// Sets the audio session up and opens it. iOS may take seconds to answer when it is busy,
    /// and on the main thread the whole app would stand still meanwhile.
    @concurrent func begin() async throws {
        let audio = AVAudioSession.sharedInstance()
        // While something is listening, the session is already set up for speaking and recording.
        let isListening = audio.category == .playAndRecord
        switch self {
        case .window where !isListening:
            // Mixing lets the video or song in the other app go on.
            try audio.setCategory(.playback, mode: .moviePlayback, options: .mixWithOthers)
        case .reading where !isListening:
            try audio.setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
        case .window, .reading: break
        case .playing:
            try audio.setCategory(.playback, mode: .spokenAudio)
        case .listening(let cancelsEcho):
            try audio.setCategory(
                .playAndRecord, mode: cancelsEcho ? .voiceChat : .default,
                options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP]
            )
        }
        try audio.setActive(true)
    }
}
