import SwiftUI

enum MineralPalette {
    static let background = Color(red: 11.0 / 255, green: 16.0 / 255, blue: 20.0 / 255)
    static let surface = Color(red: 24.0 / 255, green: 33.0 / 255, blue: 39.0 / 255)
    static let text = Color(red: 241.0 / 255, green: 244.0 / 255, blue: 242.0 / 255)
    static let muted = Color(red: 167.0 / 255, green: 184.0 / 255, blue: 188.0 / 255)
    static let accent = Color(red: 129.0 / 255, green: 220.0 / 255, blue: 231.0 / 255)
    static let warning = Color(red: 242.0 / 255, green: 196.0 / 255, blue: 123.0 / 255)
    static let success = Color(red: 135.0 / 255, green: 217.0 / 255, blue: 165.0 / 255)

    static var readingBackground: Color {
        #if os(watchOS)
        .black
        #else
        background
        #endif
    }
}
