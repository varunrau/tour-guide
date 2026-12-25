#!/bin/bash
# Renders the launch screen's image from the icon drawing in LaunchArt.swift, so the two always match.
# Run it after changing that drawing.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sed '/^\/\/\/ What opens the app/,$d' ios/TourGuide/LaunchArt.swift > "$work/art.swift"
cat > "$work/main.swift" <<'SWIFT'
import SwiftUI
import AppKit

@MainActor func save(_ name: String, scale: CGFloat) {
    let renderer = ImageRenderer(content: IconArt().frame(width: 1024.0 / 3, height: 1024.0 / 3))
    renderer.scale = scale
    let png = NSBitmapImageRep(cgImage: renderer.cgImage!).representation(using: .png, properties: [:])!
    try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1] + "/" + name))
}
MainActor.assumeIsolated {
    save("launch@3x.png", scale: 3)
    save("launch@2x.png", scale: 2)
}
SWIFT
swiftc -O -o "$work/render" "$work/art.swift" "$work/main.swift"
"$work/render" ios/TourGuide/Assets.xcassets/LaunchIcon.imageset
