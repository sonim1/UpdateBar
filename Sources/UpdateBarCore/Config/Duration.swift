import Foundation

public struct Duration: Codable, Equatable, Sendable, CustomStringConvertible {
    public var seconds: Int

    public init(seconds: Int) {
        self.seconds = seconds
    }

    public init(minutes: Int) {
        self.seconds = minutes * 60
    }

    public init(hours: Int) {
        self.seconds = hours * 60 * 60
    }

    public init(parse text: String) throws {
        guard text.count >= 2, let unit = text.last else {
            throw ConfigError.invalidValue(key: "duration", value: text)
        }
        let numberText = String(text.dropLast())
        guard let number = Int(numberText), number > 0 else {
            throw ConfigError.invalidValue(key: "duration", value: text)
        }
        let multiplier: Int
        switch unit {
        case "m": multiplier = 60
        case "h": multiplier = 3_600
        case "d": multiplier = 86_400
        default:
            throw ConfigError.invalidValue(key: "duration", value: text)
        }
        let (seconds, overflow) = number.multipliedReportingOverflow(by: multiplier)
        guard !overflow else {
            throw ConfigError.invalidValue(key: "duration", value: text)
        }
        self.init(seconds: seconds)
    }

    public var description: String {
        if seconds % 86_400 == 0 { return "\(seconds / 86_400)d" }
        if seconds % 3_600 == 0 { return "\(seconds / 3_600)h" }
        if seconds % 60 == 0 { return "\(seconds / 60)m" }
        return "\(seconds)s"
    }
}
