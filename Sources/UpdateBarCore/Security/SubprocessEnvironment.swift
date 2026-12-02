public enum SubprocessEnvironment {
    public static let presentationKeys: Set<String> = [
        "PATH",
        "HOME",
        "LANG",
        "LC_ALL",
        "LC_CTYPE",
        "TMPDIR",
        "USER",
        "TERM",
        "COLORTERM",
        "NO_COLOR",
        "FORCE_COLOR",
        "UPDATEBAR_HOME",
        "GITHUB_TOKEN",
        "GH_TOKEN",
    ]

    static func absoluteSearchPath(_ path: String?) -> String {
        let directories = (path ?? "").split(separator: ":").filter { $0.hasPrefix("/") }
        return directories.isEmpty ? "/usr/bin:/bin" : directories.joined(separator: ":")
    }

    public static func presentation(from source: [String: String]) -> [String: String] {
        var environment = source.filter { presentationKeys.contains($0.key) && !$0.value.isEmpty }
        environment["PATH"] = absoluteSearchPath(source["PATH"])
        return environment
    }
}
