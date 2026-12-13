#if os(macOS)
    import AppKit
    import Foundation
    import SwiftUI
    import UpdateBarCore
    import UpdateBarMenuBar

    final class DashboardPanelController: NSWindowController, NSWindowDelegate {
        private let service: any MenuBarServicing
        private let model = DashboardModel()
        private var navigationModel = DashboardNavigationModel()
        private let splitViewController = NSSplitViewController()
        private let sidebarViewController = DashboardSidebarViewController()
        private let contentContainerViewController = NSViewController()
        private let overviewViewController = NSViewController()
        private let overviewHostingView: NSHostingView<AnyView> = NSHostingView(
            rootView: AnyView(ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity))
        )
        private let settingsViewController: SettingsViewController
        private let aboutViewController: AboutViewController
        private let logsViewController = LogsViewController()
        private let templatesViewController = TemplatesViewController()
        private let manageItemsViewController: ManageItemsViewController
        private let scanViewController: ScanViewController
        private weak var visibleContentViewController: NSViewController?
        private var reloadGeneration = 0
        private var dashboardErrorQueue = DashboardErrorQueue()

        init(
            service: any MenuBarServicing,
            onItemsChanged: @escaping () -> Void,
            itemActions: MenuBarPopoverActions,
            onCheckForUpdates: @escaping () -> Void
        ) {
            self.service = service
            settingsViewController = SettingsViewController(
                service: service,
                onSaved: onItemsChanged,
                onCheckForUpdates: onCheckForUpdates
            )
            aboutViewController = AboutViewController()
            manageItemsViewController = ManageItemsViewController(
                service: service,
                onChanged: onItemsChanged,
                actions: itemActions,
                supportsStopping: !(service is UpdateBarCLIClient)
            )
            scanViewController = ScanViewController(service: service, onChanged: {})
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "Dashboard"
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 760, height: 420)
            super.init(window: window)
            window.delegate = self

            overviewViewController.view = overviewHostingView
            contentContainerViewController.view = NSView()
            let sidebarItem = NSSplitViewItem(
                sidebarWithViewController: sidebarViewController
            )
            sidebarItem.minimumThickness = 150
            sidebarItem.maximumThickness = 190
            sidebarItem.canCollapse = false
            let contentItem = NSSplitViewItem(
                viewController: contentContainerViewController
            )
            splitViewController.addSplitViewItem(sidebarItem)
            splitViewController.addSplitViewItem(contentItem)
            window.contentViewController = splitViewController

            scanViewController.onChanged = { [weak self] in
                guard let self else { return }
                self.reloadGeneration &+= 1
                onItemsChanged()
            }
            sidebarViewController.onSelectionChanged = { [weak self] section in
                self?.select(section)
            }
            sidebarViewController.onOpenItems = { [weak self] in
                self?.select(.items)
            }
            manageItemsViewController.onError = { [weak self] error in
                self?.showErrorIfShown(error)
            }
            scanViewController.onError = { [weak self] error in
                self?.presentDashboardError(error)
            }
            select(.overview)
            window.center()
        }

        required init?(coder: NSCoder) {
            nil
        }

        func showWindowAndReload(selecting section: DashboardSection) {
            select(section)
            if section == .settings { settingsViewController.reload() }
            showWindow(nil)
            window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            reload()
        }

        func reloadIfShown() {
            guard window?.isVisible == true else { return }
            reload()
        }

        func apply(
            snapshot: StatusSnapshot,
            events: [HistoryEvent],
            summary: DashboardSummary
        ) {
            guard window?.isVisible == true else { return }
            reloadGeneration &+= 1
            apply(summary)
            logsViewController.apply(events: events)
            scanViewController.applyRegisteredItems(snapshot.items)
        }

        func applySidebarQueue(_ queue: SidebarUpdateQueue) {
            sidebarViewController.apply(updateQueue: queue)
        }

        func applyItemsModel(_ model: MenuBarPopoverModel) {
            manageItemsViewController.apply(model: model)
        }

        func showErrorIfShown(_ error: Error) {
            guard window?.isVisible == true else { return }
            reloadGeneration &+= 1
            presentDashboardError(error)
        }

        func reload() {
            reloadGeneration &+= 1
            let generation = reloadGeneration
            DispatchQueue.global(qos: .userInitiated).async { [service, model] in
                do {
                    let now = Date()
                    let snapshot = try service.status(refresh: false)
                    let events = try service.history(since: nil)
                    let summary = model.summary(snapshot: snapshot, events: events, now: now)
                    DispatchQueue.main.async {
                        guard generation == self.reloadGeneration else { return }
                        self.apply(summary)
                        self.logsViewController.apply(events: events)
                        self.scanViewController.applyRegisteredItems(snapshot.items)
                    }
                } catch {
                    DispatchQueue.main.async {
                        guard generation == self.reloadGeneration else { return }
                        self.presentDashboardError(error)
                    }
                }
            }
        }

        func windowWillClose(_ notification: Notification) {
            reloadGeneration &+= 1
            scanViewController.invalidateScanSession()
            dashboardErrorQueue.clear()
        }

        private func select(_ section: DashboardSection) {
            navigationModel.select(section)
            sidebarViewController.select(navigationModel.selectedSection)
            showContent(controller(for: navigationModel.selectedSection))
        }

        private func controller(for section: DashboardSection) -> NSViewController {
            switch section {
            case .overview:
                return overviewViewController
            case .items:
                return manageItemsViewController
            case .scan:
                return scanViewController
            case .templates:
                return templatesViewController
            case .logs:
                return logsViewController
            case .settings:
                return settingsViewController
            case .about:
                return aboutViewController
            }
        }

        private func showContent(_ controller: NSViewController) {
            guard visibleContentViewController !== controller else { return }
            visibleContentViewController?.view.removeFromSuperview()
            visibleContentViewController?.removeFromParent()

            contentContainerViewController.addChild(controller)
            let contentView = controller.view
            contentView.translatesAutoresizingMaskIntoConstraints = false
            contentContainerViewController.view.addSubview(contentView)
            NSLayoutConstraint.activate([
                contentView.leadingAnchor.constraint(
                    equalTo: contentContainerViewController.view.leadingAnchor),
                contentView.trailingAnchor.constraint(
                    equalTo: contentContainerViewController.view.trailingAnchor),
                contentView.topAnchor.constraint(
                    equalTo: contentContainerViewController.view.topAnchor),
                contentView.bottomAnchor.constraint(
                    equalTo: contentContainerViewController.view.bottomAnchor),
            ])
            visibleContentViewController = controller
        }

        private func apply(_ summary: DashboardSummary) {
            let view = DashboardOverviewView(summary: summary)
            overviewHostingView.rootView = AnyView(view)
        }

        private func presentDashboardError(_ error: Error) {
            guard let window, window.isVisible else { return }
            dashboardErrorQueue.enqueue(
                SecretRedactor.redact(String(describing: error))
            )
            presentNextDashboardErrorIfPossible()
        }

        private func presentNextDashboardErrorIfPossible() {
            guard let window, window.isVisible, window.attachedSheet == nil,
                let presentation = dashboardErrorQueue.beginNextPresentation()
            else { return }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "UpdateBar"
            alert.informativeText = presentation.message
            alert.beginSheetModal(for: window) { [weak self] _ in
                guard let self,
                    self.dashboardErrorQueue.finishPresentation(token: presentation.token)
                else { return }
                self.presentNextDashboardErrorIfPossible()
            }
        }
    }
#endif
