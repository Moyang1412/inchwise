import Foundation

extension WorkspaceStore {
    var systemHealthSidecarState: SystemHealth.SidecarState {
        guard integrationCredentials.usesKeychain else {
            let directory = appRoot.appendingPathComponent("sidecar", isDirectory: true)
            return SidecarBridgeService.containsSidecarHub(directory) ? .ready : .notInstalled
        }

        let sidecar = SidecarBridgeService.shared
        if sidecar.isWidgetServerRunning { return .widgetRunning }
        return sidecar.resolveSidecarDirectory() == nil ? .notInstalled : .ready
    }
}
