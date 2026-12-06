import SwiftUI
import UIKit
import KLTravelCore

// Same colors as the Android KLTheme (light and dark) and the DM Sans font.

extension Color {
    init(hex: UInt32) { self.init(red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255) }
    static func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(Color(hex: dark)) : UIColor(Color(hex: light)) })
    }
}

enum KL {
    static let primary = Color.dyn(0x1F3864, 0x9DBDFF)
    static let onPrimary = Color.dyn(0xFFFFFF, 0x0B1F44)
    static let primaryContainer = Color.dyn(0xD6E4FF, 0x243B6B)
    static let onPrimaryContainer = Color.dyn(0x0B1F44, 0xD6E4FF)
    static let secondary = Color.dyn(0x0277BD, 0x4FC3F7)
    static let tertiary = Color.dyn(0x00897B, 0x4DB6AC)
    static let background = Color.dyn(0xF7F8FA, 0x10141B)
    static let surface = Color.dyn(0xFFFFFF, 0x171C25)
    static let surfaceVariant = Color.dyn(0xE9EDF4, 0x232A36)
    static let warn = Color.dyn(0xB26A00, 0xFFB74D)
    static let error = Color.dyn(0xB3261E, 0xF2B8B5)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let name: String
        switch weight {
        case .bold, .heavy, .black: name = "DMSans9pt-Bold"
        case .semibold: name = "DMSans9pt-SemiBold"
        case .medium: name = "DMSans9pt-Medium"
        default: name = "DMSans9pt-Regular"
        }
        return UIFont(name: name, size: size) != nil ? .custom(name, size: size) : .system(size: size, weight: weight)
    }
}

struct Card<Content: View>: View {
    let content: Content
    init(@ViewBuilder _ c: () -> Content) { content = c() }
    var body: some View {
        content.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(KL.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(KL.surfaceVariant, lineWidth: 1))
    }
}

struct SectionTitle: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(KL.font(13, .semibold)).foregroundStyle(.secondary).textCase(.uppercase).padding(.top, 8) }
}

/// A snack-bar style message at the bottom of the screen.
struct Snack: ViewModifier {
    @Binding var message: String?
    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let m = message {
                Text(m).font(KL.font(14)).foregroundStyle(.white).padding(12)
                    .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 16).padding(.bottom, 70)
                    .onTapGesture { message = nil }
                    .task(id: m) { try? await Task.sleep(nanoseconds: 4_500_000_000); if message == m { message = nil } }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }.animation(.default, value: message)
    }
}
extension View { func snack(_ m: Binding<String?>) -> some View { modifier(Snack(message: m)) } }

func openURL(_ s: String) { if let u = URL(string: s) { UIApplication.shared.open(u) } }
func mapsURL(_ address: String) -> String { "https://www.google.com/maps/search/?api=1&query=" + WebLink.enc(address) }
func directionsURL(_ address: String, mode: TravelMode) -> String {
    let m: String
    switch mode { case .TRANSIT: m = "transit"; case .WALK: m = "walking"; default: m = "driving" }
    return "https://www.google.com/maps/dir/?api=1&destination=\(WebLink.enc(address))&travelmode=\(m)"
}
