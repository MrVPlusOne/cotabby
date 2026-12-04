import Foundation

/// File overview:
/// Holds the screen text requests use steady while the user types. The screen is read again every
/// few seconds, and a busy page (a chat receiving messages) reads a little differently each time.
/// The screen text sits before the typed text in the prompt, and the hybrid models in use cannot
/// rewind to the middle of a prompt, so every change made the next keystroke reread the whole
/// prompt (about a second). While keystrokes keep coming, requests keep the text they started
/// with; after a pause in typing the newest reading is taken, and the caller reads it into the
/// model in the background so the next keystroke finds it ready.
nonisolated struct ScreenTextPin {
    /// Keystrokes closer together than this count as one stretch of typing.
    static let typingPause: TimeInterval = 2

    private var identity: FocusedInputIdentity?
    private var pinned: String?
    private var lastInputAt: TimeInterval = -.infinity

    mutating func noteInput(at time: TimeInterval) {
        lastInputAt = time
    }

    func isTyping(at time: TimeInterval) -> Bool {
        time - lastInputAt < Self.typingPause
    }

    /// The screen text for a request in `identity`'s field: the pinned text while the user is
    /// typing there, otherwise `live`, which becomes the new pin. No live text (expired, another
    /// field) is never covered by an old pin.
    mutating func text(for identity: FocusedInputIdentity, live: String?, at time: TimeInterval) -> String? {
        guard let live else {
            self.identity = nil
            pinned = nil
            return nil
        }
        if identity == self.identity, let pinned, isTyping(at: time) {
            return pinned
        }
        self.identity = identity
        pinned = live
        return live
    }

    /// The screen text requests in `identity`'s field were last given, without taking a newer one.
    func pinnedText(for identity: FocusedInputIdentity) -> String? {
        identity == self.identity ? pinned : nil
    }

    /// True when a pause has begun and the newest reading differs from the text requests used, so
    /// reading it into the model now saves the next keystroke a full reread.
    func hasNewerText(for identity: FocusedInputIdentity, live: String?, at time: TimeInterval) -> Bool {
        guard let live, !isTyping(at: time) else { return false }
        return identity != self.identity || live != pinned
    }
}
