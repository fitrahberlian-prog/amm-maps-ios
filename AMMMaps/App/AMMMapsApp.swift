import SwiftUI
import UIKit

final class AMMAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad {
            return .landscape
        }
        return .allButUpsideDown
    }
}

@main
struct AMMMapsApp: App {
    @UIApplicationDelegateAdaptor(AMMAppDelegate.self) private var appDelegate
    @StateObject private var viewModel = MapViewModel()

    var body: some Scene {
        WindowGroup {
            AMMRootView(viewModel: viewModel)
                .onOpenURL { url in
                    viewModel.handleIncomingFileURL(url)
                }
                .onContinueUserActivity(HandoffActivityType.viewMap) { activity in
                    viewModel.restoreFromHandoffActivity(activity)
                }
                .onContinueUserActivity(HandoffActivityType.digitize) { activity in
                    viewModel.restoreFromHandoffActivity(activity)
                }
        }
    }
}

struct AMMRootView: View {
    @ObservedObject var viewModel: MapViewModel
    @Environment(\.colorScheme) private var systemColorScheme

    private var isIPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    private var effectiveIsDark: Bool {
        switch viewModel.themeMode {
        case .dark: return true
        case .light: return false
        case .system: return systemColorScheme == .dark
        }
    }

    private var preferredScheme: ColorScheme? {
        switch viewModel.themeMode {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }

    var body: some View {
        ZStack {
            if let map = viewModel.activeMap {
                if isIPad {
                    IPadQgisWorkspaceView(viewModel: viewModel, map: map, isDark: effectiveIsDark)
                } else {
                    MapViewerView(viewModel: viewModel, map: map, isDark: effectiveIsDark)
                }
            } else {
                MapLibraryView(viewModel: viewModel, isDark: effectiveIsDark)
            }

            // Busy progress overlay
            if let busy = viewModel.busyMessage {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                VStack(spacing: 12) {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(1.2)
                    Text(busy)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(hex: 0x0F172A, alpha: 0.92))
                )
                .padding(32)
            }

            // Floating Toast Banner
            if let toast = viewModel.toastMessage {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(
                            Capsule()
                                .fill(Color(hex: 0x0F172A, alpha: 0.92))
                                .shadow(color: .black.opacity(0.3), radius: 6, x: 0, y: 3)
                        )
                        .padding(.horizontal, 20)
                        .padding(.bottom, viewModel.activeMap != nil ? 90 : 84)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .allowsHitTesting(false)
                .animation(.easeInOut(duration: 0.22), value: viewModel.toastMessage)
            }
        }
        .preferredColorScheme(preferredScheme)
    }
}
