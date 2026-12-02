import Foundation
import UpdateBarTestSupport
import XCTest

@testable import UpdateBarCore

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

final class LatestStrategyTests: XCTestCase {
    func testLatestErrorDescriptionsRedactSecretLikeValues() {
        let secret = "sk-or-v1-secret-value"
        let errors: [LatestError] = [
            .invalidSource("bad source \(secret)"),
            .missingField("missing field \(secret)"),
            .commandFailed("command failed \(secret)"),
            .parseFailed("parse failed \(secret)"),
        ]

        for error in errors {
            let message = String(describing: error)
            XCTAssertTrue(message.contains("[REDACTED]"), "\(error)")
            XCTAssertFalse(message.contains(secret), "\(error)")
        }
    }

    func testNPMRegistryReadsDistTagLatest() throws {
        let data = try Data(
            contentsOf: TestFixtures.fixtureURL("npm", "claude-code-registry-response.json")
        )
        let http = MockHTTPClient(responses: [
            "https://registry.npmjs.org/-/package/%40anthropic-ai%2Fclaude-code/dist-tags": data
        ])
        let context = LatestContext(httpClient: http, commandRunner: emptyCommands())

        let latest = try NPMRegistryLatestStrategy().latest(for: recipe(), context: context)

        XCTAssertEqual(latest, "1.5.0")
    }

    func testGitHeadUsesRemoteHeadSHA() throws {
        var item = try recipe()
        item.source.kind = .git
        item.source.ref = "https://github.com/example/tool.git"
        item.source.branch = "main"
        let command =
            "GIT_ALLOW_PROTOCOL=https git -c http.followRedirects=false ls-remote -- 'https://github.com/example/tool.git' 'refs/heads/main'"
        let context = LatestContext(
            httpClient: emptyHTTP(),
            commandRunner: MockCommandExecutor(results: [
                command: CommandResult(exitCode: 0, stdout: "abc123\trefs/heads/main\n", stderr: "")
            ])
        )

        let latest = try GitLatestStrategy(mode: .head).latest(for: item, context: context)

        XCTAssertEqual(latest, "abc123")
    }

    func testGitHeadFailureReportsCommandAndExitCodeWithRedactedStderr() throws {
        var item = try recipe()
        item.source.kind = .git
        item.source.ref = "https://github.com/example/missing.git"
        item.source.branch = "main"
        let secret = "sk-or-v1-git-secret-value"
        let command =
            "GIT_ALLOW_PROTOCOL=https git -c http.followRedirects=false ls-remote -- 'https://github.com/example/missing.git' 'refs/heads/main'"
        let context = LatestContext(
            httpClient: emptyHTTP(),
            commandRunner: MockCommandExecutor(results: [
                command: CommandResult(
                    exitCode: 128, stdout: "", stderr: "fatal: repository not found \(secret)")
            ])
        )

        XCTAssertThrowsError(
            try GitLatestStrategy(mode: .head).latest(for: item, context: context)
        ) { error in
            XCTAssertEqual(
                String(describing: error),
                "git ls-remote exited 128: fatal: repository not found [REDACTED]")
            XCTAssertFalse(String(describing: error).contains(secret))
        }
    }

    func testGitHeadEmptyOutputReportsMissingHead() throws {
        var item = try recipe()
        item.source.kind = .git
        item.source.ref = "https://github.com/example/tool.git"
        item.source.branch = "missing"
        let command =
            "GIT_ALLOW_PROTOCOL=https git -c http.followRedirects=false ls-remote -- 'https://github.com/example/tool.git' 'refs/heads/missing'"
        let context = LatestContext(
            httpClient: emptyHTTP(),
            commandRunner: MockCommandExecutor(results: [
                command: CommandResult(exitCode: 0, stdout: "", stderr: "")
            ])
        )

        XCTAssertThrowsError(
            try GitLatestStrategy(mode: .head).latest(for: item, context: context)
        ) { error in
            XCTAssertEqual(String(describing: error), "git head not found: missing")
        }
    }

    func testGitTagsSelectsHighestSemverTag() throws {
        var item = try recipe()
        item.source.kind = .git
        item.source.ref = "https://github.com/example/tool.git"
        let command =
            "GIT_ALLOW_PROTOCOL=https git -c http.followRedirects=false ls-remote --tags -- 'https://github.com/example/tool.git'"
        let context = LatestContext(
            httpClient: emptyHTTP(),
            commandRunner: MockCommandExecutor(results: [
                command: CommandResult(
                    exitCode: 0,
                    stdout:
                        "aaa\trefs/tags/v1.4.0\n"
                        + "bbb\trefs/tags/v1.5.0\n"
                        + "ccc\trefs/tags/v1.5.0^{}\n",
                    stderr: ""
                )
            ])
        )

        let latest = try GitLatestStrategy(mode: .tags).latest(for: item, context: context)

        XCTAssertEqual(latest, "1.5.0")
    }

    func testGitTagsIgnoreNonSemverTags() throws {
        var item = try recipe()
        item.source.kind = .git
        item.source.ref = "https://github.com/example/tool.git"
        let command =
            "GIT_ALLOW_PROTOCOL=https git -c http.followRedirects=false ls-remote --tags -- 'https://github.com/example/tool.git'"
        let context = LatestContext(
            httpClient: emptyHTTP(),
            commandRunner: MockCommandExecutor(results: [
                command: CommandResult(
                    exitCode: 0,
                    stdout:
                        "aaa\trefs/tags/latest\n"
                        + "bbb\trefs/tags/v1.4.0\n"
                        + "ccc\trefs/tags/v1.5.0\n",
                    stderr: ""
                )
            ])
        )

        let latest = try GitLatestStrategy(mode: .tags).latest(for: item, context: context)

        XCTAssertEqual(latest, "1.5.0")
    }

    func testGitTagsReportWhenNoSemverTagsExist() throws {
        var item = try recipe()
        item.source.kind = .git
        item.source.ref = "https://github.com/example/tool.git"
        let command =
            "GIT_ALLOW_PROTOCOL=https git -c http.followRedirects=false ls-remote --tags -- 'https://github.com/example/tool.git'"
        let context = LatestContext(
            httpClient: emptyHTTP(),
            commandRunner: MockCommandExecutor(results: [
                command: CommandResult(
                    exitCode: 0,
                    stdout:
                        "aaa\trefs/tags/latest\n"
                        + "bbb\trefs/tags/nightly\n",
                    stderr: ""
                )
            ])
        )

        XCTAssertThrowsError(
            try GitLatestStrategy(mode: .tags).latest(for: item, context: context)
        ) { error in
            XCTAssertEqual(String(describing: error), "no git semver tags found")
        }
    }

    func testGitSourceAndBranchAreShellQuoted() throws {
        var item = try recipe()
        item.source.kind = .git
        item.source.ref = "https://example.com/tool.git'; touch /tmp/pwn #"
        item.source.branch = "main'; touch /tmp/branch #"
        let command =
            "GIT_ALLOW_PROTOCOL=https git -c http.followRedirects=false ls-remote -- 'https://example.com/tool.git'\\''; touch /tmp/pwn #' "
            + "'refs/heads/main'\\''; touch /tmp/branch #'"
        let commands = MockCommandExecutor(results: [
            command: CommandResult(exitCode: 0, stdout: "abc123\trefs/heads/main\n", stderr: "")
        ])
        let context = LatestContext(httpClient: emptyHTTP(), commandRunner: commands)

        _ = try GitLatestStrategy(mode: .head).latest(for: item, context: context)

        XCTAssertEqual(commands.commands.map(\.command), [command])
    }

    func testGitHubReleaseReadsLatestNonDraftRelease() throws {
        var item = try recipe()
        item.source.kind = .githubRelease
        item.source.ref = "owner/repo"
        let data = try Data(contentsOf: TestFixtures.fixtureURL("github", "releases.json"))
        let http = MockHTTPClient(responses: [
            "https://api.github.com/repos/owner/repo/releases": data
        ])

        let latest = try GitHubReleaseLatestStrategy().latest(
            for: item,
            context: LatestContext(httpClient: http, commandRunner: emptyCommands())
        )

        XCTAssertEqual(latest, "1.5.0")
    }

    func testGitHubReleaseRejectsOwnerOnlyRefWithoutHTTP() throws {
        var item = try recipe()
        item.source.kind = .githubRelease
        item.source.ref = "owner"
        let http = MockHTTPClient()

        XCTAssertThrowsError(
            try GitHubReleaseLatestStrategy().latest(
                for: item,
                context: LatestContext(httpClient: http, commandRunner: emptyCommands())
            )
        ) { error in
            XCTAssertEqual(String(describing: error), "owner: invalid GitHub repository ref")
        }
        XCTAssertEqual(http.requestedURLs, [])
    }

    func testGitHubReleaseRejectsIncompleteGitHubURLWithoutHTTP() throws {
        var item = try recipe()
        item.source.kind = .githubRelease
        item.source.ref = "https://github.com/owner"
        let http = MockHTTPClient()

        XCTAssertThrowsError(
            try GitHubReleaseLatestStrategy().latest(
                for: item,
                context: LatestContext(httpClient: http, commandRunner: emptyCommands())
            )
        ) { error in
            XCTAssertEqual(
                String(describing: error),
                "https://github.com/owner: invalid GitHub repository ref"
            )
        }
        XCTAssertEqual(http.requestedURLs, [])
    }

    func testBrewParsesFormulaVersion() throws {
        var item = try recipe()
        item.source.kind = .brew
        item.source.ref = "ripgrep"
        let command = "brew info --json=v2 -- 'ripgrep'"
        let context = LatestContext(
            httpClient: emptyHTTP(),
            commandRunner: MockCommandExecutor(results: [
                command: CommandResult(
                    exitCode: 0,
                    stdout: #"{"formulae":[{"name":"ripgrep","versions":{"stable":"14.1.0"}}]}"#,
                    stderr: ""
                )
            ])
        )

        let latest = try BrewLatestStrategy().latest(for: item, context: context)

        XCTAssertEqual(latest, "14.1.0")
    }

    func testBrewFailureReportsCommandAndExitCodeWithRedactedStderr() throws {
        var item = try recipe()
        item.source.kind = .brew
        item.source.ref = "missing-formula"
        let secret = "sk-or-v1-brew-secret-value"
        let command = "brew info --json=v2 -- 'missing-formula'"
        let context = LatestContext(
            httpClient: emptyHTTP(),
            commandRunner: MockCommandExecutor(results: [
                command: CommandResult(
                    exitCode: 2, stdout: "", stderr: "No available formula \(secret)")
            ])
        )

        XCTAssertThrowsError(
            try BrewLatestStrategy().latest(for: item, context: context)
        ) { error in
            XCTAssertEqual(
                String(describing: error), "brew info exited 2: No available formula [REDACTED]")
            XCTAssertFalse(String(describing: error).contains(secret))
        }
    }

    func testBrewSourceRefIsShellQuoted() throws {
        var item = try recipe()
        item.source.kind = .brew
        item.source.ref = "ripgrep'; touch /tmp/pwn #"
        let command = "brew info --json=v2 -- 'ripgrep'\\''; touch /tmp/pwn #'"
        let commands = MockCommandExecutor(results: [
            command: CommandResult(
                exitCode: 0,
                stdout: #"{"formulae":[{"name":"ripgrep","versions":{"stable":"14.1.0"}}]}"#,
                stderr: ""
            )
        ])
        let context = LatestContext(httpClient: emptyHTTP(), commandRunner: commands)

        _ = try BrewLatestStrategy().latest(for: item, context: context)

        XCTAssertEqual(commands.commands.map(\.command), [command])
    }

    func testHTTPRegexExtractsVersion() throws {
        var item = try recipe()
        item.source.kind = .http
        item.source.ref = "https://example.com/tool"
        item.latest.pattern = #"version: ([0-9]+\.[0-9]+\.[0-9]+)"#
        let http = MockHTTPClient(responses: [
            "https://example.com/tool": Data("version: 3.2.1".utf8)
        ])

        let latest = try HTTPLatestStrategy().latest(
            for: item,
            context: LatestContext(httpClient: http, commandRunner: emptyCommands())
        )

        XCTAssertEqual(latest, "3.2.1")
    }

    func testHTTPRegexRejectsPlainHTTPWhenHTTPSIsRequired() throws {
        var item = try recipe()
        item.source.kind = .http
        item.source.ref = "http://example.com/tool"
        item.latest.pattern = #"version: ([0-9]+\.[0-9]+\.[0-9]+)"#
        let context = LatestContext(
            httpClient: emptyHTTP(),
            commandRunner: emptyCommands(),
            requireHTTPSSource: true
        )

        XCTAssertThrowsError(
            try HTTPLatestStrategy().latest(for: item, context: context)
        ) { error in
            XCTAssertEqual(
                String(describing: error),
                "http://example.com/tool: https source required"
            )
        }
    }

    func testHTTPRegexAllowsPlainHTTPWhenHTTPSIsNotRequired() throws {
        var item = try recipe()
        item.source.kind = .http
        item.source.ref = "http://example.com/tool"
        item.latest.pattern = #"version: ([0-9]+\.[0-9]+\.[0-9]+)"#
        let http = MockHTTPClient(responses: [
            "http://example.com/tool": Data("version: 3.2.1".utf8)
        ])
        let context = LatestContext(
            httpClient: http,
            commandRunner: emptyCommands(),
            requireHTTPSSource: false
        )

        let latest = try HTTPLatestStrategy().latest(for: item, context: context)

        XCTAssertEqual(latest, "3.2.1")
    }

    func testHTTPRegexRejectsHTTPSDowngradeRedirect() throws {
        var item = try recipe()
        item.source.kind = .http
        item.source.ref = "https://example.com/tool"
        item.latest.pattern = #"version: ([0-9]+\.[0-9]+\.[0-9]+)"#
        let http = MockHTTPClient(
            responses: ["https://example.com/tool": Data("version: 3.2.1".utf8)],
            finalURLs: ["https://example.com/tool": "http://example.com/tool"]
        )
        let context = LatestContext(
            httpClient: http,
            commandRunner: emptyCommands(),
            requireHTTPSSource: true
        )

        XCTAssertThrowsError(
            try HTTPLatestStrategy().latest(for: item, context: context)
        ) { error in
            XCTAssertEqual(
                String(describing: error),
                "http://example.com/tool: https redirect not allowed"
            )
        }
    }

    func testGitRejectsPlainHTTPBeforeLaunchingWhenHTTPSIsRequired() throws {
        var item = try recipe()
        item.source.ref = "http://example.com/tool.git"
        let commands = emptyCommands()
        let context = LatestContext(httpClient: emptyHTTP(), commandRunner: commands)

        for mode in [GitLatestStrategy.Mode.head, .tags] {
            XCTAssertThrowsError(
                try GitLatestStrategy(mode: mode).latest(for: item, context: context))
        }
        XCTAssertTrue(commands.commands.isEmpty)
    }

    func testGitAllowsExplicitOptOutWithLimitedBuiltinTransports() throws {
        var item = try recipe()
        item.source.ref = "ssh://git@example.com/example/tool.git"
        let command =
            "GIT_ALLOW_PROTOCOL=https:http:ssh:git:file git -c http.followRedirects=false "
            + "ls-remote --tags -- 'ssh://git@example.com/example/tool.git'"
        let commands = MockCommandExecutor(results: [
            command: CommandResult(exitCode: 0, stdout: "abc123\trefs/tags/v1.0.0\n", stderr: "")
        ])
        let context = LatestContext(
            httpClient: emptyHTTP(), commandRunner: commands, requireHTTPSSource: false)
        XCTAssertEqual(
            try GitLatestStrategy(mode: .tags).latest(for: item, context: context), "1.0.0")
    }

    #if !canImport(FoundationNetworking)
        // Corelibs' URLProtocol cannot simulate redirects. A second HTTPS redirect
        // makes a final-URL-only check pass if the insecure hop was ever followed.
        func testHTTPSClientStopsBeforePlaintextRedirectHop() {
            XCTAssertThrowsError(
                try httpClient().get(
                    url: URL(string: "https://stub.updatebar.test/redirect-via-http")!,
                    headers: [:], requireHTTPSFinalURL: true
                )
            ) { error in
                XCTAssertEqual(String(describing: error), "redirect to a disallowed URL scheme")
            }
        }
        func testAuthenticatedRedirectStaysOnOriginalHost() {
            XCTAssertThrowsError(
                try httpClient().get(
                    url: URL(string: "https://stub.updatebar.test/redirect-host")!,
                    headers: ["Authorization": "Bearer fixture"], requireHTTPSFinalURL: true
                )
            ) { error in
                XCTAssertEqual(String(describing: error), "authenticated redirect changed origin")
            }
        }
    #endif

    func testURLSessionHTTPClientRejectsOversizedChunkedResponse() {
        XCTAssertThrowsError(
            try httpClient().get(
                url: URL(string: "https://stub.updatebar.test/large")!,
                headers: [:], requireHTTPSFinalURL: true
            )
        ) { error in
            XCTAssertTrue(String(describing: error).contains("exceeds"))
        }
    }

    func testURLSessionHTTPClientReturnsSuccessfulHTTPResponseBody() throws {
        let data = try httpClient().get(
            url: URL(string: "https://stub.updatebar.test/success")!,
            headers: [:],
            requireHTTPSFinalURL: true
        )

        XCTAssertEqual(String(decoding: data, as: UTF8.self), "version: 3.2.1")
    }

    func testURLSessionHTTPClientRejectsVersionLookingHTTPErrorBodies() throws {
        for (path, status) in [("not-found", 404), ("server-error", 500)] {
            XCTAssertThrowsError(
                try httpClient().get(
                    url: URL(string: "https://stub.updatebar.test/\(path)")!,
                    headers: ["Authorization": "Bearer request-secret-value"],
                    requireHTTPSFinalURL: true
                )
            ) { error in
                let message = String(describing: error)
                XCTAssertEqual(message, "http status \(status)")
                XCTAssertFalse(message.contains("version: 9.9.9"))
                XCTAssertFalse(message.contains("request-secret-value"))
            }
        }
    }

    func testURLSessionHTTPClientRejectsNonHTTPVersionLookingResponseBody() throws {
        XCTAssertThrowsError(
            try httpClient().get(
                url: URL(string: "https://stub.updatebar.test/non-http")!,
                headers: [:],
                requireHTTPSFinalURL: true
            )
        ) { error in
            let message = String(describing: error)
            XCTAssertEqual(message, "non-http response")
            XCTAssertFalse(message.contains("version: 9.9.9"))
        }
    }

    func testURLSessionHTTPClientRejectsRedirectToHTTPErrorResponse() throws {
        XCTAssertThrowsError(
            try httpClient().get(
                url: URL(string: "https://stub.updatebar.test/redirect")!,
                headers: [:],
                requireHTTPSFinalURL: true
            )
        ) { error in
            XCTAssertEqual(String(describing: error), "http status 500")
        }
    }

    func testCmdStrategyRunsApprovedCommandAndParsesVersion() throws {
        var item = try recipe()
        item.latest.strategy = .cmd
        item.latest.cmd = "tool latest"
        item.versionParse = .regex("([0-9]+\\.[0-9]+\\.[0-9]+)")
        let context = LatestContext(
            httpClient: emptyHTTP(),
            commandRunner: MockCommandExecutor(results: [
                "tool latest": CommandResult(exitCode: 0, stdout: "version 9.8.7", stderr: "")
            ])
        )

        let latest = try CommandLatestStrategy().latest(for: item, context: context)

        XCTAssertEqual(latest, "9.8.7")
    }

    func testCmdStrategyParsesVersionFromStderr() throws {
        var item = try recipe()
        item.latest.strategy = .cmd
        item.latest.cmd = "tool latest"
        item.versionParse = .regex("([0-9]+\\.[0-9]+\\.[0-9]+)")
        let context = LatestContext(
            httpClient: emptyHTTP(),
            commandRunner: MockCommandExecutor(results: [
                "tool latest": CommandResult(exitCode: 0, stdout: "", stderr: "version 9.8.7")
            ])
        )

        let latest = try CommandLatestStrategy().latest(for: item, context: context)

        XCTAssertEqual(latest, "9.8.7")
    }

    func testCmdStrategyFailureReportsCommandAndExitCodeWithRedactedStderr() throws {
        var item = try recipe()
        item.latest.strategy = .cmd
        item.latest.cmd = "tool latest"
        let secret = "sk-or-v1-latest-secret-value"
        let context = LatestContext(
            httpClient: emptyHTTP(),
            commandRunner: MockCommandExecutor(results: [
                "tool latest": CommandResult(exitCode: 3, stdout: "", stderr: "failed \(secret)")
            ])
        )

        XCTAssertThrowsError(
            try CommandLatestStrategy().latest(for: item, context: context)
        ) { error in
            XCTAssertEqual(String(describing: error), "latest.cmd exited 3: failed [REDACTED]")
            XCTAssertFalse(String(describing: error).contains(secret))
        }
    }

    private func recipe() throws -> Recipe {
        let data = try Data(contentsOf: TestFixtures.fixtureURL("manifests", "valid-basic.json"))
        return try JSONDecoder.updateBar.decode(Manifest.self, from: data).items[0]
    }

    private func emptyHTTP() -> MockHTTPClient {
        MockHTTPClient(responses: [:])
    }

    private func emptyCommands() -> MockCommandExecutor {
        MockCommandExecutor(results: [:])
    }

    private func httpClient() -> URLSessionHTTPClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HTTPStubURLProtocol.self]
        return URLSessionHTTPClient(configuration: configuration)
    }
}

private final class HTTPStubURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool {
        ["stub.updatebar.test", "other.updatebar.test"].contains(request.url?.host ?? "")
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        if ["/redirect", "/redirect-via-http", "/redirect-back", "/redirect-host"].contains(
            url.path)
        {
            let finalURL: URL
            switch url.path {
            case "/redirect-host": finalURL = URL(string: "https://other.updatebar.test/success")!
            case "/redirect-via-http":
                finalURL = URL(string: "http://stub.updatebar.test/redirect-back")!
            case "/redirect-back": finalURL = URL(string: "https://stub.updatebar.test/success")!
            default: finalURL = URL(string: "https://stub.updatebar.test/server-error")!
            }
            #if canImport(FoundationNetworking)
                // Corelibs URLProtocol redirects are unimplemented; report the final response.
                let response = HTTPURLResponse(
                    url: finalURL,
                    statusCode: 500,
                    httpVersion: "HTTP/1.1",
                    headerFields: nil
                )!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data("version: 9.9.9".utf8))
            #else
                let response = HTTPURLResponse(
                    url: url,
                    statusCode: 302,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Location": finalURL.absoluteString]
                )!
                client?.urlProtocol(
                    self,
                    wasRedirectedTo: URLRequest(url: finalURL),
                    redirectResponse: response
                )
            #endif
            client?.urlProtocolDidFinishLoading(self)
            return
        }

        if url.path == "/non-http" {
            let response = URLResponse(
                url: url,
                mimeType: "text/plain",
                expectedContentLength: 16,
                textEncodingName: "utf-8"
            )
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("version: 9.9.9".utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }

        let status: Int
        let body: String
        switch url.path {
        case "/large":
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let chunk = Data(repeating: 32, count: 256 * 1024)
            for _ in 0..<17 { client?.urlProtocol(self, didLoad: chunk) }
            client?.urlProtocolDidFinishLoading(self)
            return
        case "/success":
            status = 200
            body = "version: 3.2.1"
        case "/not-found":
            status = 404
            body = "version: 9.9.9 request-secret-value"
        case "/server-error":
            status = 500
            body = "version: 9.9.9 request-secret-value"
        default:
            status = 404
            body = "unknown fixture"
        }

        let response = HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: nil
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
