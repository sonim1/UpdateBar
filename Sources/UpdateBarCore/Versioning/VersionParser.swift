import Foundation

public enum VersionParser {
    public enum ParseError: Error, CustomStringConvertible, Equatable {
        case invalidRegex(String)
        case missingMatch(String)

        public var description: String {
            switch self {
            case .invalidRegex(let pattern):
                return "version_parse.regex invalid: \(SecretRedactor.redact(pattern))"
            case .missingMatch(let pattern):
                return "version_parse.regex did not match output: \(SecretRedactor.redact(pattern))"
            }
        }
    }

    public static func extract(from raw: String, using parser: VersionParse) throws -> String {
        switch parser {
        case .regex(let pattern):
            return try extractRegex(pattern: pattern, raw: raw)
        }
    }

    private static func extractRegex(pattern: String, raw: String) throws -> String {
        guard pattern.utf8.count <= VersionInput.maximumPatternBytes else {
            throw VersionInput.LimitError.patternTooLong
        }
        let regex: NSRegularExpression
        do {
            regex = try NSRegularExpression(pattern: pattern)
        } catch {
            throw ParseError.invalidRegex(pattern)
        }
        guard regex.numberOfCaptureGroups == 1 else {
            throw ParseError.invalidRegex(pattern)
        }
        let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
        let deadline = ContinuousClock.now + .seconds(1)
        var found: NSTextCheckingResult?
        var timedOut = false
        regex.enumerateMatches(in: raw, options: .reportProgress, range: range) { result, _, stop in
            if ContinuousClock.now >= deadline {
                timedOut = true
                stop.pointee = true
            } else if let result {
                found = result
                stop.pointee = true
            }
        }
        if timedOut { throw VersionInput.LimitError.matchTimedOut }
        guard let match = found,
            match.range(at: 1).location != NSNotFound,
            let capture = Range(match.range(at: 1), in: raw)
        else {
            throw ParseError.missingMatch(pattern)
        }
        return String(raw[capture])
    }
}
