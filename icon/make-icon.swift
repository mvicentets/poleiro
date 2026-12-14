// Gera o ícone do Poleiro: swift icon/make-icon.swift <saída.png> [tamanho]
// Uma pílula preta (a "ilha") com um passarinho pousado nela, sobre um degradê.
import AppKit

let out = CommandLine.arguments[1]
let S = CGFloat(Double(CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "1024")!)
let k = S / 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.scaleBy(x: k, y: k)

func rgb(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255,
            blue: CGFloat(h & 255) / 255, alpha: a)
}
func grad(_ colors: [CGColor], _ from: CGPoint, _ to: CGPoint) {
    let g = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: nil)!
    ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}
func glow(_ c: CGColor, _ p: CGPoint, _ r: CGFloat) {
    let g = CGGradient(colorsSpace: cs, colors: [c, c.copy(alpha: 0)!] as CFArray, locations: nil)!
    ctx.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: r, options: [])
}

// Fundo: "squircle" do macOS (824 px na grade de 1024) com sombra.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0x000000, 0.35))
ctx.addPath(tilePath); ctx.setFillColor(rgb(0x1B1640)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tilePath); ctx.clip()
grad([rgb(0x2E1D66), rgb(0x123F73)], CGPoint(x: 200, y: 924), CGPoint(x: 824, y: 100))
glow(rgb(0xF0708C, 0.65), CGPoint(x: 230, y: 230), 420)
glow(rgb(0x5BC0F0, 0.55), CGPoint(x: 860, y: 300), 380)
glow(rgb(0xFFFFFF, 0.10), CGPoint(x: 512, y: 900), 380)

// A ilha: pílula preta.
let pill = CGRect(x: 192, y: 330, width: 640, height: 168)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: rgb(0x000000, 0.45))
ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 84, cornerHeight: 84, transform: nil))
ctx.setFillColor(rgb(0x050507)); ctx.fillPath()
ctx.restoreGState()
// brilho sutil na borda de cima
ctx.addPath(CGPath(roundedRect: pill.insetBy(dx: 2, dy: 2), cornerWidth: 82, cornerHeight: 82, transform: nil))
ctx.setStrokeColor(rgb(0xFFFFFF, 0.10)); ctx.setLineWidth(3); ctx.strokePath()

// capa do álbum
let art = CGRect(x: pill.minX + 40, y: pill.midY - 48, width: 96, height: 96)
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: art, cornerWidth: 22, cornerHeight: 22, transform: nil)); ctx.clip()
grad([rgb(0xFF4F7B), rgb(0x7A5CFF)], CGPoint(x: art.minX, y: art.maxY), CGPoint(x: art.maxX, y: art.minY))
ctx.restoreGState()

// equalizador
let heights: [CGFloat] = [52, 84, 104, 70]
for (i, h) in heights.enumerated() {
    let x = pill.maxX - 74 - CGFloat(heights.count - 1 - i) * 30
    let r = CGRect(x: x, y: pill.midY - h / 2, width: 16, height: h)
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: 8, cornerHeight: 8, transform: nil))
}
ctx.setFillColor(rgb(0x34D466)); ctx.fillPath()

// O passarinho, pousado no topo da pílula.
let perchY = pill.maxY
let bx: CGFloat = 470            // centro do corpo
// patinhas
ctx.setStrokeColor(rgb(0xF08A2B)); ctx.setLineWidth(11); ctx.setLineCap(.round)
for dx in [-22, 18] as [CGFloat] {
    ctx.move(to: CGPoint(x: bx + dx, y: perchY + 46)); ctx.addLine(to: CGPoint(x: bx + dx - 6, y: perchY + 4))
}
ctx.strokePath()

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: rgb(0x000000, 0.35))
let bird = CGMutablePath()
// cauda
bird.move(to: CGPoint(x: bx - 100, y: perchY + 95))
bird.addLine(to: CGPoint(x: bx - 235, y: perchY + 118))
bird.addLine(to: CGPoint(x: bx - 215, y: perchY + 168))
bird.addLine(to: CGPoint(x: bx - 95, y: perchY + 160))
bird.closeSubpath()
// corpo e cabeça
bird.addEllipse(in: CGRect(x: bx - 140, y: perchY + 30, width: 260, height: 190))
bird.addEllipse(in: CGRect(x: bx + 40, y: perchY + 150, width: 150, height: 140))
// sombra uma vez, para a silhueta toda
ctx.addPath(bird); ctx.setFillColor(rgb(0xFF9A3C)); ctx.fillPath()
ctx.restoreGState()
// cada parte com o degradê, sem buracos onde se sobrepõem
var parts: [CGPath] = []
let tail = CGMutablePath()
tail.move(to: CGPoint(x: bx - 100, y: perchY + 95))
tail.addLine(to: CGPoint(x: bx - 235, y: perchY + 118))
tail.addLine(to: CGPoint(x: bx - 215, y: perchY + 168))
tail.addLine(to: CGPoint(x: bx - 95, y: perchY + 160))
tail.closeSubpath()
parts.append(tail)
parts.append(CGPath(ellipseIn: CGRect(x: bx - 140, y: perchY + 30, width: 260, height: 190), transform: nil))
parts.append(CGPath(ellipseIn: CGRect(x: bx + 40, y: perchY + 150, width: 150, height: 140), transform: nil))
for part in parts {
    ctx.saveGState()
    ctx.addPath(part); ctx.clip()
    grad([rgb(0xFFD84D), rgb(0xFF9A3C)], CGPoint(x: bx, y: perchY + 300), CGPoint(x: bx, y: perchY + 30))
    ctx.restoreGState()
}

// asa
ctx.saveGState()
ctx.translateBy(x: bx - 30, y: perchY + 130); ctx.rotate(by: -0.28)
ctx.addEllipse(in: CGRect(x: -90, y: -46, width: 170, height: 92))
ctx.setFillColor(rgb(0xF07F2A)); ctx.fillPath()
ctx.restoreGState()


// bico
ctx.move(to: CGPoint(x: bx + 180, y: perchY + 238))
ctx.addLine(to: CGPoint(x: bx + 238, y: perchY + 218))
ctx.addLine(to: CGPoint(x: bx + 182, y: perchY + 200))
ctx.closePath(); ctx.setFillColor(rgb(0xF0662B)); ctx.fillPath()

// olho
ctx.addEllipse(in: CGRect(x: bx + 122, y: perchY + 222, width: 30, height: 30))
ctx.setFillColor(rgb(0x14121F)); ctx.fillPath()
ctx.addEllipse(in: CGRect(x: bx + 136, y: perchY + 238, width: 10, height: 10))
ctx.setFillColor(rgb(0xFFFFFF)); ctx.fillPath()

ctx.restoreGState()

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
