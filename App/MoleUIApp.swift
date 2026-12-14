import SwiftUI

@main
struct MoleUIApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Mole UI", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 860, minHeight: 560)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Quitting mid-removal would leave the job half done.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Activity.destructiveCount > 0 else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Mole is still removing files"
        alert.informativeText = "Quitting now can leave a removal half done."
        alert.addButton(withTitle: "Keep Running")
        alert.addButton(withTitle: "Quit Anyway").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}

enum Activity {
    @MainActor static var destructiveCount = 0
}

enum Pane: String, CaseIterable, Identifiable {
    case status = "Status", clean = "Clean", optimize = "Optimize", uninstall = "Uninstall"
    case purge = "Purge", docker = "Docker", installers = "Installers", disk = "Disk", history = "History"
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .status: "gauge.with.dots.needle.50percent"
        case .clean: "sparkles"
        case .optimize: "wrench.and.screwdriver"
        case .uninstall: "trash"
        case .purge: "hammer"
        case .docker: "cube.box"
        case .installers: "shippingbox"
        case .disk: "chart.pie"
        case .history: "clock"
        }
    }
}

/// Lives above the panes so results survive switching between them.
@MainActor @Observable
final class AppModel {
    var pane: Pane = Pane(rawValue: ProcessInfo.processInfo.environment["MOLE_UI_PANE"] ?? "") ?? .status
    let status = StatusModel()
    let clean = ReportModel(command: "clean")
    let optimize = ReportModel(command: "optimize")
    let uninstall = UninstallModel()
    let purge = PurgeModel()
    let docker = DockerModel()
    let installers = InstallerModel()
    let disk = DiskModel()
    let history = HistoryModel()

    #if DEBUG
    init() {
        guard ProcessInfo.processInfo.environment["MOLE_UI_AUTOSCAN"] == "1" else { return }
        switch pane {
        case .clean: clean.preview()
        case .optimize: optimize.preview()
        case .purge: purge.scan()
        case .installers: installers.scan()
        default: break
        }
    }
    #endif
}

struct ContentView: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(Pane.allCases, selection: Binding(get: { model.pane }, set: { model.pane = $0 ?? model.pane })) { pane in
                Label(pane.rawValue, systemImage: pane.icon).tag(pane)
            }
            .navigationSplitViewColumnWidth(170)
        } detail: {
            detail.navigationTitle(model.pane.rawValue)
        }
    }

    @ViewBuilder private var detail: some View {
        switch model.pane {
        case .status: StatusView(model: model.status)
        case .clean: ReportView(model: model.clean)
        case .optimize: ReportView(model: model.optimize)
        case .uninstall: UninstallView(model: model.uninstall)
        case .purge: PurgeView(model: model.purge)
        case .docker: DockerView(model: model.docker)
        case .installers: InstallerView(model: model.installers)
        case .disk: DiskView(model: model.disk)
        case .history: HistoryView(model: model.history)
        }
    }
}
