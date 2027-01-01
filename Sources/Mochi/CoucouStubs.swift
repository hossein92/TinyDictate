import Foundation

// The few pieces of Coucou's app that BotEngine expects. TinyDictate plays no sounds.
final class SoundEngine {
    static let shared = SoundEngine()
    func play(_ name: String) {}
}

extension Notification.Name {
    static let botDizzy = Notification.Name("tinydictate.botDizzy")
}
