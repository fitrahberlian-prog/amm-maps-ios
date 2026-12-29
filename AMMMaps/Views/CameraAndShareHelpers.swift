import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Native iPhone Camera or Photo Library picker using UIImagePickerController.
struct ImagePickerSheet: UIViewControllerRepresentable {
    let sourceType: UIImagePickerController.SourceType
    let onPicked: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.delegate = context.coordinator
        if UIImagePickerController.isSourceTypeAvailable(sourceType) {
            picker.sourceType = sourceType
        } else {
            picker.sourceType = .photoLibrary
        }
        picker.allowsEditing = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let parent: ImagePickerSheet
        init(parent: ImagePickerSheet) { self.parent = parent }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let img = info[.originalImage] as? UIImage {
                parent.onPicked(img)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

/// Document picker supporting GeoPDF/GeoTIFF/ECW maps, Pro GIS & Mining layers (GPKG, SHP, CSV, 00T, BMF, STR, DTM, MDL, ECW, DXF, KMZ, KML, GeoJSON), QGIS Projects (.qgs/.qgz), and Continuity session files.
struct DocumentFilePicker: UIViewControllerRepresentable {
    enum Mode {
        case geoPdf         // iPhone: PDF | iPad: PDF + GeoTIFF + ECW
        case vectorLayer    // iPhone: KMZ/KML/DXF | iPad: + GPKG, SHP, CSV, 00T, BMF, STR, DTM, MDL, ECW, GeoJSON, QGS/QGZ
        case qgisProject    // .qgs / .qgz QGIS Project
        case anyGisFile     // Relinker / Companion .str picker
        case handoffSession // .ammproj Continuity snapshot
    }

    let mode: Mode
    let onPicked: (URL) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let isIPad = UIDevice.current.userInterfaceIdiom == .pad
        let types: [UTType]
        switch mode {
        case .geoPdf:
            if isIPad {
                var list: [UTType] = [.pdf, .tiff, .data, .item]
                for ext in ["ecw", "tif", "tiff"] {
                    if let ut = UTType(filenameExtension: ext) { list.insert(ut, at: 0) }
                }
                types = list
            } else {
                types = [.pdf]
            }
        case .vectorLayer:
            if isIPad {
                var list: [UTType] = [.xml, .zip, .commaSeparatedText, .plainText, .json, .data, .item]
                for ext in ["gpkg", "shp", "00t", "bmf", "str", "dtm", "mdl", "ecw", "qgs", "qgz", "kmz", "kml", "dxf", "geojson", "csv", "tif", "tiff"] {
                    if let ut = UTType(filenameExtension: ext) { list.insert(ut, at: 0) }
                }
                types = list
            } else {
                var list: [UTType] = [.xml, .zip, .data, .item]
                for ext in ["kmz", "kml", "dxf"] {
                    if let ut = UTType(filenameExtension: ext) { list.insert(ut, at: 0) }
                }
                types = list
            }
        case .qgisProject:
            var list: [UTType] = [.xml, .zip, .data, .item]
            for ext in ["qgz", "qgs"] {
                if let ut = UTType(filenameExtension: ext) { list.insert(ut, at: 0) }
            }
            types = list
        case .anyGisFile:
            types = [.item, .data]
        case .handoffSession:
            var list: [UTType] = [.json, .data, .item]
            if let ut = UTType(filenameExtension: "ammproj") { list.insert(ut, at: 0) }
            types = list
        }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: DocumentFilePicker
        init(parent: DocumentFilePicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first {
                parent.onPicked(url)
            }
            parent.dismiss()
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.dismiss()
        }
    }
}

/// Native iOS Files exporter ("Simpan ke Perangkat / Files") using UIDocumentPickerViewController.
struct DocumentExportPicker: UIViewControllerRepresentable {
    let url: URL
    let onCompleted: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: DocumentExportPicker
        init(parent: DocumentExportPicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            parent.onCompleted(true)
            parent.dismiss()
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCompleted(false)
            parent.dismiss()
        }
    }
}

/// Native iOS Share Sheet (AirDrop, WhatsApp, Avenza Maps iOS, Files, Mail, Telegram, etc.).
struct ShareActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    var excludedActivityTypes: [UIActivity.ActivityType]? = nil

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.excludedActivityTypes = excludedActivityTypes
        return vc
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// Displays an Avenza PNG symbol from the bundle with graceful vector fallback.
struct AvenzaSymbolImageView: View {
    let symbolId: String
    let size: CGFloat

    var body: some View {
        let sym = AvenzaSymbolCatalog.byId(symbolId)
        if let uiImg = AvenzaIconCache.shared.image(for: sym.id) {
            Image(uiImage: uiImg)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            Image(systemName: "mappin.circle.fill")
                .resizable()
                .scaledToFit()
                .foregroundColor(Color(hexString: sym.fallbackColorHex))
                .frame(width: size, height: size)
        }
    }
}
