import SwiftUI
import UIKit

/// Tokens de diseño del iPhone: la línea del Mac (`Sources/Boveda/Theme.swift`, monocromo y muy redondeado).
/// En claro, los grises fríos del Mac con tarjetas blancas sobre fondo gris; en oscuro, la paleta de Budky móvil
/// (fondo negro, superficie #121212, sobre-superficie #2A2A2A), que da más contraste en una pantalla de móvil.
enum Theme {
    // Fondos
    static let background = dynamic(light: 0xF2F3F6, dark: 0x000000)
    static let backgroundSubtle = dynamic(light: 0xFFFFFF, dark: 0x121212)
    static let fill = dynamic(light: 0xEBEDF0, dark: 0x2A2A2A)
    static let selected = dynamic(light: 0xE6E8EC, dark: 0x1C1C1C)
    static let field = dynamic(light: 0xFFFFFF, dark: 0x121212)
    static let sheet = dynamic(light: 0xF2F3F6, dark: 0x000000)
    // Bordes
    static let border = dynamic(light: 0xE6E8EC, dark: 0x181818)
    static let borderStrong = dynamic(light: 0xD3D6DC, dark: 0x383838)
    // Texto
    static let text = dynamic(light: 0x16181D, dark: 0xFFFFFF)
    static let textSecondary = dynamic(light: 0x5B606B, dark: 0xBBBBBB)
    static let textTertiary = dynamic(light: 0x676C77, dark: 0x888888)
    // Botón principal (negro en claro, blanco en oscuro)
    static let primary = dynamic(light: 0x0D0D0D, dark: 0xFFFFFF)
    static let onPrimary = dynamic(light: 0xFFFFFF, dark: 0x000000)
    /// Pista de interruptores y barras apagadas.
    static let track = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.12) : UIColor(white: 0, alpha: 0.08) })
    // Estados
    static let blue = dynamic(light: 0x0A6CFF, dark: 0x257FF9)
    static let green = dynamic(light: 0x1A7F37, dark: 0x34D399)
    static let amber = dynamic(light: 0x8F5F00, dark: 0xEAB308)
    static let red = dynamic(light: 0xCF222E, dark: 0xF87171)
    // Iconos en color (carpetas y auditoría), los mismos que la barra lateral del Mac. Solo para iconos, nunca para texto.
    static let iconBlue = dynamic(light: 0x2B8FD0, dark: 0x5AB0EA)
    static let iconOrange = dynamic(light: 0xF2762E, dark: 0xF5924F)
    static let iconPink = dynamic(light: 0xEE4266, dark: 0xF26D89)
    static let iconGreen = dynamic(light: 0x1E9450, dark: 0x4CC27E)
    static let iconAmber = dynamic(light: 0xBF7400, dark: 0xF1B35B)
    static let iconRed = dynamic(light: 0xD92D30, dark: 0xD92D30)
    static let iconPurple = dynamic(light: 0x7C5CE0, dark: 0x9D85F2)
    /// Estrella de favoritos: amarillo vivo en los dos temas.
    static let star = dynamic(light: 0xF5B400, dark: 0xEAB308)

    static let radius: CGFloat = 12
    static let radiusLarge: CGFloat = 22
    /// Margen lateral de las pantallas.
    static let gutter: CGFloat = 16

    /// Muelles. Sin rebote por defecto; con un poco de rebote solo tras un gesto con impulso.
    static let spring = Animation.spring(response: 0.35, dampingFraction: 1)
    static let springBouncy = Animation.spring(response: 0.4, dampingFraction: 0.8)

    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    static func strengthColor(_ fraction: Double) -> Color {
        switch fraction {
        case ..<0.3: return red
        case ..<0.5: return amber
        default: return green
        }
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }
}

extension Font {
    /// Código 2FA y contraseñas: monoespaciada, como en el Mac.
    static func mono(_ style: Font.TextStyle, weight: Font.Weight = .regular) -> Font {
        .system(style, design: .monospaced).weight(weight)
    }
}

/// El contorno de la superficie sigue el contraste elegido en el sistema.
private struct SurfaceOutline: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    let radius: CGFloat

    func body(content: Content) -> some View {
        content.overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(contrast == .increased ? Theme.textSecondary : Theme.border,
                              lineWidth: contrast == .increased ? 1.5 : 0.75)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    func surfaceOutline(_ radius: CGFloat = Theme.radiusLarge) -> some View {
        modifier(SurfaceOutline(radius: radius))
    }

    /// Relieve detrás del icono, sin ampliar su zona interactiva.
    func iconHalo() -> some View {
        background {
            Circle().fill(Theme.fill)
                .padding(-6)
                .overlay { Circle().strokeBorder(Theme.border).padding(-12) }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
