import SwiftUI

enum AppColors {
    static let windowBg = Color(red: 13/255, green: 17/255, blue: 23/255)
    static let sidebarBg = Color(red: 22/255, green: 27/255, blue: 34/255)
    static let cardBg = Color(red: 28/255, green: 35/255, blue: 51/255)
    static let inputBg = Color(red: 17/255, green: 21/255, blue: 28/255)
    static let selectedBlue = Color(red: 37/255, green: 99/255, blue: 235/255)
    static let activeGreen = Color(red: 34/255, green: 197/255, blue: 94/255)
    static let warningRed = Color(red: 239/255, green: 68/255, blue: 68/255)
    static let warningOrange = Color(red: 245/255, green: 158/255, blue: 11/255)
    static let textPrimary = Color.white
    static let textSecondary = Color(white: 0.65)
    static let textTertiary = Color(white: 0.45)
    static let divider = Color.white.opacity(0.08)
    static let sidebarWidth: CGFloat = 220
}

func maskedID(_ id: String) -> String {
    guard id.count > 8 else { return id }
    return "\(id.prefix(4))...\(id.suffix(4))"
}
