import SwiftUI

private func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
private func rnd(_ index: Int) -> Double { Painter.random(index) }
private func mix(_ a: RGB, _ b: RGB, _ part: Double) -> RGB { Painter.mix(a, b, part) }
private let white = Painter.white, black = Painter.black

/// Jeden rysunek: miejsce, postęp od 0 do 1 i kolor timera.
struct Artwork {
    let paint: Painter
    let width: Double
    let height: Double
    let done: Double
    let isOn: Bool
    let color: RGB
    let tick: Int

    /// Setna część mniejszego wymiaru.
    private var unit: Double { min(width, height) / 100 }

    private func stars(_ count: Int) {
        for index in 0..<count {
            let radius = (0.25 + 0.55 * rnd(index + 300)) * unit
            paint.dot(rnd(index + 1) * width, rnd(index + 100) * height, radius, [1, 1, 0.92, 0.35 + 0.6 * rnd(index + 200)])
        }
    }

    // MARK: Planeta z księżycem

    func planet() {
        let u = unit, x = width / 2, y = height / 2, radius = 36 * u, orbit = 45 * u
        stars(40)
        paint.oval(x, y, radius * 1.22, radius * 1.22, paint.radial(x, y, radius * 0.9, radius * 1.22, [(0, color + [0.55]), (1, color + [0])]))
        paint.oval(x, y, radius, radius, paint.radial(x - radius * 0.25, y - radius * 0.3, 0, radius * 1.35,
                                                      [(0, mix(color, white, 0.35)), (0.55, color), (1, mix(color, black, 0.45))]))
        let inside = paint.clipped(Painter.oval(x, y, radius, radius))
        for band in 0..<5 {
            let shift = -0.72 + 0.36 * Double(band) + 0.1 * rnd(band + 7)
            let points = (0...40).map { step -> CGPoint in
                let side = Double(step) / 20 - 1
                let wave = sin(Double(step) * 0.35 + Double(band)) * 0.03 + side * side * 0.1
                return at(x + side * radius * 1.1, y + (shift + wave) * radius)
            }
            inside.line(points, mix(color, band % 2 == 1 ? black : white, 0.3) + [0.35], radius * (0.07 + 0.06 * rnd(band + 40)))
        }
        paint.arc(x, y, orbit, 0, 1, [1, 1, 1, 0.22], 2.2 * u)
        guard done < 1 else { return }
        paint.arc(x, y, orbit, done, 1, color + [0.35], 7 * u)
        paint.arc(x, y, orbit, done, 1, white, 3.6 * u)
        let angle = done * 2 * .pi - .pi / 2, mx = x + orbit * cos(angle), my = y + orbit * sin(angle)
        paint.oval(mx, my, 5 * u, 5 * u, paint.radial(mx - 1.5 * u, my - 1.5 * u, 0, 6.5 * u, [(0, white), (0.6, [0.8, 0.8, 0.84]), (1, [0.4, 0.4, 0.46])]))
        paint.dot(mx + 1.5 * u, my + 0.6 * u, 1.1 * u, [0.55, 0.55, 0.6])
        paint.dot(mx - 1.6 * u, my + 1.8 * u, 0.8 * u, [0.6, 0.6, 0.65])
    }

    // MARK: Klepsydra

    func hourglass() {
        let u = unit, tall = height * 0.98, wide = min(width * 0.96, tall * 0.72), x = width / 2
        let top = (height - tall) / 2, cap = tall * 0.075, radius = wide * 0.4
        let glassTop = top + cap, glassBottom = top + tall - cap, half = (glassBottom - glassTop) / 2, middle = glassTop + half
        for side in [-1.0, 1.0] {
            let post = x + side * wide * 0.45, thick = wide * 0.045
            paint.box(post - thick / 2, glassTop, thick, glassBottom - glassTop, thick / 3,
                      paint.across(post - thick / 2, post + thick / 2, [(0, [0.45, 0.26, 0.11]), (0.35, [0.82, 0.56, 0.31]), (1, [0.36, 0.2, 0.08])]))
            for place in [0.12, 0.5, 0.88] {
                paint.oval(post, glassTop + (glassBottom - glassTop) * place, thick * 0.85, thick * 0.6,
                           paint.across(post - thick, post + thick, [(0, [0.45, 0.26, 0.11]), (0.35, [0.86, 0.6, 0.34]), (1, [0.36, 0.2, 0.08])]))
            }
        }
        /// Brzeg szkła: część wysokości połówki i strona.
        func edge(upper: Bool, _ part: Double, _ scale: Double) -> CGPoint {
            let place = upper ? part : 1 - part
            return at(x + radius * TileStyle.bulb(place) * scale, (upper ? glassTop : middle) + half * part)
        }
        let parts = (0...40).map { Double($0) / 40 }
        var glass: [CGPoint] = parts.map { edge(upper: true, $0, -1) }
        glass += parts.map { edge(upper: false, $0, -1) }
        let opposite: [CGPoint] = glass.reversed().map { at(2 * x - $0.x, $0.y) }
        glass += opposite
        let tint: RGB = [0.55, 0.75, 0.9]
        paint.fill(glass, paint.across(x - radius, x + radius, [(0, tint + [0.34]), (0.3, tint + [0.12]), (0.7, tint + [0.1]), (1, tint + [0.3])]))
        sand(paint.clipped(Painter.path(glass)), x, radius, glassTop, glassBottom, half)
        // Odblaski na szkle.
        paint.line((4..<24).map { edge(upper: true, Double($0) / 40, -0.8) }, [1, 1, 1, 0.55], 2 * u)
        paint.line((18..<36).map { edge(upper: false, Double($0) / 40, -0.8) }, [1, 1, 1, 0.45], 2 * u)
        paint.line((6..<18).map { edge(upper: true, Double($0) / 40, 0.86) }, [1, 1, 1, 0.25], 1.1 * u)
        paint.line(glass, [0.9, 0.97, 1, 0.95], 1.2 * u, closed: true)
        for y in [top, glassBottom] {
            paint.box(x - wide / 2, y, wide, cap, cap * 0.35, paint.down(y, y + cap, [(0, [0.78, 0.52, 0.28]), (0.35, [0.62, 0.38, 0.18]), (1, [0.34, 0.19, 0.08])]))
            for grain in 0..<3 {
                let level = y + cap * (0.3 + 0.2 * Double(grain))
                let points = (0...12).map { step -> CGPoint in
                    let place = Double(step), wave: Double = sin(place * 1.3 + Double(grain) * 2)
                    return at(x + wide * (0.92 * place / 12 - 0.46), level + wave * cap * 0.05)
                }
                paint.line(points, [0.28, 0.15, 0.06, 0.45], 0.35 * u)
            }
            paint.line([at(x - wide * 0.46, y + cap * 0.14), at(x + wide * 0.46, y + cap * 0.14)], [1, 0.85, 0.6, 0.6], 0.6 * u)
        }
    }

    private func sand(_ inside: Painter, _ x: Double, _ radius: Double, _ glassTop: Double, _ glassBottom: Double, _ half: Double) {
        let u = unit, middle = glassTop + half, light: RGB = [1, 0.93, 0.72]
        let shading = inside.across(x - radius, x + radius, [(0, [0.7, 0.47, 0.2]), (0.32, [0.99, 0.84, 0.55]), (0.6, [0.93, 0.72, 0.4]), (1, [0.58, 0.37, 0.15])])
        let upper = TileStyle.topLevel(1 - done), lower = TileStyle.bottomLevel(done)
        let pile = half * 0.22 * min(1, lower * 5) * (1 - 0.55 * lower)
        let sides = (0...40).map { Double($0) / 20 - 1 }
        if done < 1 {
            // Piasek zapada się pośrodku.
            let y = glassTop + half * upper, dip = half * 0.1 * min(1, (1 - upper) * 3) * (done > 0 ? 1 : 0.15)
            let surface = sides.map { side -> CGPoint in
                let bell: Double = exp(-pow(side * 2.6, 2))
                return at(x + side * radius, y + dip * (bell * 1.2 - 0.2))
            }
            let corners: [CGPoint] = [at(x + radius, middle), at(x - radius, middle)]
            inside.fill(surface + corners, shading)
            inside.line(surface, light, 0.9 * u)
        }
        if done > 0 {
            // Na dole usypuje się stożek.
            let y = glassBottom - half * lower
            let surface = sides.map { side -> CGPoint in
                let bell: Double = exp(-pow(side * 2, 2))
                return at(x + side * radius, y + pile * (0.35 - bell))
            }
            let corners: [CGPoint] = [at(x + radius, glassBottom), at(x - radius, glassBottom)]
            inside.fill(surface + corners, shading)
            inside.line(surface, light, 0.9 * u)
            if isOn, done < 1 {
                let tip = y - pile * 0.65
                inside.box(x - 0.8 * u, middle - half * 0.02, 1.6 * u, tip - middle, 0.8 * u, inside.flat([0.98, 0.82, 0.52]))
                for index in 0..<14 {
                    let seed = index + tick % 50 * 20
                    let place: Double = 0.35 + 0.65 * rnd(seed + 520), side: Double = (rnd(seed + 500) - 0.5) * 4 * u
                    inside.dot(x + side, middle + (tip - middle) * place, 0.45 * u, [1, 0.88, 0.6])
                }
            }
        }
        for index in 0..<Int(420 * min(1, u / 2.2)) {
            let side = rnd(index + 1700) * 2 - 1, y = glassTop + (glassBottom - glassTop) * rnd(index + 900)
            let isInSand: Bool
            if y < middle {
                isInSand = done < 1 && y > glassTop + half * upper + half * 0.1
            } else {
                let bell: Double = exp(-pow(side * 2, 2))
                let surface: Double = glassBottom - half * lower + 1.5 * u - pile * (bell - 0.35)
                isInSand = done > 0 && y > surface
            }
            guard isInSand else { continue }
            inside.dot(x + side * radius, y, (0.22 + 0.3 * rnd(index + 2500)) * u, rnd(index + 3300) > 0.5 ? [1, 0.95, 0.75, 0.75] : [0.45, 0.27, 0.1, 0.6])
        }
    }

    // MARK: Świeca

    func candle() {
        let u = unit, x = width / 2, wide = min(width * 0.34, height * 0.27), plate = height * 0.12, flame = height * 0.27
        let full = height - plate - flame, base = height - plate * 0.75
        let rest = max(full * (1 - done), height * 0.02), top = base - rest, round = wide * 0.13
        let isLit = isOn && done < 1
        if isLit {
            let y = top - flame * 0.45, glow = flame * (1.45 + 0.1 * rnd(tick % 97))
            paint.oval(x, y, glow, glow, paint.radial(x, y, 0, glow, [(0, [1, 0.72, 0.25, 0.55]), (0.4, [1, 0.5, 0.1, 0.22]), (1, [1, 0.4, 0, 0])]))
        }
        paint.oval(x, base + plate * 0.18, wide * 1.12, plate * 0.5,
                   paint.across(x - wide * 1.1, x + wide * 1.1, [(0, [0.45, 0.32, 0.1]), (0.3, [1, 0.86, 0.45]), (0.6, [0.82, 0.62, 0.24]), (1, [0.38, 0.26, 0.08])]))
        paint.oval(x, base + plate * 0.02, wide * 0.98, plate * 0.36,
                   paint.across(x - wide, x + wide, [(0, [0.36, 0.25, 0.08]), (0.5, [0.7, 0.52, 0.2]), (1, [0.3, 0.2, 0.06])]))
        paint.outline(x + wide * 1.22, base + plate * 0.1, plate * 0.3, plate * 0.3, [0.88, 0.7, 0.32], 1.6 * u)
        // Blady cień pierwotnej długości.
        if done > 0 { paint.box(x - wide / 2, base - full, wide, full, round, paint.flat([1, 1, 1, 0.13])) }
        let light = mix(color, white, 0.45), shade = mix(color, black, 0.1)
        let bottom = (0...12).map { step -> CGPoint in
            let angle = Double(step) / 12 * .pi
            return at(x - wide / 2 * cos(angle), base + round * sin(angle))
        }
        var body: [CGPoint] = [at(x - wide / 2, top), at(x - wide / 2, base)]
        body += bottom
        body.append(at(x + wide / 2, top))
        paint.fill(body, paint.across(x - wide / 2, x + wide / 2, [(0, mix(color, black, 0.25)), (0.28, light), (0.6, color), (1, mix(color, black, 0.5))]))
        if isLit, rest > height * 0.08 {
            paint.clipped(Painter.path(body)).oval(x, top, wide * 0.7, wide * 0.7, paint.radial(x, top, 0, wide * 0.7, [(0, [1, 0.8, 0.4, 0.75]), (1, [1, 0.6, 0.2, 0])]))
        }
        if isOn {
            for (place, part) in [(-0.4, 0.3), (-0.18, 0.14), (0.3, 0.38), (0.44, 0.18)] {
                let length = min(rest * 0.8, full * part), thick = wide * 0.075, side = x + place * wide
                let wax = paint.across(side - thick, side + thick, [(0, light), (1, shade)])
                paint.box(side - thick, top - round * 0.2, thick * 2, length, thick, wax)
                paint.oval(side, top + length - thick * 1.1, thick * 1.2, thick * 1.5, wax)
            }
        }
        paint.oval(x, top, wide / 2, round, paint.flat(mix(color, white, 0.35)))
        paint.oval(x, top + round * 0.1, wide * 0.38, round * 0.68, paint.flat(isOn ? mix(color, white, 0.75) : shade))
        paint.line([at(x, top + round * 0.1), at(x + 0.4 * u, top - flame * 0.12), at(x + 1.4 * u, top - flame * 0.22)],
                   isOn ? [0.25, 0.15, 0.1] : [0.75, 0.7, 0.65], 1.5 * u)
        guard isLit else { return }
        // Płomień lekko się kołysze.
        let sway = (rnd(tick % 89 + 11) - 0.5) * 4 * u
        func fire(_ size: Double, _ from: Double, _ to: Double) -> [CGPoint] {
            func edge(_ side: Double) -> [CGPoint] {
                (0...24).map { step in
                    let part = Double(step) / 24
                    let round: Double = pow(sin(Double.pi * part), 0.9), narrow: Double = pow(1 - part, 0.35)
                    let wide: Double = size * round * narrow * 1.35
                    return at(x + side * wide + part * part * sway, from - (from - to) * part)
                }
            }
            let right: [CGPoint] = edge(1).reversed()
            return edge(-1) + right
        }
        let low = top - flame * 0.06, high = top - flame * 0.95, core = low - flame * 0.62
        paint.fill(fire(flame * 0.21, low, high), paint.down(low, high, [(0, [0.35, 0.5, 1, 0.85]), (0.18, [1, 0.62, 0.12]), (0.55, [1, 0.78, 0.2]), (1, [1, 0.45, 0.05])]))
        paint.fill(fire(flame * 0.12, low - flame * 0.05, core), paint.down(low, core, [(0, [1, 0.85, 0.45]), (0.4, [1, 1, 0.85]), (1, [1, 0.9, 0.45])]))
    }

    // MARK: Zaćmienie

    func eclipse() {
        let u = unit, radius = min(height * 0.33, width * 0.21), distance = TileStyle.eclipseDistance(done)
        let x = width / 2 - distance * radius * 0.5, y = height / 2
        stars(45)
        paint.oval(x, y, radius * 1.55, radius * 1.55, paint.radial(x, y, radius * 0.85, radius * 1.55, [(0, [1, 0.8, 0.35, 0.95]), (0.35, [1, 0.55, 0.12, 0.45]), (1, [1, 0.35, 0, 0])]))
        for ray in 0..<28 {
            let angle = Double(ray) / 28 * 2 * .pi + rnd(ray) * 0.15, length = radius * (1.12 + 0.4 * rnd(ray + 50)), root = radius * 0.98
            func point(_ away: Double, _ turn: Double) -> CGPoint { at(x + away * cos(turn), y + away * sin(turn)) }
            let shape: [CGPoint] = [point(root, angle - 0.06), point(length, angle), point(root, angle + 0.06)]
            paint.fill(shape, paint.flat([1, 0.78, 0.3, 0.28]))
        }
        paint.oval(x, y, radius, radius, paint.radial(x, y, 0, radius, [(0, [1, 1, 0.88]), (0.55, [1, 0.9, 0.45]), (0.85, [1, 0.72, 0.15]), (1, [1, 0.55, 0.08])]))
        earth(x + distance * radius, y, radius * 1.03)
        paint.outline(x + distance * radius, y, radius * 1.03, radius * 1.03, [0.55, 0.85, 1, 0.9], 0.9 * u)
    }

    private func earth(_ x: Double, _ y: Double, _ radius: Double) {
        let lightX = x - radius * 0.35, lightY = y - radius * 0.3
        paint.oval(x, y, radius * 1.09, radius * 1.09, paint.radial(x, y, radius * 0.95, radius * 1.09, [(0, [0.45, 0.8, 1, 0.9]), (1, [0.3, 0.6, 1, 0])]))
        paint.oval(x, y, radius, radius, paint.radial(lightX, lightY, 0, radius * 1.5, [(0, [0.2, 0.52, 0.88]), (0.5, [0.07, 0.28, 0.62]), (1, [0.01, 0.06, 0.2])]))
        let inside = paint.clipped(Painter.oval(x, y, radius, radius))
        let ground = paint.down(y - radius, y + radius, [(0, [0.45, 0.66, 0.3]), (0.5, [0.28, 0.52, 0.22]), (1, [0.5, 0.45, 0.24])])
        let lands: [[Double]] = [[-0.28, -0.42, 0.34, 0.22], [-0.12, -0.18, 0.2, 0.24], [-0.05, 0.22, 0.2, 0.34], [-0.62, 0.02, 0.12, 0.3],
                                 [0.42, -0.38, 0.36, 0.24], [0.55, -0.08, 0.22, 0.2], [0.62, 0.42, 0.18, 0.13]]
        for (index, land) in lands.enumerated() {
            let seed = Double(index)
            let coast = (0..<40).map { step -> CGPoint in
                let angle = Double(step) / 40 * 2 * .pi
                let big: Double = 0.16 * sin(3 * angle + seed * 2), small: Double = 0.1 * sin(5 * angle + seed * 5)
                let rough: Double = 0.9 + big + small + 0.06 * sin(9 * angle + seed)
                let px: Double = land[0] + land[2] * cos(angle) * rough, py: Double = land[1] + land[3] * sin(angle) * rough
                return at(x + radius * px, y + radius * py)
            }
            inside.fill(coast, ground)
        }
        for cloud in 0..<9 {
            let level = y + (-0.8 + 0.2 * Double(cloud)) * radius, start = x + (rnd(cloud + 11) * 1.5 - 1) * radius
            for puff in 0..<6 {
                let place = Double(puff)
                inside.oval(start + place * radius * 0.085, level + sin(place * 0.9 + Double(cloud)) * radius * 0.035, radius * 0.075,
                            radius * (0.022 + 0.018 * rnd(cloud * 6 + puff)), inside.flat([1, 1, 1, 0.42]))
            }
        }
        inside.oval(x, y, radius * 1.02, radius * 1.02, paint.radial(lightX, lightY, radius * 0.4, radius * 1.55, [(0, [0, 0, 0.05, 0]), (1, [0, 0, 0.05, 0.85])]))
    }

    // MARK: Fazy Księżyca

    func moon() {
        let u = unit, x = width / 2, y = height / 2, radius = min(width, height) * 0.42, lit = 1 - done
        stars(50)
        paint.oval(x, y, radius * 1.25, radius * 1.25, paint.radial(x, y, radius * 0.95, radius * 1.25, [(0, [0.95, 0.95, 0.8, 0.4 * lit]), (1, [0.95, 0.95, 0.8, 0])]))
        moonFace(paint, x, y, radius, [[0.17, 0.18, 0.23], [0.12, 0.13, 0.17], [0.05, 0.05, 0.08]], 0.18)
        if lit > 0 {
            let bend = 1 - 2 * lit
            let angles = (0...30).map { (Double($0) / 30 - 0.5) * .pi }
            let edge: [CGPoint] = angles.map { at(x - radius * cos($0), y + radius * sin($0)) }
            let shadow: [CGPoint] = angles.reversed().map { at(x - bend * radius * cos($0), y + radius * sin($0)) }
            moonFace(paint.clipped(Painter.path(edge + shadow)), x, y, radius, [[1, 1, 0.94], [0.93, 0.92, 0.84], [0.72, 0.71, 0.66]], 0.55)
        }
        paint.outline(x, y, radius, radius, [0.75, 0.77, 0.85, 0.8], 0.8 * u)
    }

    private func moonFace(_ brush: Painter, _ x: Double, _ y: Double, _ radius: Double, _ tones: [RGB], _ strength: Double) {
        brush.oval(x, y, radius, radius, brush.radial(x - radius * 0.3, y - radius * 0.3, 0, radius * 1.5, [(0, tones[0]), (0.6, tones[1]), (1, tones[2])]))
        let inside = brush.clipped(Painter.oval(x, y, radius, radius))
        let seas: [[Double]] = [[-0.36, -0.36, 0.3], [-0.14, -0.44, 0.22], [0.14, -0.4, 0.22], [0.34, -0.18, 0.22], [0.46, 0.02, 0.16], [-0.48, -0.04, 0.28],
                                [-0.42, 0.24, 0.24], [0.08, 0.02, 0.14], [-0.12, 0.44, 0.17], [0.06, 0.48, 0.12], [0.5, 0.32, 0.12]]
        let gray: RGB = [0.45, 0.45, 0.5]
        for sea in seas {
            let sx = x + sea[0] * radius, sy = y + sea[1] * radius, size = sea[2] * radius
            inside.oval(sx, sy, size, size, inside.radial(sx, sy, 0, size, [(0, gray + [strength]), (0.55, gray + [strength * 0.75]), (1, gray + [0])]))
        }
        for crater in 0..<26 {
            let angle = rnd(crater + 5) * 2 * .pi, away = rnd(crater + 45).squareRoot() * 0.92 * radius
            let size = (0.02 + 0.05 * pow(rnd(crater + 85), 2)) * radius, cx = x + away * cos(angle), cy = y + away * sin(angle)
            inside.dot(cx, cy, size, [0.5, 0.5, 0.55, strength * 0.8])
            inside.arc(cx, cy, size, 0.55, 0.95, [1, 1, 0.97, strength], size * 0.35)
        }
    }

    // MARK: Zachód słońca

    func sunset() {
        let u = unit, horizon = height * 0.62, radius = height * 0.17, x = width / 2
        let y = height * 0.2 + (horizon + radius * 1.05 - height * 0.2) * done
        let frame = paint.clipped(Path(roundedRect: CGRect(x: 0, y: 0, width: width, height: height), cornerRadius: 6 * u))
        let high = mix([0.16, 0.46, 0.82], [0.05, 0.05, 0.2], min(1, done * 1.15))
        let low = mix(mix([0.72, 0.88, 0.98], [1, 0.62, 0.25], min(1, done * 1.8)), [0.42, 0.14, 0.32], max(0, done * 2.2 - 1.2))
        frame.box(0, 0, width, horizon + 1, 0, frame.down(0, horizon, [(0, high), (0.55, mix(high, low, 0.45)), (1, low)]))
        let sky = frame.clipped(Path(CGRect(x: 0, y: 0, width: width, height: horizon)))
        if done > 0.6 {
            for star in 0..<30 {
                sky.dot(rnd(star + 1) * width, rnd(star + 100) * horizon * 0.7, (0.3 + 0.5 * rnd(star + 300)) * u,
                        [1, 1, 0.95, (done - 0.6) * 2.4 * (0.5 + 0.5 * rnd(star + 9))])
            }
        }
        let sun = mix([1, 0.93, 0.45], [1, 0.36, 0.12], done)
        if done < 1 { sky.oval(x, y, radius * 2.3, radius * 2.3, sky.radial(x, y, radius * 0.8, radius * 2.3, [(0, [1, 0.86, 0.45, 0.75]), (1, [1, 0.6, 0.2, 0])])) }
        sky.oval(x, y, radius, radius, sky.radial(x, y, 0, radius, [(0, mix(sun, white, 0.55)), (0.8, sun), (1, mix(sun, [1, 0.4, 0], 0.35))]))
        let cloudColor = mix(white, [1, 0.62, 0.5], min(1, done * 1.4)) + [0.85 - 0.45 * done]
        for cloud in [[0.2, 0.24, 1], [0.8, 0.36, 0.8], [0.68, 0.13, 0.6]] {
            for puff in 0..<5 {
                let place = Double(puff - 2), lift = 2 - abs(place)
                let size = cloud[2], cx: Double = (cloud[0] + place * 0.035 * size) * width, cy: Double = (cloud[1] - 0.012 * lift) * height
                let rx: Double = 0.045 * width * size, ry: Double = (0.028 + 0.012 * lift) * height * size
                sky.oval(cx, cy, rx, ry, sky.flat(cloudColor))
            }
        }
        let sea = mix(mix([0.1, 0.42, 0.62], [0.55, 0.28, 0.3], min(1, done * 1.5)), [0.04, 0.06, 0.18], max(0, done * 2 - 1))
        let deep = height - horizon
        frame.box(0, horizon, width, deep, 0, frame.down(horizon, height, [(0, mix(sea, low, 0.35)), (1, mix(sea, black, 0.45))]))
        if done < 1 {
            for glint in 0..<14 {
                let part = Double(glint) / 13, seed = glint + 70 + tick % 3 * 14
                let wide: Double = radius * (0.95 - 0.35 * part + 0.5 * rnd(seed)) * (1 - 0.55 * done)
                frame.oval(x + (rnd(glint + 20) - 0.5) * radius * 0.3, horizon + deep * (part * 0.95 + 0.03), wide, (0.7 + 0.9 * part) * u,
                           frame.flat(mix(sun, white, 0.3) + [0.75 * (1 - 0.55 * done)]))
            }
        }
        for wave in 0..<22 {
            let wy = horizon + deep * rnd(wave + 400), wx = rnd(wave + 440) * width, length = (3 + 7 * rnd(wave + 480)) * u
            frame.line([at(wx, wy), at(wx + length * 0.5, wy - 0.6 * u), at(wx + length, wy)], [1, 1, 1, 0.25], 0.6 * u)
        }
        frame.line([at(0, horizon), at(width, horizon)], [1, 0.95, 0.85, 0.55], 0.7 * u)
    }

    // MARK: Drzewo

    func tree() {
        let size = min(height, width * 0.95), x = width / 2, ground = height * 0.93
        paint.oval(x, ground + height * 0.03, min(width * 0.48, size * 0.6), height * 0.055,
                   paint.down(ground - height * 0.03, height, [(0, [0.36, 0.62, 0.25]), (1, [0.12, 0.3, 0.1])]))
        paint.fill([at(x - size * 0.075, ground + height * 0.015), at(x - size * 0.035, ground - size * 0.12), at(x - size * 0.029, ground - size * 0.23),
                    at(x + size * 0.029, ground - size * 0.23), at(x + size * 0.035, ground - size * 0.12), at(x + size * 0.08, ground + height * 0.015)],
                   paint.across(x - size * 0.06, x + size * 0.06, [(0, [0.62, 0.42, 0.24]), (1, [0.3, 0.18, 0.09])]))
        var tips: [CGPoint] = []
        branch(at(x, ground - size * 0.22), -.pi / 2, size * 0.13, size * 0.055, 4, 1, &tips)
        let count = tips.count * 3 / 2, order = (0..<count).sorted { rnd($0 + 4000) < rnd($1 + 4000) }
        let gone = Set(order.prefix(Int((Double(count) * done).rounded())))
        let colors: [RGB] = [[0.55, 0.78, 0.25], [0.95, 0.75, 0.18], [0.96, 0.52, 0.12], [0.85, 0.28, 0.12], [0.72, 0.82, 0.3]]
        let leaf = size * 0.042
        for index in 0..<count {
            let tint = mix(colors[index % 5], rnd(index + 77) > 0.5 ? white : black, 0.12)
            if gone.contains(index) {
                let spread = min(width * 0.42, size * 0.52)
                let lx: Double = x + (rnd(index + 600) * 2 - 1) * spread, ly: Double = ground + height * (0.01 + 0.035 * rnd(index + 650))
                self.leaf(lx, ly, rnd(index + 700) * 6, leaf * 0.8, mix(tint, black, 0.12))
            } else {
                let tip = tips[index * 2 / 3]
                let dx: Double = (rnd(index + 800) - 0.5) * leaf * 3.4, dy: Double = (rnd(index + 850) - 0.5) * leaf * 3.4
                self.leaf(tip.x + dx, tip.y + dy, rnd(index + 900) * 6, leaf, tint)
            }
        }
        guard isOn, done < 1 else { return }
        // Trzy liście w locie, z każdą sekundą niżej.
        for index in 0..<3 {
            let turn = tick + index * 3, step = Double(turn % 9) / 9, seed = turn / 9 % 40 * 3 + index
            let lx: Double = x + (rnd(seed + 31) - 0.5) * size * 0.8 + sin(step * 8) * size * 0.03
            self.leaf(lx, ground - size * 0.5 * (1 - step), Double(turn) * 0.9, leaf, colors[index + 1])
        }
    }

    private func branch(_ from: CGPoint, _ angle: Double, _ length: Double, _ thick: Double, _ depth: Int, _ seed: Int, _ tips: inout [CGPoint]) {
        let to = at(from.x + cos(angle) * length, from.y + sin(angle) * length)
        let middle: Double = (from.x + to.x) / 2, off: Double = sin(angle) * length * 0.16 * (rnd(seed) - 0.5)
        let bend = at(middle + off, (from.y + to.y) / 2)
        paint.line([from, bend, to], depth % 2 == 1 ? [0.5, 0.33, 0.18] : [0.44, 0.28, 0.15], thick)
        if depth <= 2 { tips += [to, bend] }
        guard depth > 0 else { return }
        let turns = depth > 2 ? [-0.72, 0.04, 0.7] : [-0.55, 0.5]
        for (index, turn) in turns.enumerated() {
            let next = angle + turn + (rnd(seed * 3 + index) - 0.5) * 0.35
            let shorter = (depth == 4 ? 1.12 : 0.74) + 0.12 * rnd(seed * 5 + index)
            branch(to, next, length * shorter, thick * 0.62, depth - 1, seed * 3 + index + 1, &tips)
        }
    }

    private func leaf(_ x: Double, _ y: Double, _ angle: Double, _ size: Double, _ color: RGB) {
        let c = cos(angle), s = sin(angle)
        let shape = (0..<16).map { step -> CGPoint in
            let turn = Double(step) / 16 * 2 * .pi
            let along = cos(turn) * size, across = sin(turn) * size * 0.55 * (1 - 0.35 * cos(turn))
            return at(x + along * c - across * s, y + along * s + across * c)
        }
        paint.fill(shape, paint.flat(color))
        paint.line([at(x - size * c * 0.8, y - size * s * 0.8), at(x + size * c * 0.8, y + size * s * 0.8)], mix(color, black, 0.35) + [0.7], size * 0.12)
    }

    // MARK: Szklanka wody

    func water() {
        let u = unit, tall = height * 0.96, wide = min(width * 0.9, tall * 0.78), x = width / 2
        let top = height * 0.02, bottom = top + tall, round = wide * 0.075
        func half(_ y: Double) -> Double { wide / 2 * (1 - 0.17 * (y - top) / tall) }
        /// Zaokrąglone dno na podanej wysokości.
        func curve(_ y: Double, _ width: Double, _ depth: Double) -> [CGPoint] {
            (0...16).map { step in
                let angle = Double(step) / 16 * .pi
                return at(x - width * cos(angle), y + depth * sin(angle))
            }
        }
        let floor = bottom - tall * 0.07, full = top + tall * 0.13, level = full + (floor - full) * done
        let rim = top + round * 0.9, foot = curve(bottom - round * 0.2, half(bottom), round * 0.9)
        let tint: RGB = [0.7, 0.85, 0.95]
        let glass: [CGPoint] = [[at(x - half(top), rim)], foot, [at(x + half(top), rim)]].flatMap { $0 }
        paint.fill(glass,
                   paint.across(x - wide / 2, x + wide / 2, [(0, tint + [0.3]), (0.25, tint + [0.08]), (0.8, tint + [0.08]), (1, tint + [0.28])]))
        if done < 1 {
            var body: [CGPoint] = curve(floor, half(floor), round * 0.8)
            body.insert(at(x - half(level), level), at: 0)
            body.append(at(x + half(level), level))
            paint.fill(body, paint.down(level, floor + round, [(0, [0.38, 0.78, 0.98]), (0.5, [0.12, 0.52, 0.88]), (1, [0.04, 0.28, 0.62])]))
            paint.fill(body, paint.across(x - wide / 2, x + wide / 2, [(0, [0, 0.1, 0.35, 0.45]), (0.25, [1, 1, 1, 0.12]), (0.55, [1, 1, 1, 0]), (1, [0, 0.1, 0.35, 0.5])]))
            for bubble in 0..<22 {
                let y = level + (floor - level) * (0.12 + 0.85 * rnd(bubble + 30)), radius = (0.5 + 1.3 * rnd(bubble + 60)) * u
                let place = x + (rnd(bubble + 90) * 1.7 - 0.85) * half(y) * 0.95
                paint.outline(place, y, radius, radius, [1, 1, 1, 0.55], 0.35 * u)
                paint.dot(place - radius * 0.3, y - radius * 0.3, radius * 0.25, [1, 1, 1, 0.9])
            }
            paint.oval(x, level, half(level), round, paint.down(level - round, level + round, [(0, [0.45, 0.82, 1]), (1, [0.75, 0.94, 1])]))
            paint.outline(x, level, half(level), round, [0.95, 1, 1, 0.95], 0.9 * u)
            paint.line([at(x - half(level) * 0.55, level - round * 0.15), at(x - half(level) * 0.1, level - round * 0.35), at(x + half(level) * 0.3, level - round * 0.25)],
                       [1, 1, 1, 0.7], 0.7 * u)
        }
        let line: RGB = [0.92, 0.98, 1, 0.95]
        paint.line(glass, line, 1.5 * u)
        paint.outline(x, rim, half(top), round * 0.85, line, 1.2 * u)
        let a = top + tall * 0.2, b = top + tall * 0.75, c = top + tall * 0.25, d = top + tall * 0.5
        paint.line([at(x - half(a) * 0.82, a), at(x - half(b) * 0.8, b)], [1, 1, 1, 0.5], 2.4 * u)
        paint.line([at(x + half(c) * 0.86, c), at(x + half(d) * 0.86, d)], [1, 1, 1, 0.3], 1.2 * u)
    }
}
