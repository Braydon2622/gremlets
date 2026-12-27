// Draws the 1024×1024 app icon: Kindlet's idle frame, crisp, on a day sky over moss.
// swift ios/scripts/make-icon.swift <sheet.png> <out.png>
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
let a = CommandLine.arguments
let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil)!
let sheet = CGImageSourceCreateImageAtIndex(src, 0, nil)!
let frame = sheet.cropping(to: CGRect(x: 0, y: 0, width: 32, height: 32))!
let n = 1024
let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let sky = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [CGColor(red: 0.95, green: 0.97, blue: 0.90, alpha: 1), CGColor(red: 0.69, green: 0.86, blue: 0.95, alpha: 1)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: n), options: [])
ctx.setFillColor(CGColor(red: 0.33, green: 0.55, blue: 0.29, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: n, height: 200))
ctx.setFillColor(CGColor(red: 0.47, green: 0.71, blue: 0.38, alpha: 1)); ctx.fill(CGRect(x: 0, y: 200, width: n, height: 48))
for i in stride(from: 0, to: n, by: 64) { ctx.fill(CGRect(x: i, y: 248, width: 32, height: i % 128 == 0 ? 24 : 12)) }
ctx.interpolationQuality = .none
let s = 24 // 32 px × 24 = 768
ctx.draw(frame, in: CGRect(x: (n - 32 * s) / 2, y: 205, width: 32 * s, height: 32 * s))
let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(out, ctx.makeImage()!, nil)
CGImageDestinationFinalize(out)
