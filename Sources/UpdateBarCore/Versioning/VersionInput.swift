import Foundation

#if os(Linux)
    import Glibc
#else
    import Darwin
#endif

enum VersionInput {
    static let maximumBytes = 4 * 1024 * 1024
    static let maximumPatternBytes = 4096

    enum LimitError: Error, CustomStringConvertible {
        case tooLarge
        case patternTooLong
        case matchTimedOut

        var description: String {
            switch self {
            case .tooLarge: "version input exceeds 4 MiB"
            case .patternTooLong: "version regex exceeds 4096 bytes"
            case .matchTimedOut: "version regex match timed out"
            }
        }
    }

    static func readFile(at path: String) throws -> Data {
        // Open nonblocking before fstat so a replaced path or FIFO cannot stall the check.
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw RegistryError.checkFileNotReadable(path) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            throw RegistryError.checkFileNotReadable(path)
        }
        guard info.st_size <= maximumBytes else { throw LimitError.tooLarge }
        var data = Data()
        while true {
            let count = min(64 * 1024, maximumBytes - data.count + 1)
            let chunk: Data?
            do {
                chunk = try handle.read(upToCount: count)
            } catch {
                throw RegistryError.checkFileNotReadable(path)
            }
            guard let chunk, !chunk.isEmpty else { return data }
            guard chunk.count <= maximumBytes - data.count else { throw LimitError.tooLarge }
            data.append(chunk)
        }
    }
}
