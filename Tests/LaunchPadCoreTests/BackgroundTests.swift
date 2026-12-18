import Foundation
import Testing
@testable import LaunchPadCore

@Suite("Fundo do launcher")
struct BackgroundTests {
    @Test func hexRoundTrip() {
        #expect(RGBColor(hex: "#1C2541")?.hex == "#1C2541")
        #expect(RGBColor(hex: "abc")?.hex == "#AABBCC")
        #expect(RGBColor(hex: "zzz") == nil)
        #expect(RGBColor(hex: "#12345") == nil)
    }

    @Test func choiceMapsToModeAndBlur() {
        var s = LauncherSettings()
        s.backgroundChoice = .wallpaper
        #expect(s.backgroundMode == .wallpaper && s.blurWallpaper == false)
        s.backgroundChoice = .blurredWallpaper
        #expect(s.backgroundMode == .wallpaper && s.blurWallpaper == true)
        s.backgroundChoice = .custom
        #expect(s.backgroundMode == .custom && s.backgroundChoice == .custom)
    }

    @Test func dimDefaultsPerChoice() {
        var s = LauncherSettings()
        s.backgroundChoice = .blurredWallpaper
        #expect(s.effectiveBackgroundDim == 0.26)
        s.backgroundChoice = .wallpaper
        #expect(s.effectiveBackgroundDim == 0)       // original: aparece como é
        s.backgroundDim = 2
        #expect(s.effectiveBackgroundDim == 0.7)
    }

    @Test func oldGlassModeMigratesToWallpaper() throws {
        let json = #"{"backgroundMode":"glass","glassIntensity":0.4,"blurWallpaper":true}"#
        let s = try JSONDecoder().decode(LauncherSettings.self, from: Data(json.utf8))
        #expect(s.backgroundMode == .wallpaper)
        #expect(s.backgroundChoice == .blurredWallpaper)
    }

    @Test func customBackgroundRoundTripAndNormalize() throws {
        var s = LauncherSettings()
        s.customBackground = CustomBackground(style: .radial, colors: ["#ff0000", "nope", "#00ff00", "#0000ff", "#ffffff"], angle: -90)
        #expect(s.customBackground.colors == ["#FF0000", "#00FF00", "#0000FF"])
        #expect(s.customBackground.angle == 270)
        let data = try JSONEncoder().encode(s)
        let back = try JSONDecoder().decode(LauncherSettings.self, from: data)
        #expect(back.customBackground == s.customBackground)
    }

    @Test func solidUsesFirstColorAndGradientNeedsTwo() {
        #expect(CustomBackground(style: .solid, colors: ["#111111", "#222222"]).rgbColors.count == 1)
        #expect(CustomBackground(style: .linear, colors: ["#111111"]).rgbColors.count == 2)
        #expect(CustomBackground(style: .linear, colors: []).colors == ["#1C2541"])
    }

    @Test func linearPointsFollowAngle() {
        let right = CustomBackground(style: .linear, colors: ["#000000", "#FFFFFF"], angle: 0).linearPoints
        #expect(abs(right.start.x - 0) < 1e-9 && abs(right.end.x - 1) < 1e-9 && abs(right.start.y - 0.5) < 1e-9)
        let up = CustomBackground(style: .linear, colors: ["#000000", "#FFFFFF"], angle: 90).linearPoints
        #expect(abs(up.start.y - 1) < 1e-9 && abs(up.end.y - 0) < 1e-9)   // de baixo para cima (y cresce para baixo)
    }

    @Test func corruptCustomBackgroundFallsBack() throws {
        let json = #"{"backgroundMode":"custom","customBackground":{"style":"spiral","colors":[1,2],"angle":"x"}}"#
        let s = try JSONDecoder().decode(LauncherSettings.self, from: Data(json.utf8))
        #expect(s.backgroundMode == .custom)
        #expect(s.customBackground.style == .linear)
        #expect(!s.customBackground.rgbColors.isEmpty)
    }
}

@Suite("Fundo com imagem escolhida")
struct CustomImageBackgroundTests {
    @Test func imageChoiceRoundTrip() throws {
        var s = LauncherSettings()
        s.backgroundChoice = .image
        s.customImagePath = "/tmp/fundo.jpg"
        s.blurCustomImage = false
        #expect(s.backgroundMode == .image && s.usesImageBackground && !s.backgroundImageBlurred)
        #expect(s.effectiveBackgroundDim == 0)
        s.blurCustomImage = true
        #expect(s.backgroundImageBlurred && s.effectiveBackgroundDim == 0.26)
        let back = try JSONDecoder().decode(LauncherSettings.self, from: JSONEncoder().encode(s))
        #expect(back.backgroundChoice == .image && back.customImagePath == "/tmp/fundo.jpg" && back.blurCustomImage)
    }

    @Test func wallpaperBlurIndependentFromImageBlur() {
        var s = LauncherSettings()
        s.blurCustomImage = false
        s.backgroundChoice = .blurredWallpaper
        #expect(s.backgroundImageBlurred)
        #expect(LauncherSettings().customImagePath == nil)
    }
}
