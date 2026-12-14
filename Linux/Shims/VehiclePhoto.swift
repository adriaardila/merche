#if !canImport(ImageIO)
import CGdkPixbuf
import Foundation

/// One part of a top-view package, such as an open door, as on macOS.
struct TopViewLayer {
    /// The layer's encoded image.
    let image: Data
    let frameRect: CGRect // Fraction of the body rectangle, including doors that extend past its bounds.
}

/// Linux counterpart of the macOS `VehiclePhoto` in Merche/VehicleImage.swift.
/// The shared code only needs to know that a download is a valid image and
/// whether it has transparent pixels. The Linux interface decodes `original`.
struct VehiclePhoto: Identifiable {
    let id: URL
    let view: VehicleViewpoint
    let original: Data
    let hasTransparency: Bool
    let pixels: CGSize
    /// Empty until top-view packages are unpacked on Linux.
    let topViewLayers: [String: TopViewLayer] = [:]

    init(id: URL, view: VehicleViewpoint, download: Data) throws {
        self.id = id
        self.view = view
        if view == .topView, download.starts(with: [0x50, 0x4b, 0x03, 0x04]) {
            // TODO: unpack top-view packages with libarchive, as Merche/TopViewImage.m does on macOS.
            throw AppError.formatError
        }
        original = download
        guard let pixbuf = PixelBuffer(download) else { throw AppError.formatError }
        pixels = CGSize(width: pixbuf.width, height: pixbuf.height)
        hasTransparency = pixbuf.hasTransparentPixels
    }
}

/// A decoded image held by GdkPixbuf.
struct PixelBuffer {
    let width: Int
    let height: Int
    let hasTransparentPixels: Bool

    init?(_ data: Data) {
        guard !data.isEmpty, let loader = gdk_pixbuf_loader_new() else { return nil }
        defer { g_object_unref(loader) }
        var writeError: UnsafeMutablePointer<GError>?
        var closeError: UnsafeMutablePointer<GError>?
        let written = data.withUnsafeBytes { bytes in
            gdk_pixbuf_loader_write(loader, bytes.baseAddress?.assumingMemoryBound(to: guchar.self), gsize(bytes.count), &writeError)
        }
        // The loader must be closed even after a failed write.
        let closed = gdk_pixbuf_loader_close(loader, &closeError)
        if let writeError { g_error_free(writeError) }
        if let closeError { g_error_free(closeError) }
        guard written != 0, closed != 0, let pixbuf = gdk_pixbuf_loader_get_pixbuf(loader) else { return nil }
        width = Int(gdk_pixbuf_get_width(pixbuf))
        height = Int(gdk_pixbuf_get_height(pixbuf))
        hasTransparentPixels = Self.transparency(pixbuf, width: width, height: height)
    }

    // Like the macOS check, an alpha channel alone isn't enough: some pixel must be translucent.
    private static func transparency(_ pixbuf: OpaquePointer, width: Int, height: Int) -> Bool {
        guard gdk_pixbuf_get_has_alpha(pixbuf) != 0, gdk_pixbuf_get_n_channels(pixbuf) == 4,
              gdk_pixbuf_get_bits_per_sample(pixbuf) == 8, let pixels = gdk_pixbuf_read_pixels(pixbuf) else { return false }
        let stride = Int(gdk_pixbuf_get_rowstride(pixbuf))
        for y in 0..<height {
            let row = pixels + y * stride
            for x in 0..<width where row[x * 4 + 3] < 255 { return true }
        }
        return false
    }
}
#endif
