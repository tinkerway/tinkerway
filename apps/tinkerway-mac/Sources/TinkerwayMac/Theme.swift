import AppKit
import Foundation
import SwiftUI

enum Theme {
    /// Calm misty page background inspired by Tinkerway's light palette,
    /// adapting cleanly to macOS Dark Mode.
    static let canvasBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.10, green: 0.12, blue: 0.14, alpha: 1.0)
            : NSColor(red: 0.91, green: 0.94, blue: 0.96, alpha: 1.0)
    })

    static let cardSurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.14, green: 0.17, blue: 0.20, alpha: 1.0)
            : NSColor(red: 0.97, green: 0.985, blue: 0.99, alpha: 1.0)
    })

    static let detailSurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.12, green: 0.14, blue: 0.17, alpha: 1.0)
            : NSColor(red: 0.955, green: 0.975, blue: 0.985, alpha: 1.0)
    })

    static let ink = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.92, green: 0.95, blue: 0.97, alpha: 1.0)
            : NSColor(red: 0.08, green: 0.165, blue: 0.23, alpha: 1.0)
    })

    static let slate = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.65, green: 0.73, blue: 0.78, alpha: 1.0)
            : NSColor(red: 0.29, green: 0.38, blue: 0.44, alpha: 1.0)
    })

    static let muted = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.50, green: 0.58, blue: 0.64, alpha: 1.0)
            : NSColor(red: 0.49, green: 0.59, blue: 0.64, alpha: 1.0)
    })

    static let horizon = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.24, green: 0.29, blue: 0.34, alpha: 1.0)
            : NSColor(red: 0.79, green: 0.84, blue: 0.875, alpha: 1.0)
    })

    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.44, green: 0.68, blue: 0.82, alpha: 1.0)
            : NSColor(red: 0.17, green: 0.39, blue: 0.52, alpha: 1.0)
    })

    static let queuedBadgeBg = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.32, green: 0.25, blue: 0.13, alpha: 1.0)
            : NSColor(red: 0.98, green: 0.93, blue: 0.83, alpha: 1.0)
    })

    static let queuedBadgeFg = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.96, green: 0.78, blue: 0.44, alpha: 1.0)
            : NSColor(red: 0.55, green: 0.34, blue: 0.05, alpha: 1.0)
    })

    static let organizedBadgeBg = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.14, green: 0.27, blue: 0.33, alpha: 1.0)
            : NSColor(red: 0.85, green: 0.92, blue: 0.95, alpha: 1.0)
    })
}

enum TimestampFormatter {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    static func string(from unixSeconds: UInt64) -> String {
        guard unixSeconds > 0 else { return "Unknown time" }
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(unixSeconds)))
    }
}
