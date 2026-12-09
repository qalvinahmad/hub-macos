import AppKit
import CoreImage.CIFilterBuiltins

enum QRCode {
    static func image(for text: String, scale: CGFloat = 12) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) else {
            return nil
        }
        let context = CIContext()
        guard let cg = context.createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: output.extent.width, height: output.extent.height))
    }

    /// Android's "Pair device with QR code" expects: WIFI:T:ADB;S:<service name>;P:<password>;;
    static func adbPairingPayload(name: String, password: String) -> String {
        "WIFI:T:ADB;S:\(name);P:\(password);;"
    }

    static func randomString(_ length: Int) -> String {
        let chars = Array("abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0..<length).map { _ in chars.randomElement()! })
    }
}
