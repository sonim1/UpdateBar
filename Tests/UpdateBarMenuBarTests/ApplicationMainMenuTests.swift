#if os(macOS)
    import AppKit
    @testable import UpdateBarMenuBarApp
    import XCTest

    @MainActor
    final class ApplicationMainMenuTests: XCTestCase {
        func testMainMenuMapsCommandWToCloseWindowResponderAction() throws {
            let menu = UpdateBarMenuBarApp.makeMainMenu()
            let fileMenu = try XCTUnwrap(menu.item(withTitle: "File")?.submenu)
            let closeWindow = try XCTUnwrap(fileMenu.item(withTitle: "Close Window"))

            XCTAssertEqual(closeWindow.keyEquivalent, "w")
            XCTAssertEqual(
                closeWindow.keyEquivalentModifierMask,
                NSEvent.ModifierFlags.command
            )
            XCTAssertEqual(closeWindow.action, #selector(NSWindow.performClose(_:)))
            XCTAssertNil(closeWindow.target)
        }

        func testApplicationBootstrapInstallsTheMainMenu() throws {
            let source = try String(
                contentsOf: URL(
                    fileURLWithPath:
                        "Sources/UpdateBarMenuBarApp/UpdateBarMenuBarApp.swift"
                ),
                encoding: .utf8
            )

            XCTAssertTrue(source.contains("app.mainMenu = makeMainMenu()"))
        }

        func testMainMenuProvidesTextEditingShortcutsThroughTheResponderChain() throws {
            let menu = UpdateBarMenuBarApp.makeMainMenu()
            let editMenu = try XCTUnwrap(menu.item(withTitle: "Edit")?.submenu)
            let commands: [(String, String, Selector)] = [
                ("Cut", "x", #selector(NSText.cut(_:))),
                ("Copy", "c", #selector(NSText.copy(_:))),
                ("Paste", "v", #selector(NSText.paste(_:))),
                ("Select All", "a", #selector(NSText.selectAll(_:))),
            ]

            for (title, key, action) in commands {
                let item = try XCTUnwrap(editMenu.item(withTitle: title))
                XCTAssertEqual(item.keyEquivalent, key)
                XCTAssertEqual(item.keyEquivalentModifierMask, .command)
                XCTAssertEqual(item.action, action)
                XCTAssertNil(item.target)
            }
        }
    }
#endif
