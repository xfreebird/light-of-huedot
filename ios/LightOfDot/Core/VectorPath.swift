import Foundation

/// One drawing instruction of an outline, in the drawing's own units.
enum VectorCommand: Equatable, Sendable {
    case move(x: Double, y: Double)
    case line(x: Double, y: Double)
    case quad(cx: Double, cy: Double, x: Double, y: Double)
    case cubic(c1x: Double, c1y: Double, c2x: Double, c2y: Double, x: Double, y: Double)
    case close
}

/// Reads the outlines the show illustrations are stored as.
enum VectorPath {
    /// Turns text such as `M 10 20 L 30 40 Q 1 2 3 4 C 1 2 3 4 5 6 Z` into commands. Only absolute move,
    /// line, quadratic, cubic and close are understood, separated by single spaces. Reading stops at the
    /// first thing that does not fit, so a damaged outline draws as far as it is sound.
    static func parse(_ text: String) -> [VectorCommand] {
        let tokens = text.split(separator: " ")
        var commands: [VectorCommand] = []
        var index = 0

        func numbers(_ count: Int) -> [Double]? {
            guard index + count <= tokens.count else { return nil }
            var values: [Double] = []
            for offset in 0..<count {
                guard let value = Double(tokens[index + offset]), value.isFinite else { return nil }
                values.append(value)
            }
            index += count
            return values
        }

        while index < tokens.count {
            let letter = tokens[index]
            index += 1
            switch letter {
            case "M":
                guard let n = numbers(2) else { return commands }
                commands.append(.move(x: n[0], y: n[1]))
            case "L":
                guard let n = numbers(2) else { return commands }
                commands.append(.line(x: n[0], y: n[1]))
            case "Q":
                guard let n = numbers(4) else { return commands }
                commands.append(.quad(cx: n[0], cy: n[1], x: n[2], y: n[3]))
            case "C":
                guard let n = numbers(6) else { return commands }
                commands.append(.cubic(c1x: n[0], c1y: n[1], c2x: n[2], c2y: n[3], x: n[4], y: n[5]))
            case "Z":
                commands.append(.close)
            default:
                return commands
            }
        }
        return commands
    }
}
