// Zeichnet das App-Icon: das Activi-Zeichen weiß auf dem Dunkelblau aus `Theme`.
// `scripts/app_bauen.py` übersetzt diese Datei zusammen mit `Theme.swift`, damit Zeichen und Farben
// nur einmal im Repo stehen. Aufruf: icon <Ordner.iconset>
import AppKit
import SwiftUI

extension Bundle {
    /// Legt sonst SwiftPM an. `Theme` braucht es zum Übersetzen, das Icon enthält keine Schrift.
    static var module: Bundle { .main }
}

/// Maße nach Apples Vorlage: 824 von 1024 Punkten, Eckenradius 185.
let canvas: CGFloat = 1024
let icon = ZStack {
    RoundedRectangle(cornerRadius: 185, style: .continuous)
        .fill(Theme.accent)
        .frame(width: 824, height: 824)
    Mark()
        .fill(Theme.onAccent)
        .frame(width: 460, height: 460 * Mark.size.height / Mark.size.width)
        // Die Spitze des „A“ ist leichter als sein Fuß, gerade gemittelt säße es zu tief.
        .offset(y: -24)
}
.frame(width: canvas, height: canvas)
.environment(\.colorScheme, .light)

let folder = URL(filePath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let renderer = ImageRenderer(content: icon)
        renderer.scale = CGFloat(points * scale) / canvas
        guard let image = renderer.cgImage,
            let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { fatalError("Icon mit \(points) Punkten ließ sich nicht zeichnen") }
        let suffix = scale == 2 ? "@2x" : ""
        try data.write(to: folder.appending(path: "icon_\(points)x\(points)\(suffix).png"))
    }
}
