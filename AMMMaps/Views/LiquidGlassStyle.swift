import SwiftUI
import UIKit

/// Automatic short app version formatter (e.g. "5.1.0" -> "5.1").
enum AMMAppVersion {
    static var full: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "5.1.0"
    }

    static var short: String {
        let parts = full.split(separator: ".")
        if parts.count >= 3 && parts.last == "0" {
            return parts.dropLast().joined(separator: ".")
        }
        return full
    }
}

/// Apple Liquid Glass surface modifier for iPhone UI.
/// Uses native iOS 26 `.glassEffect(...)` when compiled/running on iOS 26+, and a specular
/// translucent ultraThinMaterial Liquid Glass refraction surface on iOS 16–18.
struct AMMLiquidGlassModifier: ViewModifier {
    var cornerRadius: CGFloat = 16
    var isDark: Bool = false
    var tintColor: Color? = nil

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(
                    tintColor != nil ? .regular.tint(tintColor!).interactive() : .regular.interactive(),
                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                )
        } else {
            legacyLiquidGlass(content)
        }
        #else
        legacyLiquidGlass(content)
        #endif
    }

    @ViewBuilder
    private func legacyLiquidGlass(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if let tintColor {
                        shape.fill(tintColor.opacity(isDark ? 0.34 : 0.24))
                    } else {
                        shape.fill(isDark ? Color(hex: 0x0B151D, alpha: 0.36) : Color.white.opacity(0.32))
                    }
                    shape.fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDark ? 0.18 : 0.45),
                                Color.white.opacity(0.02)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            )
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDark ? 0.34 : 0.68),
                            Color.white.opacity(isDark ? 0.08 : 0.16)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.9
                )
            )
            .shadow(color: .black.opacity(isDark ? 0.34 : 0.14), radius: 10, x: 0, y: 4)
    }
}

struct AMMLiquidGlassCircleModifier: ViewModifier {
    var isDark: Bool = false
    var tintColor: Color? = nil

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(
                    tintColor != nil ? .regular.tint(tintColor!).interactive() : .regular.interactive(),
                    in: Circle()
                )
        } else {
            legacyCircle(content)
        }
        #else
        legacyCircle(content)
        #endif
    }

    @ViewBuilder
    private func legacyCircle(_ content: Content) -> some View {
        content
            .background(
                ZStack {
                    Circle().fill(.ultraThinMaterial)
                    if let tintColor {
                        Circle().fill(tintColor.opacity(isDark ? 0.45 : 0.32))
                    } else {
                        Circle().fill(isDark ? Color(hex: 0x0F172A, alpha: 0.45) : Color.white.opacity(0.38))
                    }
                    Circle().fill(
                        LinearGradient(
                            colors: [Color.white.opacity(isDark ? 0.22 : 0.52), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            )
            .clipShape(Circle())
            .overlay(
                Circle().strokeBorder(Color.white.opacity(isDark ? 0.30 : 0.62), lineWidth: 0.85)
            )
            .shadow(color: .black.opacity(isDark ? 0.36 : 0.16), radius: 8, x: 0, y: 3)
    }
}

extension View {
    func ammLiquidGlass(cornerRadius: CGFloat = 16, isDark: Bool = false, tint: Color? = nil) -> some View {
        modifier(AMMLiquidGlassModifier(cornerRadius: cornerRadius, isDark: isDark, tintColor: tint))
    }

    func ammLiquidGlassCircle(isDark: Bool = false, tint: Color? = nil) -> some View {
        modifier(AMMLiquidGlassCircleModifier(isDark: isDark, tintColor: tint))
    }
}

// MARK: - Fullscreen Pinch-to-Zoom Photo Viewer + Save to Photos Gallery

struct FullscreenPhotoZoomSheet: View {
    let image: UIImage
    let title: String
    @Environment(\.dismiss) private var dismiss

    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var savedBanner: String? = nil
    @State private var showShareSheet = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .scaleEffect(scale)
                .offset(offset)
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            scale = min(max(lastScale * value, 1.0), 6.0)
                        }
                        .onEnded { _ in
                            lastScale = scale
                            if scale <= 1.02 {
                                withAnimation(.spring()) {
                                    scale = 1.0
                                    lastScale = 1.0
                                    offset = .zero
                                    lastOffset = .zero
                                }
                            }
                        }
                )
                .simultaneousGesture(
                    DragGesture()
                        .onChanged { v in
                            if scale > 1.02 {
                                offset = CGSize(
                                    width: lastOffset.width + v.translation.width,
                                    height: lastOffset.height + v.translation.height
                                )
                            }
                        }
                        .onEnded { _ in
                            lastOffset = offset
                        }
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring()) {
                        if scale > 1.2 {
                            scale = 1.0
                            lastScale = 1.0
                            offset = .zero
                            lastOffset = .zero
                        } else {
                            scale = 2.6
                            lastScale = 2.6
                        }
                    }
                }

            VStack {
                HStack {
                    Text(title.isEmpty ? "Foto" : title)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundColor(.white)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.black.opacity(0.62))

                Spacer()

                if let savedBanner {
                    Text(savedBanner)
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color(hex: 0x059669))
                        .clipShape(Capsule())
                        .padding(.bottom, 8)
                }

                HStack(spacing: 12) {
                    Button {
                        PhotoLibrarySaver.save(image) { ok in
                            savedBanner = ok ? "Foto tersimpan ke Galeri" : "Gagal menyimpan (cek izin Foto)"
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
                                savedBanner = nil
                            }
                        }
                    } label: {
                        Label("Simpan Foto", systemImage: "square.and.arrow.down")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: 0x0F766E))

                    Button {
                        showShareSheet = true
                    } label: {
                        Label("Bagikan", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(Color.black.opacity(0.72))
            }
        }
        .sheet(isPresented: $showShareSheet) {
            ShareActivitySheet(items: [image])
        }
    }
}

final class PhotoLibrarySaver: NSObject {
    private static var active: [PhotoLibrarySaver] = []
    private let completion: (Bool) -> Void

    private init(completion: @escaping (Bool) -> Void) {
        self.completion = completion
    }

    static func save(_ image: UIImage, completion: @escaping (Bool) -> Void) {
        let saver = PhotoLibrarySaver(completion: completion)
        active.append(saver)
        UIImageWriteToSavedPhotosAlbum(image, saver, #selector(saveCompleted(_:didFinishSavingWithError:contextInfo:)), nil)
    }

    @objc private func saveCompleted(_ image: UIImage, didFinishSavingWithError error: Error?, contextInfo: UnsafeRawPointer) {
        DispatchQueue.main.async {
            self.completion(error == nil)
            PhotoLibrarySaver.active.removeAll { $0 === self }
        }
    }
}
