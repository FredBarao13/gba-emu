import SwiftUI
import UIKit

/// "Choose the cover": the picture sits under a fixed 3:2 window; drag to move it and pinch
/// (or use the slider) to zoom. Saving renders exactly what is inside the window.
struct CoverCropView: View {
    let original: UIImage
    let gameTitle: String
    /// JPEG of the cropped cover, or nil when cancelled.
    let onFinish: (Data?) -> Void

    @State private var zoom: Double = 1
    @State private var committedZoom: Double = 1
    @State private var offset: CGSize = .zero
    @State private var committedOffset: CGSize = .zero
    @State private var windowWidth: Double = 300

    private var imageWidth: Double { return Double(original.size.width) }
    private var imageHeight: Double { return Double(original.size.height) }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let width = max(120, Double(geo.size.width) - 32)
                let window = CoverCrop.windowSize(width: width)
                VStack(spacing: 18) {
                    Spacer(minLength: 0)
                    cropWindow(width: window.width, height: window.height)
                        .onAppear { windowWidth = window.width }
                        .onChange(of: window.width) { newValue in
                            windowWidth = newValue
                            offset = clamped(offset, zoom: zoom)
                            committedOffset = offset
                        }
                    HStack(spacing: 12) {
                        Image(systemName: "minus.magnifyingglass")
                        Slider(value: zoomBinding, in: 1...CoverCrop.maxZoom)
                        Image(systemName: "plus.magnifyingglass")
                    }
                    .padding(.horizontal, 24)
                    Text("Arraste para mover e use dois dedos (ou o controle acima) para dar zoom. A parte dentro da moldura vira a capa de \"\(gameTitle)\".")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle("Escolher capa")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancelar") { onFinish(nil) }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Usar capa") { onFinish(render()) }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    // MARK: - Window

    private func baseScale(_ width: Double, _ height: Double) -> Double {
        return CoverCrop.baseScale(imageWidth: imageWidth, imageHeight: imageHeight, windowWidth: width, windowHeight: height)
    }

    private func cropWindow(width: Double, height: Double) -> some View {
        let scale = baseScale(width, height) * zoom
        return ZStack {
            Color.black
            Image(uiImage: original)
                .resizable()
                .interpolation(.high)
                .frame(width: imageWidth * scale, height: imageHeight * scale)
                .offset(offset)
        }
        .frame(width: width, height: height)
        .clipped()
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.8), lineWidth: 2))
        .shadow(radius: 4)
        .contentShape(Rectangle())
        .gesture(
            DragGesture()
                .onChanged { value in
                    let moved = CGSize(width: committedOffset.width + value.translation.width,
                                       height: committedOffset.height + value.translation.height)
                    offset = clamped(moved, zoom: zoom)
                }
                .onEnded { _ in
                    committedOffset = offset
                }
        )
        .simultaneousGesture(
            MagnificationGesture()
                .onChanged { value in
                    zoom = CoverCrop.clampZoom(committedZoom * Double(value))
                    offset = clamped(committedOffset, zoom: zoom)
                }
                .onEnded { _ in
                    committedZoom = zoom
                    committedOffset = offset
                }
        )
    }

    private var zoomBinding: Binding<Double> {
        return Binding(
            get: { zoom },
            set: { newValue in
                zoom = CoverCrop.clampZoom(newValue)
                committedZoom = zoom
                offset = clamped(offset, zoom: zoom)
                committedOffset = offset
            }
        )
    }

    private func clamped(_ value: CGSize, zoom: Double) -> CGSize {
        let size = CoverCrop.windowSize(width: windowWidth)
        let result = CoverCrop.clampOffset((Double(value.width), Double(value.height)),
                                           imageWidth: imageWidth, imageHeight: imageHeight,
                                           windowWidth: size.width, windowHeight: size.height, zoom: zoom)
        return CGSize(width: result.x, height: result.y)
    }

    // MARK: - Result

    private func render() -> Data? {
        let size = CoverCrop.windowSize(width: windowWidth)
        let rect = CoverCrop.drawRect(imageWidth: imageWidth, imageHeight: imageHeight,
                                      windowWidth: size.width, windowHeight: size.height,
                                      zoom: zoom, offset: (Double(offset.width), Double(offset.height)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: CoverCrop.outputWidth, height: CoverCrop.outputHeight), format: format)
        let image = renderer.image { _ in
            UIColor.black.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: CoverCrop.outputWidth, height: CoverCrop.outputHeight))
            original.draw(in: CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height))
        }
        return image.jpegData(compressionQuality: 0.85)
    }

    // MARK: - Preparing the picture

    /// Opens the picture, straightens its rotation and shrinks very large photos (the cover is
    /// only 720 px wide), so memory stays small.
    static func prepare(_ data: Data) -> UIImage? {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let longest = max(image.size.width, image.size.height) * image.scale
        let factor = min(1, 2048 / longest)
        let target = CGSize(width: (image.size.width * image.scale * factor).rounded(), height: (image.size.height * image.scale * factor).rounded())
        guard target.width >= 1, target.height >= 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
