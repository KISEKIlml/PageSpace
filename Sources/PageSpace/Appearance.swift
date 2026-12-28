import SwiftUI

#if os(macOS)
  import AppKit
#else
  import UIKit
#endif

// This setting belongs to this installation, never to the portable layout.
enum AppearanceMode: String, CaseIterable {
  static let key = "editorAppearance"
  case system, light, dark
  var caption: String {
    switch self {
    case .system: return "跟随系统"
    case .light: return "浅色"
    case .dark: return "深色"
    }
  }
  var symbol: String {
    switch self {
    case .system: return "circle.lefthalf.filled"
    case .light: return "sun.max.fill"
    case .dark: return "moon.fill"
    }
  }
  var scheme: ColorScheme? {
    switch self {
    case .system: return nil
    case .light: return .light
    case .dark: return .dark
    }
  }
  static var saved: Self {
    Self(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system
  }
  #if os(macOS)
    @MainActor func apply() {
      switch self {
      case .system: NSApp.appearance = nil
      case .light: NSApp.appearance = NSAppearance(named: .aqua)
      case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
      }
    }
  #endif
}

enum Ink {
  static func adaptive(_ day: UInt32, _ night: UInt32) -> Color {
    #if os(macOS)
      return Color(
        nsColor: NSColor(name: nil) { appearance in
          let v = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? night : day
          return NSColor(
            srgbRed: CGFloat(v >> 16) / 255, green: CGFloat((v >> 8) & 255) / 255,
            blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    #else
      return Color(
        uiColor: UIColor { traits in
          let v = traits.userInterfaceStyle == .dark ? night : day
          return UIColor(
            red: CGFloat(v >> 16) / 255, green: CGFloat((v >> 8) & 255) / 255,
            blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    #endif
  }
  static let fg = adaptive(0x242325, 0xF4F4F6)
  static let sub = adaptive(0x5E5D61, 0xBBBAC1)
  static let red = adaptive(0xA33C20, 0xFFA685)
  static let tint = adaptive(0xF7E0D7, 0x593529)
  static let light = adaptive(0xEAE9E8, 0x34353A)
  static let base = adaptive(0xFAF9F7, 0x242529)
  static let board = adaptive(0xE4E3E1, 0x151619)
  static let top = adaptive(0xF1EFED, 0x202125)
  static let line = adaptive(0x161618, 0xFFFFFF).opacity(0.14)
  static let action = Color(.sRGB, red: 0.705, green: 0.25, blue: 0.125)
  static let warning = Color(.sRGB, red: 0.74, green: 0.26, blue: 0.11)
  static let rim = adaptive(0xFFFFFF, 0x97979B)
}

struct AppearanceOptions: View {
  @AppStorage(AppearanceMode.key) private var mode: AppearanceMode = .system
  var body: some View {
    Picker("外观", selection: $mode) {
      ForEach(AppearanceMode.allCases, id: \.self) { style in
        Label(style.caption, systemImage: style.symbol).tag(style)
      }
    }.pickerStyle(.inline)
  }
}
struct AppearanceMenu: View {
  @AppStorage(AppearanceMode.key) private var mode: AppearanceMode = .system
  var body: some View {
    Menu {
      AppearanceOptions()
    } label: {
      Image(systemName: mode.symbol)
        .font(.system(size: isTablet ? 18 : 15, weight: .medium))
        .foregroundStyle(Ink.fg)
        .frame(width: isTablet ? 44 : 34, height: isTablet ? 44 : 34)
        .contentShape(Circle())
    }
    #if os(macOS)
      .menuStyle(.borderlessButton).fixedSize()
    #endif
    .menuIndicator(.hidden)
    .frame(width: isTablet ? 48 : 36, height: isTablet ? 48 : 36).contentShape(Circle())
    .help("外观 · " + mode.caption)
    .accessibilityLabel("外观")
    .accessibilityValue(mode.caption)
    .glassSurface(Circle(), interactive: true)
  }
}

extension View {
  @ViewBuilder func inlineChoice() -> some View {
    #if os(macOS)
      self.menuStyle(.borderlessButton).fixedSize().tint(Ink.red)
    #else
      self.fixedSize()
    #endif
  }
}

struct AppearanceRoot: ViewModifier {
  @AppStorage(AppearanceMode.key) private var mode: AppearanceMode = .system
  func body(content: Content) -> some View {
    content.foregroundStyle(Ink.fg).tint(Ink.red)
      #if os(macOS)
        .onChange(of: mode, initial: true) { _, new in new.apply() }
      #else
        .preferredColorScheme(mode.scheme)
      #endif
  }
}

struct Desk: View {
  var body: some View {
    LinearGradient(colors: [Ink.top, Ink.board, Ink.board], startPoint: .top, endPoint: .bottom)
      .ignoresSafeArea().allowsHitTesting(false)
  }
}

// Glass belongs to navigation and tools. The photograph and paper have their
// own entirely separate Core Graphics drawing path.
struct GlassSurface<S: InsettableShape>: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) private var solid
  @Environment(\.colorSchemeContrast) private var contrast
  let shape: S
  let interactive: Bool
  let prominent: Bool
  @ViewBuilder func body(content: Content) -> some View {
    if solid || contrast == .increased {
      content.background(prominent ? Ink.action : Ink.base, in: shape)
        .overlay(
          shape.strokeBorder(Ink.fg.opacity(contrast == .increased ? 0.48 : 0.16), lineWidth: 1)
            .allowsHitTesting(false))
    } else if #available(macOS 26.0, iOS 26.0, *) {
      if prominent {
        content.glassEffect(.regular.tint(Ink.action).interactive(interactive), in: shape)
      } else {
        content.glassEffect(.regular.interactive(interactive), in: shape)
      }
    } else {
      content.background(prominent ? Ink.action : Color.clear, in: shape)
        .background(.regularMaterial, in: shape)
        .overlay(shape.strokeBorder(Ink.line, lineWidth: 0.75).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.08), radius: 5, y: 2)
    }
  }
}

struct ToolGlassGroup<Content: View>: View {
  @ViewBuilder let content: Content
  @ViewBuilder var body: some View {
    if #available(macOS 26.0, iOS 26.0, *) {
      GlassEffectContainer(spacing: 5) { content }
    } else {
      content
    }
  }
}

struct PaletteSurface: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) var solid
  @Environment(\.colorSchemeContrast) var contrast
  @ViewBuilder func body(content: Content) -> some View {
    let radius: CGFloat = isTablet ? 16 : 12
    if #available(iOS 26.0, macOS 26.0, *) {
      surface(
        content,
        in: ConcentricRectangle(corners: .concentric(minimum: .fixed(radius)), isUniform: true))
    } else {
      surface(content, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
  }
  func surface<S: Shape>(_ content: Content, in panel: S) -> some View {
    content.background {
      if solid || contrast == .increased {
        panel.fill(Ink.base)
      } else {
        panel.fill(.regularMaterial).overlay(panel.fill(Ink.base.opacity(0.20)))
      }
    }
    .clipShape(panel)
    .contentShape(panel)
    .overlay(
      panel.stroke(contrast == .increased ? Ink.sub : Ink.rim.opacity(0.29), lineWidth: 0.75)
        .allowsHitTesting(false)
    )
    .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
  }
}

extension View {
  func glassSurface<S: InsettableShape>(
    _ shape: S, interactive: Bool = false, prominent: Bool = false
  ) -> some View {
    modifier(GlassSurface(shape: shape, interactive: interactive, prominent: prominent))
      .background {
        // Block taps in the glass padding, but never in the space between groups.
        Color.clear.contentShape(shape).onTapGesture {}.accessibilityHidden(true)
      }
  }
  func paletteSurface() -> some View { modifier(PaletteSurface()) }
}
struct ExitPreview: View {
  let exit: () -> Void
  var body: some View {
    Button(action: exit) {
      Image(systemName: "xmark").font(.system(size: isTablet ? 18 : 14, weight: .semibold))
        .frame(width: isTablet ? 44 : 36, height: isTablet ? 44 : 36).foregroundStyle(.primary)
        .contentShape(Circle())
    }.buttonStyle(.plain).glassSurface(Circle(), interactive: true)
      .accessibilityLabel("退出翻阅").help("退出翻阅").padding(12)
  }
}
