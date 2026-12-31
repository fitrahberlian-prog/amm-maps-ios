import SwiftUI

@main
struct AMMMapsWatchApp: App {
    @StateObject private var viewModel = WatchViewModel()

    var body: some Scene {
        WindowGroup {
            WatchRootView(viewModel: viewModel)
        }
    }
}
