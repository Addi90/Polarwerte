import SwiftUI

@main
struct PolarwerteApp: App {
    @StateObject private var model = DashboardModel()
    #if os(iOS)
    @Environment(\.scenePhase) private var scenePhase
    #endif

    var body: some Scene {
        #if os(macOS)
        Window("Polarwerte", id: "dashboard") {
            DashboardView(model: model)
                .frame(minWidth: 510, minHeight: 560)
                .onDisappear(perform: model.stop)
        }
        .defaultSize(width: 1050, height: 630)
        #else
        WindowGroup {
            DashboardView(model: model)
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .background: model.pauseForBackground()
                    case .active: model.resumeFromBackground()
                    default: break
                    }
                }
        }
        #endif
    }
}
