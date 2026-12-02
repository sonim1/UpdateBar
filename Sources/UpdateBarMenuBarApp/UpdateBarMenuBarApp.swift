#if os(macOS)
    import AppKit
    import Foundation
    import Sparkle
    import UpdateBarCore
    import UpdateBarMenuBar

    private final class MenuBarRefreshResultBox: @unchecked Sendable {
        let state: MenuBarState
        let snapshot: StatusSnapshot
        let approvals: [String: [CommandApprovalStatus]]
        let updateHistory: MenuBarUpdateHistory
        let events: [HistoryEvent]
        let dashboardSummary: DashboardSummary

        init(
            state: MenuBarState,
            snapshot: StatusSnapshot,
            approvals: [String: [CommandApprovalStatus]],
            updateHistory: MenuBarUpdateHistory,
            events: [HistoryEvent],
            dashboardSummary: DashboardSummary
        ) {
            self.state = state
            self.snapshot = snapshot
            self.approvals = approvals
            self.updateHistory = updateHistory
            self.events = events
            self.dashboardSummary = dashboardSummary
        }
    }

    @main
    @MainActor
    final class UpdateBarMenuBarApp: NSObject, NSApplicationDelegate {
        private static var bootstrapDelegate: UpdateBarMenuBarApp?
        private var statusItem: NSStatusItem?
        private let secondaryMenu = NSMenu()
        private var hasLoadedSnapshot = false
        private var activeUpdateItems: [StatusItem] = []
        private var isRefreshing = false
        private var popoverError: String?
        private var itemsModel = MenuBarPopoverModel()
        private var itemActions: MenuBarPopoverActions {
            MenuBarPopoverActions(
                check: { [weak self] in self?.checkNow() },
                update: { [weak self] ids in self?.update(ids: ids) },
                retry: { [weak self] ids in self?.retryFailedUpdates(ids: ids) },
                setApproval: { [weak self] id, status, approving in
                    self?.setReviewedApproval(id: id, reviewed: status, approving: approving)
                },
                stop: { [weak self] in self?.stopCurrentAction() },
                dashboard: { [weak self] section in self?.showDashboard(section) },
                more: { [weak self] in self?.showSecondaryMenu() }
            )
        }
        private var service: (any MenuBarServicing)?
        private var cliPath = ""
        private let formatter = MenuBarStatusFormatter()
        private let dashboardModel = DashboardModel()
        private let statusIconRenderer = MenuBarStatusIconRenderer()
        private var renderedStatusIconState: MenuBarStatusIconState?
        private let menuBuilder = MenuBarMenuModelBuilder()
        private let actionCoordinator = MenuBarActionCoordinator()
        private let dashboardNavigationModel = DashboardNavigationModel()
        private let updaterController = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        private var refreshGenerationGate = MenuBarRefreshGenerationGate()
        private var stateChangeMonitor = MenuBarStateChangeMonitor()
        private var stateChangeTimer: Timer?
        private var maintenanceTimer: Timer?
        private var isLoadingMaintenanceConfig = false
        private lazy var dailyScheduler = MenuBarDailyScheduler(
            defaults: .standard,
            storageKey: "dailyMaintenance.lastAttempt.\(AppPaths().homeDirectory.path)"
        )
        private var dashboardPanelController: DashboardPanelController?
        private var latestState = MenuBarState(
            title: "Checking...",
            badgeValue: "...",
            outdatedItems: [],
            approvalItems: [],
            errorItems: [],
            okItems: []
        )
        private var approvalStatuses: [String: [CommandApprovalStatus]] = [:]
        private var latestUpdateHistory = MenuBarUpdateHistory(buckets: [])

        static func main() {
            let app = NSApplication.shared
            let delegate = UpdateBarMenuBarApp()
            bootstrapDelegate = delegate
            app.delegate = delegate
            app.mainMenu = makeMainMenu()
            app.setActivationPolicy(.accessory)
            debugLog("UpdateBarMenuBar main starting")
            app.run()
        }

        static func makeMainMenu() -> NSMenu {
            let mainMenu = NSMenu()

            let fileItem = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
            let fileMenu = NSMenu(title: "File")
            let closeWindow = NSMenuItem(
                title: "Close Window",
                action: #selector(NSWindow.performClose(_:)),
                keyEquivalent: "w"
            )
            closeWindow.target = nil
            fileMenu.addItem(closeWindow)
            fileItem.submenu = fileMenu
            mainMenu.addItem(fileItem)

            let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
            let editMenu = NSMenu(title: "Edit")
            editMenu.addItem(
                withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"
            )
            editMenu.addItem(
                withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"
            )
            editMenu.addItem(
                withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"
            )
            editMenu.addItem(
                withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"
            )
            editItem.submenu = editMenu
            mainMenu.addItem(editItem)

            return mainMenu
        }

        func applicationDidFinishLaunching(_ notification: Notification) {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(applicationWindowWillClose(_:)),
                name: NSWindow.willCloseNotification,
                object: nil
            )
            let useCLIAdapter = Self.shouldUseCLIAdapter()
            if useCLIAdapter {
                let resolvedPath = Self.resolveCLIPath()
                if !resolvedPath.isEmpty {
                    cliPath = resolvedPath
                }
            }
            service = Self.makeService(cliPath: useCLIAdapter ? cliPath : nil)
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            statusItem = item
            item.menu = secondaryMenu
            item.autosaveName = "UpdateBarStatusItem"
            item.isVisible = true
            guard let statusButton = item.button else {
                showError(MenuBarStartupError.missingStatusBarButton)
                return
            }

            statusButton.title = ""
            statusButton.toolTip = "UpdateBar"
            statusButton.setAccessibilityIdentifier("updatebar-status-button")
            statusButton.imagePosition = .imageLeading
            setStatusIcon(.checking, accessibilityLabel: "UpdateBar checking")
            rebuildMenu()
            ProcessInfo.processInfo.disableAutomaticTermination("UpdateBar menu bar app running")
            refreshStatus(refresh: false)
            startMonitoringExternalStateChanges()
            startScheduledMaintenance()
        }

        func applicationWillTerminate(_ notification: Notification) {
            NotificationCenter.default.removeObserver(
                self,
                name: NSWindow.willCloseNotification,
                object: nil
            )
            stateChangeTimer?.invalidate()
            stateChangeTimer = nil
            maintenanceTimer?.invalidate()
            maintenanceTimer = nil
            ProcessInfo.processInfo.enableAutomaticTermination("UpdateBar menu bar app terminated")
            Self.bootstrapDelegate = nil
        }

        private func showSecondaryMenu() {
            statusItem?.button?.performClick(nil)
        }

        @objc private func checkNow() {
            runAction("Checking for updates") { [service] action in
                try service?.checkNow(cancellationToken: action.token)
            }
        }

        @objc private func updateAllApproved() {
            runAction("Updating approved items", isUpdate: true) { [service] action in
                try service?.updateAllApproved(
                    cancellationToken: action.token,
                    onEvent: self.progressHandler(for: action),
                    stopSignal: action.stopSignal
                )
            }
        }

        @objc private func checkForUpdates() {
            updaterController.checkForUpdates(nil)
        }

        @objc private func updateSelected(_ sender: NSMenuItem) {
            guard let action = sender.representedObject as? ItemAction else { return }
            update(id: action.id)
        }

        private func update(id: String) {
            update(ids: [id])
        }

        private func update(ids: [String]) {
            guard !ids.isEmpty else { return }
            let title =
                ids.count == 1
                ? "Updating \(ids[0])"
                : "Updating \(ids.count) selected items"
            runAction(title, isUpdate: true) { [service] action in
                try service?.update(
                    ids: ids,
                    cancellationToken: action.token,
                    onEvent: self.progressHandler(for: action),
                    stopSignal: action.stopSignal
                )
            }
        }

        private func retryFailedUpdates(ids: [String]) {
            let failed = Set(actionCoordinator.lastUpdateProgress.failedIDs)
            let selected = ids.filter { failed.contains($0) }
            guard !selected.isEmpty else { return }
            let title =
                selected.count == 1
                ? "Retrying 1 failed item" : "Retrying \(selected.count) failed items"
            runAction(title, isUpdate: true) { [service] action in
                try service?.retryFailedUpdates(
                    ids: selected,
                    cancellationToken: action.token,
                    onEvent: self.progressHandler(for: action),
                    stopSignal: action.stopSignal
                )
            }
        }

        private func setReviewedApproval(
            id: String, reviewed: CommandApprovalStatus, approving: Bool
        ) {
            let verb = approving ? "Approving" : "Revoking"
            runAction("\(verb) \(id) \(reviewed.field)") { [service] action in
                try service?.setReviewedApproval(
                    id: id,
                    reviewed: reviewed,
                    approving: approving,
                    cancellationToken: action.token
                )
            }
        }

        @objc private func approveField(_ sender: NSMenuItem) {
            guard let action = sender.representedObject as? ApprovalAction else { return }
            setApproval(
                id: action.id,
                reviewed: action.reviewed,
                approving: true,
                confirmation: action.confirmation
            )
        }

        private func setApproval(
            id: String,
            reviewed: CommandApprovalStatus,
            approving: Bool,
            confirmation: MenuBarActionConfirmation?
        ) {
            let fallback = MenuBarActionConfirmation.commandApproval(
                id: id,
                field: reviewed.field,
                approving: approving
            )
            guard confirm(confirmation ?? fallback) else { return }
            let verb = approving ? "Approve" : "Revoke"
            runAction("\(verb) \(id) \(reviewed.field)") { [service] action in
                try service?.setReviewedApproval(
                    id: id, reviewed: reviewed, approving: approving,
                    cancellationToken: action.token)
            }
        }

        @objc private func revokeField(_ sender: NSMenuItem) {
            guard let action = sender.representedObject as? ApprovalAction else { return }
            setApproval(
                id: action.id,
                reviewed: action.reviewed,
                approving: false,
                confirmation: action.confirmation
            )
        }

        @objc private func refreshFromMenu() {
            refreshStatus(refresh: true)
        }

        @objc private func stopCurrentAction() {
            guard !(service is UpdateBarCLIClient) else { return }
            guard actionCoordinator.stopActive() != nil else { return }
            rebuildMenu()
        }

        @objc private func openTUI() {
            launchTUI(in: selectedTerminal())
        }

        @objc private func scanAndAdd() {
            showDashboard(for: .scanAndAdd)
        }

        @objc private func showOverview() {
            showDashboard(for: .overview)
        }

        @objc private func manageItems() {
            showDashboard(for: .manageItems)
        }

        @objc private func openAbout() {
            showDashboard(for: .about)
        }

        private func showDashboard(for action: MenuBarMenuAction) {
            guard let section = dashboardNavigationModel.section(for: action) else { return }
            showDashboard(section)
        }

        private func showDashboard(_ section: DashboardSection) {
            guard let service else {
                showError(MenuBarStartupError.serviceUnavailable)
                return
            }
            activateApplicationForWindowedUI()
            if dashboardPanelController == nil {
                dashboardPanelController = DashboardPanelController(
                    service: service,
                    onItemsChanged: { [weak self] in
                        self?.refreshStatus(refresh: false)
                    },
                    itemActions: itemActions,
                    onCheckForUpdates: { [weak self] in
                        self?.updaterController.checkForUpdates(nil)
                    }
                )
            }
            updateItemsModel()
            dashboardPanelController?.applySidebarQueue(
                SidebarUpdateQueueModel.make(
                    outdatedItems: latestState.outdatedItems,
                    limit: 3
                )
            )
            dashboardPanelController?.showWindowAndReload(selecting: section)
        }

        @objc private func applicationWindowWillClose(_ notification: Notification) {
            restoreAccessoryActivationPolicyIfNeeded()
        }

        private func restoreAccessoryActivationPolicyIfNeeded() {
            DispatchQueue.main.async {
                let hasVisibleTitledWindow = NSApp.windows.contains {
                    $0.isVisible && $0.styleMask.contains(.titled)
                }
                guard !hasVisibleTitledWindow else { return }
                NSApp.setActivationPolicy(.accessory)
            }
        }

        private func activateApplicationForWindowedUI() {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }

        @objc private func openTUIInTerminal(_ sender: NSMenuItem) {
            guard let bundleID = sender.representedObject as? String else { return }
            launchTUI(inTerminalWithBundleID: bundleID)
        }

        private func launchTUI(inTerminalWithBundleID bundleID: String) {
            guard let terminal = installedTerminals().first(where: { $0.id == bundleID }) else {
                return
            }
            UserDefaults.standard.set(bundleID, forKey: Self.tuiTerminalDefaultsKey)
            launchTUI(in: terminal)
        }

        private func launchTUI(in terminal: TUITerminal) {
            let resolvedCLIPath = cliPath.isEmpty ? Self.resolveCLIPath() : cliPath
            guard !resolvedCLIPath.isEmpty else {
                showError(MenuBarStartupError.cliResolverFailed)
                return
            }
            do {
                let commandFileURL = Self.tuiCommandFileURL
                let command = OpenTUICommand(
                    cliPath: resolvedCLIPath,
                    commandFileURL: commandFileURL,
                    terminal: terminal
                )
                try FileManager.default.createDirectory(
                    at: commandFileURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try command.commandFileContents.write(
                    to: commandFileURL,
                    atomically: true,
                    encoding: .utf8
                )
                try FileManager.default.setAttributes(
                    [.posixPermissions: 0o755],
                    ofItemAtPath: commandFileURL.path
                )
                if let auxiliaryFile = command.auxiliaryFile {
                    try FileManager.default.createDirectory(
                        at: auxiliaryFile.url.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    try auxiliaryFile.contents.write(
                        to: auxiliaryFile.url,
                        atomically: true,
                        encoding: .utf8
                    )
                }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: command.executablePath)
                process.arguments = command.arguments
                try process.run()
            } catch {
                showError(error)
            }
        }

        private static let tuiTerminalDefaultsKey = "TUITerminalBundleID"

        private static var tuiCommandFileURL: URL {
            let base =
                FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            return
                base
                .appendingPathComponent("UpdateBar", isDirectory: true)
                .appendingPathComponent("open-tui.command", isDirectory: false)
        }

        private func installedTerminals() -> [TUITerminal] {
            TUITerminal.known.filter {
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.id) != nil
            }
        }

        private func selectedTerminal() -> TUITerminal {
            let installed = installedTerminals()
            if let id = UserDefaults.standard.string(forKey: Self.tuiTerminalDefaultsKey),
                let terminal = installed.first(where: { $0.id == id })
            {
                return terminal
            }
            return installed.first { $0.id == TUITerminal.fallback.id }
                ?? installed.first
                ?? TUITerminal.fallback
        }

        @objc private func openConfig() {
            showDashboard(for: .openConfig)
        }

        @objc private func viewLogs() {
            showDashboard(for: .viewLogs)
        }

        @objc private func quit() {
            NSApplication.shared.terminate(nil)
        }

        private func refreshStatus(refresh: Bool) {
            let refreshToken = refreshGenerationGate.begin()
            isRefreshing = true
            updateItemsModel()
            let presentationMode = MenuBarRefreshPolicy.presentationMode(
                activeActionTitle: actionCoordinator.activeAction?.title
            )
            if presentationMode == .showLoading && !hasLoadedSnapshot {
                setStatusIcon(.checking, accessibilityLabel: "UpdateBar checking")
                let loadingMenu = menuBuilder.makeLoadingMenu()
                applyMenu(from: loadingMenu)
            }
            DispatchQueue.global(qos: .userInitiated).async {
                [service, formatter, dashboardModel] in
                do {
                    guard let service else { return }
                    let refreshed = try service.refreshSnapshot(refresh: refresh)
                    let snapshot = refreshed.status
                    let approvals = refreshed.approvalsByItemID
                    let state = formatter.makeState(
                        from: snapshot,
                        approvalsByItemID: approvals
                    )
                    let events = (try? service.history(since: nil)) ?? []
                    let now = Date()
                    let dashboardSummary = dashboardModel.summary(
                        snapshot: snapshot,
                        events: events,
                        now: now
                    )
                    let updateHistory = MenuBarUpdateHistory(
                        buckets: dashboardSummary.updatesPerDay)
                    let result = MenuBarRefreshResultBox(
                        state: state,
                        snapshot: snapshot,
                        approvals: approvals,
                        updateHistory: updateHistory,
                        events: events,
                        dashboardSummary: dashboardSummary
                    )
                    DispatchQueue.main.async {
                        guard self.refreshGenerationGate.isCurrent(refreshToken) else { return }
                        self.latestState = result.state
                        self.hasLoadedSnapshot = true
                        self.approvalStatuses = result.approvals
                        self.latestUpdateHistory = result.updateHistory
                        self.isRefreshing = false
                        self.popoverError = nil
                        self.rebuildMenu()
                        self.dashboardPanelController?.apply(
                            snapshot: result.snapshot,
                            events: result.events,
                            summary: result.dashboardSummary
                        )
                    }
                } catch {
                    DispatchQueue.main.async {
                        guard self.refreshGenerationGate.isCurrent(refreshToken) else { return }
                        self.showError(error)
                    }
                }
            }
        }

        private func startMonitoringExternalStateChanges() {
            stateChangeTimer?.invalidate()
            let timer = Timer(
                timeInterval: 0.5,
                target: self,
                selector: #selector(refreshExternalStateIfNeeded),
                userInfo: nil,
                repeats: true
            )
            timer.tolerance = 0.1
            RunLoop.main.add(timer, forMode: .common)
            RunLoop.main.add(timer, forMode: .eventTracking)
            stateChangeTimer = timer
        }

        @objc private func refreshExternalStateIfNeeded() {
            guard stateChangeMonitor.poll() else { return }
            guard actionCoordinator.activeAction == nil else { return }
            refreshStatus(refresh: false)
        }

        private func startScheduledMaintenance() {
            let timer = Timer(
                timeInterval: 30, target: self,
                selector: #selector(runScheduledMaintenanceIfDue), userInfo: nil, repeats: true
            )
            timer.tolerance = 1
            RunLoop.main.add(timer, forMode: .common)
            RunLoop.main.add(timer, forMode: .eventTracking)
            maintenanceTimer = timer
            runScheduledMaintenanceIfDue()
        }

        @objc private func runScheduledMaintenanceIfDue() {
            guard let service, actionCoordinator.activeAction == nil,
                !isLoadingMaintenanceConfig
            else { return }
            isLoadingMaintenanceConfig = true
            DispatchQueue.global(qos: .utility).async {
                do {
                    let config = try service.loadConfig()
                    DispatchQueue.main.async {
                        self.isLoadingMaintenanceConfig = false
                        guard
                            let mode = self.dailyScheduler.claimDueRun(
                                config.schedule,
                                isBusy: self.actionCoordinator.activeAction != nil
                            )
                        else { return }
                        let isUpdate = mode == .checkAndUpdate
                        self.runAction(
                            isUpdate ? "Scheduled check and update" : "Scheduled check",
                            isUpdate: isUpdate
                        ) { action in
                            try service.performScheduledMaintenance(
                                mode: mode, cancellationToken: action.token,
                                onEvent: self.progressHandler(for: action),
                                stopSignal: action.stopSignal
                            )
                        }
                    }
                } catch {
                    DispatchQueue.main.async {
                        self.isLoadingMaintenanceConfig = false
                        self.showError(error)
                    }
                }
            }
        }

        private func runAction(
            _ title: String,
            isUpdate: Bool = false,
            _ action: @escaping @Sendable (MenuBarActiveAction) throws -> Void
        ) {
            guard let activeAction = actionCoordinator.begin(title, isUpdate: isUpdate) else {
                rebuildMenu()
                return
            }
            refreshGenerationGate.invalidate()
            isRefreshing = false
            popoverError = nil
            activeUpdateItems = isUpdate ? latestState.outdatedItems : []
            rebuildMenu()
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try action(activeAction)
                    DispatchQueue.main.async {
                        let wasCancelled = activeAction.token.isCancelled
                        self.actionCoordinator.finish(
                            activeAction,
                            outcome: wasCancelled ? .cancelled : .finished
                        )
                        self.refreshAfterActionCompletion()
                    }
                } catch let error as ExecutionError where error.isCancellation {
                    DispatchQueue.main.async {
                        self.actionCoordinator.finish(activeAction, outcome: .cancelled)
                        self.refreshAfterActionCompletion()
                    }
                } catch let error as UpdateBarCLIClientError where error == .cancelled {
                    DispatchQueue.main.async {
                        self.actionCoordinator.finish(activeAction, outcome: .cancelled)
                        self.refreshAfterActionCompletion()
                    }
                } catch {
                    DispatchQueue.main.async {
                        self.actionCoordinator.finish(activeAction, outcome: .failed)
                        self.showError(error)
                        self.refreshAfterActionCompletion()
                    }
                }
            }
        }

        private func refreshAfterActionCompletion() {
            refreshStatus(refresh: false)
        }

        /// Progress arrives on a worker thread; menu state is main-queue only.
        nonisolated private func progressHandler(
            for activeAction: MenuBarActiveAction
        ) -> @Sendable (UpdateProgressEvent) -> Void {
            { event in
                DispatchQueue.main.async {
                    if case .planned(let plan) = event {
                        // A scheduled check can discover updates absent from the previous snapshot.
                        self.activeUpdateItems = plan.filter { $0.decision == .willUpdate }.map {
                            StatusItem(
                                id: $0.id, name: $0.name, category: "",
                                current: $0.current, latest: $0.latest, status: .outdated,
                                pinned: false, lastChecked: nil, error: nil
                            )
                        }
                    }
                    activeAction.apply(event)
                    self.scheduleThrottledMenuRebuild()
                }
            }
        }

        private var pendingMenuRebuild = false

        private func scheduleThrottledMenuRebuild() {
            guard !pendingMenuRebuild else { return }
            pendingMenuRebuild = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self else { return }
                self.pendingMenuRebuild = false
                self.rebuildMenu()
            }
        }

        private func rebuildMenu() {
            guard statusItem != nil else {
                Self.debugLog("cannot rebuild menu before status item exists")
                return
            }
            let activeAction = actionCoordinator.activeAction
            dashboardPanelController?.applySidebarQueue(
                SidebarUpdateQueueModel.make(
                    outdatedItems: latestState.outdatedItems,
                    limit: 3
                )
            )
            if let activeAction {
                setStatusIcon(
                    .checking,
                    accessibilityLabel: "UpdateBar running \(activeAction.title)"
                )
            } else if isRefreshing {
                setStatusIcon(.checking, accessibilityLabel: "UpdateBar refreshing status")
            } else if popoverError != nil {
                setStatusIcon(.attention, accessibilityLabel: "UpdateBar error")
            } else {
                setStatusIcon(
                    latestState.statusIconState,
                    accessibilityLabel: accessibilityLabel(for: latestState)
                )
            }
            let model = menuBuilder.makeMenu(
                state: latestState,
                approvalStatuses: approvalStatuses,
                updateHistory: latestUpdateHistory,
                activeActionTitle: activeAction?.title,
                activeItemProgress: activeAction?.progress,
                activeUpdateItems: activeAction?.isUpdate == true ? activeUpdateItems : nil,
                isStopRequested: activeAction?.isStopRequested ?? false,
                supportsStopAfterCurrent: activeAction?.isUpdate == true
                    && !(service is UpdateBarCLIClient),
                lastActionNotice: activeAction == nil ? actionCoordinator.lastActionNotice : nil
            )
            applyMenu(from: model)
            updateItemsModel()
        }

        private func updateItemsModel() {
            let action = actionCoordinator.activeAction
            itemsModel.update(
                state: latestState,
                approvals: approvalStatuses,
                progress: action?.progress ?? actionCoordinator.lastUpdateProgress,
                activeActionTitle: action?.title,
                isUpdateAction: action?.isUpdate ?? false,
                isRefreshing: isRefreshing,
                stopRequested: action?.isStopRequested ?? actionCoordinator.lastUpdateWasStopped,
                notice: action == nil ? actionCoordinator.lastActionNotice : nil,
                errorMessage: popoverError
            )
            dashboardPanelController?.applyItemsModel(itemsModel)
        }

        private func applyMenu(from model: MenuBarMenuModel) {
            NativeMenuUpdater.apply(makeMenu(from: model), to: secondaryMenu)
        }

        private func makeMenu(from model: MenuBarMenuModel) -> NSMenu {
            let menu = NSMenu()
            menu.autoenablesItems = false
            var occurrences: [String: Int] = [:]
            func identify(_ item: NSMenuItem, _ id: String) {
                let occurrence = occurrences[id, default: 0]
                occurrences[id] = occurrence + 1
                item.identifier = NSUserInterfaceItemIdentifier("\(id)#\(occurrence)")
            }
            for entry in model.entries {
                switch entry {
                case .separator:
                    let item = NSMenuItem.separator()
                    identify(item, "separator:\(menu.items.last?.identifier?.rawValue ?? "start")")
                    menu.addItem(item)
                case .item(let item):
                    let row = menuItem(from: item)
                    identify(row, "item:\(item.id)")
                    menu.addItem(row)
                case .submenu(let submenu):
                    let parent = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
                    identify(parent, "item:\(submenu.id)")
                    MenuBarSystemImageRenderer.apply(
                        systemSymbolName: submenu.systemSymbolName,
                        applicationIcon: nil,
                        accessibilityDescription: submenu.title,
                        to: parent
                    )
                    let child = NSMenu(title: submenu.title)
                    child.autoenablesItems = false
                    for item in submenu.items {
                        let row = menuItem(from: item)
                        row.identifier = NSUserInterfaceItemIdentifier(item.id)
                        child.addItem(row)
                    }
                    parent.submenu = child
                    menu.addItem(parent)
                case .updateHistory(let history):
                    let item = NSMenuItem()
                    identify(item, "history")
                    item.view = MenuBarUpdateHistoryView(history: history)
                    item.isEnabled = false
                    menu.addItem(item)
                }
            }
            return menu
        }

        private func menuItem(from item: MenuBarMenuItem) -> NSMenuItem {
            guard let action = item.action else {
                let menuItem = disabledItem(item.title, toolTip: item.toolTip)
                MenuBarSystemImageRenderer.apply(
                    systemSymbolName: item.systemSymbolName,
                    applicationIcon: nil,
                    accessibilityDescription: item.title,
                    to: menuItem
                )
                return menuItem
            }
            let menuItem = actionItem(item.title, action: selector(for: action))
            menuItem.toolTip = item.toolTip
            menuItem.state = item.isChecked ? .on : .off
            let applicationIcon: NSImage?
            if let bundleID = item.iconAppBundleID,
                let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            {
                applicationIcon = NSWorkspace.shared.icon(forFile: appURL.path)
            } else {
                applicationIcon = nil
            }
            MenuBarSystemImageRenderer.apply(
                systemSymbolName: item.systemSymbolName,
                applicationIcon: applicationIcon,
                accessibilityDescription: item.title,
                to: menuItem
            )
            switch action {
            case .menu:
                break
            case .stopCurrentAction:
                if service is UpdateBarCLIClient {
                    menuItem.action = nil
                    menuItem.isEnabled = false
                    menuItem.toolTip = "Stopping after active commands is unavailable in CLI mode."
                }
            case .update(let id):
                menuItem.representedObject = ItemAction(id: id)
            case .approve(let id, let reviewed), .revoke(let id, let reviewed):
                menuItem.representedObject = ApprovalAction(
                    id: id,
                    reviewed: reviewed,
                    confirmation: item.confirmation
                )
            case .openTUIInTerminal(let bundleID):
                menuItem.representedObject = bundleID
            }
            return menuItem
        }

        private func showError(_ error: Error) {
            let errorDescription = SecretRedactor.redact(String(describing: error))
            Self.debugLog("showing error: \(errorDescription)")
            isRefreshing = false
            guard actionCoordinator.activeAction == nil else {
                rebuildMenu()
                return
            }
            refreshGenerationGate.invalidate()
            popoverError = errorDescription
            setStatusIcon(.attention, accessibilityLabel: "UpdateBar error")
            let model = menuBuilder.makeErrorMenu(
                errorDescription: errorDescription
            )
            applyMenu(from: model)
            updateItemsModel()
            dashboardPanelController?.showErrorIfShown(error)
        }

        private func setStatusIcon(
            _ state: MenuBarStatusIconState,
            accessibilityLabel: String
        ) {
            guard let button = statusItem?.button else { return }
            if renderedStatusIconState != state {
                button.image = statusIconRenderer.image(
                    for: state,
                    showsBadge: state == .checking || state == .attention
                        || latestState.outdatedItems.isEmpty
                )
                renderedStatusIconState = state
            }
            button.title = state == .checking ? "" : latestState.badgeValue ?? ""
            button.imagePosition = .imageLeading
            button.setAccessibilityLabel(accessibilityLabel)
        }

        private func accessibilityLabel(for state: MenuBarState) -> String {
            if let needsAttentionSummary = state.needsAttentionSummary {
                return "UpdateBar \(state.title), \(needsAttentionSummary)"
            }
            return "UpdateBar \(state.title)"
        }

        private static func debugLog(_ message: String) {
            let redactedMessage = SecretRedactor.redact(message)
            FileHandle.standardError.write(Data(("UpdateBarMenuBar: \(redactedMessage)\n").utf8))
            appendLog(redactedMessage)
        }

        private func confirm(_ confirmation: MenuBarActionConfirmation?) -> Bool {
            guard let confirmation else { return true }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = confirmation.title
            alert.informativeText = confirmation.message
            alert.addButton(withTitle: confirmation.confirmButton)
            alert.addButton(withTitle: confirmation.cancelButton)
            return alert.runModal() == .alertFirstButtonReturn
        }

        private static var logDirectory: URL {
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Logs", isDirectory: true)
                .appendingPathComponent("UpdateBar", isDirectory: true)
        }

        private static var logFileURL: URL {
            logDirectory.appendingPathComponent("updatebar-menubar.log", isDirectory: false)
        }

        private static let maxLogFileBytes: Int = 256 * 1024

        private static let dateFormatter: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter
        }()

        private static func appendLog(_ message: String) {
            do {
                try FileManager.default.createDirectory(
                    at: logDirectory,
                    withIntermediateDirectories: true
                )

                let line = "\(dateFormatter.string(from: Date())) UpdateBarMenuBar: \(message)\n"
                let data = Data(line.utf8)

                if FileManager.default.fileExists(atPath: logFileURL.path) {
                    let existing = try Data(contentsOf: logFileURL)
                    let concatenated = existing + data
                    if concatenated.count <= maxLogFileBytes {
                        try concatenated.write(to: logFileURL, options: .atomic)
                        return
                    }
                    let trimmed = concatenated.suffix(maxLogFileBytes)
                    try trimmed.write(to: logFileURL, options: .atomic)
                    return
                }
                try data.write(to: logFileURL)
            } catch {
                // Logging should not block or fail app startup.
            }
        }

        private func actionItem(_ title: String, action: Selector) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            return item
        }

        private func selector(for action: MenuBarMenuItemAction) -> Selector {
            switch action {
            case .menu(let menuAction):
                return selector(for: menuAction)
            case .stopCurrentAction:
                return #selector(stopCurrentAction)
            case .update:
                return #selector(updateSelected(_:))
            case .approve:
                return #selector(approveField(_:))
            case .revoke:
                return #selector(revokeField(_:))
            case .openTUIInTerminal:
                return #selector(openTUIInTerminal(_:))
            }
        }

        private func selector(for action: MenuBarMenuAction) -> Selector {
            switch action {
            case .refreshStatus:
                return #selector(refreshFromMenu)
            case .checkNow:
                return #selector(checkNow)
            case .updateAllApprovedOutdated:
                return #selector(updateAllApproved)
            case .openTUI:
                return #selector(openTUI)
            case .overview:
                return #selector(showOverview)
            case .manageItems:
                return #selector(manageItems)
            case .scanAndAdd:
                return #selector(scanAndAdd)
            case .openConfig:
                return #selector(openConfig)
            case .about:
                return #selector(openAbout)
            case .viewLogs:
                return #selector(viewLogs)
            case .checkForUpdates:
                return #selector(checkForUpdates)
            case .quit:
                return #selector(quit)
            }
        }

        private func disabledItem(_ title: String, toolTip: String? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
            item.toolTip = toolTip ?? title
            return item
        }

        private static func resolveCLIPath() -> String {
            do {
                let resolution = try UpdateBarBinaryResolver().resolve(
                    bundledDirectory: Bundle.main.resourceURL
                )
                let redactedPath = SecretRedactor.redact(resolution.path)
                debugLog("using \(resolution.source.rawValue) updatebar: \(redactedPath)")
                return resolution.path
            } catch {
                debugLog("failed to resolve updatebar path: \(error)")
                return ""
            }
        }

        private static func shouldUseCLIAdapter() -> Bool {
            ProcessInfo.processInfo.environment["UPDATEBAR_MENUBAR_ADAPTER"] == "cli"
        }

        private static func makeService(cliPath: String?) -> any MenuBarServicing {
            if shouldUseCLIAdapter(), let cliPath, !cliPath.isEmpty {
                debugLog("using CLI subprocess menu bar adapter")
                return UpdateBarCLIClient(executablePath: cliPath)
            }
            if shouldUseCLIAdapter() {
                debugLog("CLI adapter requested but no executable was resolved; using core adapter")
            }
            let environment = ProcessInfo.processInfo.environment
            debugLog("using direct UpdateBarCore menu bar adapter")
            return CoreMenuBarService(
                githubToken: environment["GITHUB_TOKEN"] ?? environment["GH_TOKEN"]
            )
        }
    }

    private final class ItemAction: NSObject {
        let id: String

        init(id: String) {
            self.id = id
        }
    }

    private final class ApprovalAction: NSObject {
        let id: String
        let reviewed: CommandApprovalStatus
        let confirmation: MenuBarActionConfirmation?

        init(id: String, reviewed: CommandApprovalStatus, confirmation: MenuBarActionConfirmation?)
        {
            self.id = id
            self.reviewed = reviewed
            self.confirmation = confirmation
        }
    }

    private enum MenuBarStartupError: Error, CustomStringConvertible {
        case missingStatusBarButton
        case cliResolverFailed
        case serviceUnavailable

        var description: String {
            switch self {
            case .missingStatusBarButton:
                return "Failed to create menu bar button"
            case .cliResolverFailed:
                return "Unable to resolve updatebar executable for Open TUI"
            case .serviceUnavailable:
                return "UpdateBar service is unavailable"
            }
        }
    }
#else
    import Foundation

    @main
    enum UpdateBarMenuBarUnsupported {
        static func main() {
            FileHandle.standardError.write(
                Data("updatebar-menubar is only supported on macOS\n".utf8))
        }
    }
#endif
