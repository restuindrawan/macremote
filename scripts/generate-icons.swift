#!/usr/bin/env swift
// Generates the MacRemote icons: the shared app icon for iOS and macOS (Icon Composer
// format, so the system adds Liquid Glass and the dark, clear, and tinted appearances)
// and the menu bar icons for the companion.
// Usage: swift scripts/generate-icons.swift
//
// The artwork is an isometric pixel remote on a blueprint floor, in the greys of the
// OpenCode palette: a clickpad with a raised select button, three carved buttons,
// construction nodes on its corners, and dimension lines.

import Foundation

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let appIcon = root.appendingPathComponent("apps/Shared/AppIcon.icon")
let macAssets = root.appendingPathComponent("apps/MacRemote-macOS/Resources/Assets.xcassets")

// MARK: - Geometry

struct Point {
    var x, y: Double
}

/// Isometric projection: x runs down-right, y down-left, z up. `unit` is the length of
/// one grid unit in points.
struct Projection {
    var unit: Double
    var origin: Point

    func callAsFunction(_ x: Double, _ y: Double, _ z: Double = 0) -> Point {
        Point(
            x: origin.x + (x - y) * cos(.pi / 6) * unit,
            y: origin.y + (x + y) * sin(.pi / 6) * unit - z * unit
        )
    }

    /// A horizontal rectangle at height `z`.
    func face(_ box: Box, z: Double) -> [Point] {
        [self(box.x, box.y, z), self(box.maxX, box.y, z), self(box.maxX, box.maxY, z), self(box.x, box.maxY, z)]
    }

    /// The two sides a box shows to the viewer: right (+x) and front (+y).
    func sides(_ box: Box, top: Double, bottom: Double) -> (right: [Point], front: [Point]) {
        (
            [self(box.maxX, box.y, top), self(box.maxX, box.maxY, top), self(box.maxX, box.maxY, bottom), self(box.maxX, box.y, bottom)],
            [self(box.x, box.maxY, top), self(box.maxX, box.maxY, top), self(box.maxX, box.maxY, bottom), self(box.x, box.maxY, bottom)]
        )
    }

    /// The two inner walls a hole shows to the viewer: back (−y) and left (−x).
    func walls(_ box: Box, top: Double, depth: Double) -> (back: [Point], left: [Point]) {
        (
            [self(box.x, box.y, top), self(box.maxX, box.y, top), self(box.maxX, box.y, top - depth), self(box.x, box.y, top - depth)],
            [self(box.x, box.y, top), self(box.x, box.maxY, top), self(box.x, box.maxY, top - depth), self(box.x, box.y, top - depth)]
        )
    }
}

/// A rectangle on the remote's surface, in grid units.
struct Box: Equatable {
    var x, y, width, height: Double
    var maxX: Double { x + width }
    var maxY: Double { y + height }

    func inset(_ amount: Double) -> Box {
        Box(x: x + amount, y: y + amount, width: width - amount * 2, height: height - amount * 2)
    }
}

enum Remote {
    static let body = Box(x: 0, y: 0, width: 6, height: 13)
    static let thickness = 1.1
    static let clickpad = Box(x: 1, y: 1, width: 4, height: 4)
    static let clickpadWell = Box(x: 2, y: 2, width: 2, height: 2)
    static let select = Box(x: 2.25, y: 2.25, width: 1.5, height: 1.5)
    static let buttons = [
        Box(x: 1, y: 6.5, width: 1.6, height: 1.6),
        Box(x: 1, y: 9.5, width: 1.6, height: 1.6),
        Box(x: 3.4, y: 6.5, width: 1.6, height: 4.6),
    ]
}

// MARK: - SVG

/// A number without a trailing ".0".
func f(_ value: Double) -> String {
    let rounded = (value * 100).rounded() / 100
    return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
}

func polygon(_ points: [Point]) -> String {
    "M" + points.map { "\(f($0.x)) \(f($0.y))" }.joined(separator: "L") + "Z"
}

func line(_ a: Point, _ b: Point) -> String {
    "M\(f(a.x)) \(f(a.y))L\(f(b.x)) \(f(b.y))"
}

func square(at point: Point, size: Double) -> String {
    let x = point.x - size / 2, y = point.y - size / 2
    return "M\(f(x)) \(f(y))H\(f(x + size))V\(f(y + size))H\(f(x))Z"
}

enum Paint {
    case fill(String, opacity: Double = 1)
    case stroke(String, width: Double, opacity: Double = 1)

    var attributes: String {
        switch self {
        case .fill(let color, let opacity):
            #"fill="\#(color)"\#(opacity < 1 ? #" fill-opacity="\#(f(opacity))""# : "") fill-rule="evenodd""#
        case .stroke(let color, let width, let opacity):
            #"fill="none" stroke="\#(color)" stroke-width="\#(f(width))"\#(opacity < 1 ? #" stroke-opacity="\#(f(opacity))""# : "")"#
        }
    }
}

func svg(width: Double, height: Double, _ paths: [(d: String, paint: Paint)]) -> String {
    let (w, h) = (f(width), f(height))
    var lines = [#"<svg xmlns="http://www.w3.org/2000/svg" width="\#(w)" height="\#(h)" viewBox="0 0 \#(w) \#(h)">"#]
    for path in paths where !path.d.isEmpty {
        lines.append(#"  <path \#(path.paint.attributes) d="\#(path.d)"/>"#)
    }
    lines.append("</svg>")
    return lines.joined(separator: "\n") + "\n"
}

func write(_ text: String, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: true, encoding: .utf8)
}

func writeJSON(_ object: Any, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        .write(to: url)
}

/// Places the remote so its footprint and thickness are centered on `center`.
func centered(unit: Double, center: Point) -> Projection {
    let probe = Projection(unit: unit, origin: Point(x: 0, y: 0))
    let corners = probe.face(Remote.body, z: 0) + probe.face(Remote.body, z: Remote.thickness)
    let midX = (corners.map(\.x).min()! + corners.map(\.x).max()!) / 2
    let midY = (corners.map(\.y).min()! + corners.map(\.y).max()!) / 2
    return Projection(unit: unit, origin: Point(x: center.x - midX, y: center.y - midY))
}

// MARK: - App icon

// OpenCode greys.
let ink = "#EEEEEE"      // logo ink
let side = "#AEAEAE"     // ink at 72%
let shadeSide = "#626262"
let shade = "#4B4B4B"    // logo inner shade
let deep = "#161616"
let mark = "#6A6A6A"     // marks that carry meaning

do {
    let canvas = 1024.0
    let p = centered(unit: 42, center: Point(x: 512, y: 500))
    let top = Remote.thickness
    func drawing(_ name: String, _ paths: [(d: String, paint: Paint)]) throws {
        try write(svg(width: canvas, height: canvas, paths), to: appIcon.appendingPathComponent("Assets/\(name).svg"))
    }

    // Floor: a grid every two units that fades out away from the remote.
    let floorCenter = Point(x: 512, y: 540)
    var floor: [(d: String, paint: Paint)] = []
    for i in stride(from: -14.0, through: 20, by: 2) {
        for (a, b) in [(p(i, -12), p(i, 26)), (p(-12, i + 3), p(20, i + 3))] {
            let mid = Point(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            let distance = hypot(mid.x - floorCenter.x, mid.y - floorCenter.y)
            let opacity = 0.1 * max(0, 1 - distance / 520)
            if opacity > 0.005 {
                floor.append((line(a, b), .stroke("#FFFFFF", width: 2, opacity: opacity)))
            }
        }
    }
    try drawing("Floor", floor)

    // Dimension lines along the long and short edges, with extension lines and ticks.
    let gap = 1.0, tick = 0.35
    let long = [p(Remote.body.maxX + gap, Remote.body.y), p(Remote.body.maxX + gap, Remote.body.maxY)]
    let short = [p(Remote.body.x, Remote.body.maxY + gap), p(Remote.body.maxX, Remote.body.maxY + gap)]
    let dimensions = [
        line(long[0], long[1]), line(short[0], short[1]),
        line(p(Remote.body.maxX + 0.3, Remote.body.y), p(Remote.body.maxX + gap + tick, Remote.body.y)),
        line(p(Remote.body.maxX + 0.3, Remote.body.maxY), p(Remote.body.maxX + gap + tick, Remote.body.maxY)),
        line(p(Remote.body.x, Remote.body.maxY + 0.3), p(Remote.body.x, Remote.body.maxY + gap + tick)),
        line(p(Remote.body.maxX, Remote.body.maxY + 0.3), p(Remote.body.maxX, Remote.body.maxY + gap + tick)),
    ].joined(separator: " ")
    let dimensionNodes = (long + short).map { square(at: $0, size: 12) }.joined(separator: " ")
    try drawing("Dimensions", [(dimensions, .stroke(mark, width: 3)), (dimensionNodes, .fill(mark))])

    // Hard pixel shadow, offset away from the light.
    let shadowBox = Box(x: Remote.body.x + 0.5, y: Remote.body.y + 0.6, width: Remote.body.width, height: Remote.body.height)
    try drawing("Shadow", [(polygon(p.face(shadowBox, z: 0)), .fill("#000000", opacity: 0.5))])

    let bodySides = p.sides(Remote.body, top: top, bottom: 0)
    try drawing("Sides", [(polygon(bodySides.front), .fill(side)), (polygon(bodySides.right), .fill(shadeSide))])

    // Wells: dark floors with lit back walls and shaded left walls. The top face covers
    // whatever the walls draw outside each opening.
    var wells: [(d: String, paint: Paint)] = []
    let ring = Remote.clickpad
    let ringWalls = p.walls(ring, top: top, depth: 0.18)
    wells.append((polygon(p.face(ring, z: top)), .fill(shade)))
    wells.append((polygon(ringWalls.back), .fill(shadeSide)))
    wells.append((polygon(ringWalls.left), .fill("#3A3A3A")))
    for hole in [Remote.clickpadWell] + Remote.buttons {
        let walls = p.walls(hole, top: hole == Remote.clickpadWell ? top - 0.18 : top, depth: 0.5)
        wells.append((polygon(p.face(hole, z: top)), .fill(deep)))
        wells.append((polygon(walls.back), .fill(shade)))
        wells.append((polygon(walls.left), .fill("#2E2E2E")))
    }
    try drawing("Wells", wells)

    let openings = ([Remote.clickpad] + Remote.buttons).map { polygon(p.face($0, z: top)) }
    try drawing("Top", [((polygon(p.face(Remote.body, z: top)) + " " + openings.joined(separator: " ")), .fill(ink))])

    // The select button rises out of the clickpad well.
    let selectTop = top + 0.3
    let selectSides = p.sides(Remote.select, top: selectTop, bottom: top - 0.18)
    try drawing("Select", [
        (polygon(selectSides.front), .fill(side)), (polygon(selectSides.right), .fill(shadeSide)),
        (polygon(p.face(Remote.select, z: selectTop)), .fill(ink)),
    ])

    // Construction nodes on the remote's visible corners.
    let corners = p.face(Remote.body, z: top) + [p(Remote.body.maxX, Remote.body.y), p(Remote.body.maxX, Remote.body.maxY), p(Remote.body.x, Remote.body.maxY)]
    try drawing("Nodes", [(corners.map { square(at: $0, size: 14) }.joined(separator: " "), .fill(mark))])

    func layer(_ name: String, glass: Bool = false) -> [String: Any] {
        ["glass": glass, "image-name": "\(name).svg", "name": name]
    }

    // Icon Composer allows four groups. Groups and the layers in them are listed front to back.
    let icon: [String: Any] = [
        "fill": ["linear-gradient": ["srgb:0.14902,0.14902,0.14902,1.00000", "srgb:0.04706,0.04706,0.04706,1.00000"]],
        "groups": [
            [
                "layers": [layer("Nodes"), layer("Select", glass: true), layer("Top", glass: true)],
                "shadow": ["kind": "neutral", "opacity": 0.5],
                "specular": true,
                "translucency": ["enabled": false, "value": 0.5],
            ],
            [
                "layers": [layer("Wells"), layer("Sides")],
                "shadow": ["kind": "none", "opacity": 0],
                "translucency": ["enabled": false, "value": 0.5],
            ],
            [
                "layers": [layer("Shadow"), layer("Dimensions"), layer("Floor")],
                "shadow": ["kind": "none", "opacity": 0],
                "translucency": ["enabled": false, "value": 0.5],
            ],
        ],
        "supported-platforms": ["squares": "shared"],
    ]
    try writeJSON(icon, to: appIcon.appendingPathComponent("icon.json"))
}

// MARK: - Menu bar icons

// Template images, so macOS colors them for the menu bar. The same remote, small:
// solid when an iPhone is connected, outlined when not.
do {
    let size = (width: 24.0, height: 18.0)
    let p = centered(unit: 1.38, center: Point(x: size.width / 2, y: size.height / 2))
    let top = Remote.thickness
    let black = "#000000"

    let sides = p.sides(Remote.body, top: top, bottom: 0)
    let face = polygon(p.face(Remote.body, z: top))
    let holes = ([Remote.clickpad] + Remote.buttons).map { polygon(p.face($0, z: top)) }.joined(separator: " ")
    let ring = polygon(p.face(Remote.clickpad, z: top)) + " " + polygon(p.face(Remote.clickpadWell, z: top))
    let select = polygon(p.face(Remote.select, z: top))

    let connected = svg(width: size.width, height: size.height, [
        (polygon(sides.front) + " " + polygon(sides.right), .fill(black, opacity: 0.55)),
        (face + " " + holes, .fill(black)),
        (ring, .fill(black, opacity: 0.4)),
        (select, .fill(black)),
    ])
    let idle = svg(width: size.width, height: size.height, [
        (polygon(sides.front) + " " + polygon(sides.right), .fill(black, opacity: 0.55)),
        (face, .stroke(black, width: 1.2)),
        (Remote.buttons.map { polygon(p.face($0, z: top)) }.joined(separator: " "), .fill(black)),
        (ring, .fill(black, opacity: 0.4)),
        (select, .fill(black)),
    ])

    for (name, image) in [("MenuBarIcon", idle), ("MenuBarIconConnected", connected)] {
        let set = macAssets.appendingPathComponent("\(name).imageset")
        try write(image, to: set.appendingPathComponent("\(name).svg"))
        try writeJSON([
            "images": [["filename": "\(name).svg", "idiom": "universal"]],
            "info": ["author": "xcode", "version": 1],
            "properties": ["preserves-vector-representation": true, "template-rendering-intent": "template"],
        ], to: set.appendingPathComponent("Contents.json"))
    }
}

print("Icons written.")
