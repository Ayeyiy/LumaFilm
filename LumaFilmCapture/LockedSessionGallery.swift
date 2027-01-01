import Photos
import SwiftUI
import UIKit

/// Thumbnail of one developed shot from this locked capture session.
///
/// Reads the film render from the Photos asset saved a moment ago (the same
/// asset the app's roll shows); network access stays off so whatever is stored
/// locally is what gets drawn.
struct LockedShotThumbnail: View {
    let item: CameraModel.RollItem
    let maxPixel: CGFloat

    @State private var loaded: UIImage?
    @State private var loadedKey: String = ""

    private var key: String { item.assetIdentifier ?? item.id.uuidString }

    var body: some View {
        Group {
            if let image = (loadedKey == key ? loaded : nil) ?? item.reviewImage ?? item.thumbnail {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.clear
            }
        }
        .task(id: key) {
            let requestKey = key
            var image: UIImage?
            if let assetID = item.assetIdentifier {
                image = await RollArchive.requestImage(
                    assetID: assetID,
                    targetSize: CGSize(width: maxPixel, height: maxPixel),
                    contentMode: .aspectFill
                )
            }
            guard !Task.isCancelled else { return }
            loaded = image
            loadedKey = requestKey
        }
    }
}

/// Full-screen view of one shot in the session gallery: loads the full-size
/// film render from Photos (never the network) and shows it in the pinch /
/// double-tap zoomable scroll view.
struct LockedShotImage: View {
    let item: CameraModel.RollItem

    @State private var loaded: UIImage?
    @State private var loadedKey: String = ""
    @State private var didFail = false

    private var key: String { item.assetIdentifier ?? item.id.uuidString }

    var body: some View {
        ZStack {
            Color.black
            if let image = (loadedKey == key ? loaded : nil) ?? item.reviewImage ?? item.thumbnail {
                LockedZoomImageView(image: image)
            } else if didFail {
                VStack(spacing: 8) {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                    Text(L("无法读取这张照片", "Couldn't load this photo"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            } else {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(.white)
            }
        }
        .task(id: key) {
            let requestKey = key
            loaded = nil
            didFail = false
            var image: UIImage?
            if let assetID = item.assetIdentifier {
                image = await RollArchive.requestFullImage(assetID: assetID)
            } else {
                image = item.reviewImage ?? item.thumbnail
            }
            guard !Task.isCancelled else { return }
            loaded = image
            loadedKey = requestKey
            didFail = (image == nil)
        }
    }
}

/// Review of the photos taken in this locked capture session — the same thing
/// the system Camera shows on the lock screen: only the shots captured before
/// unlocking can be browsed here. iOS only lets a capture extension read the
/// Photos assets it wrote in the current session; the full library and the
/// app's capture roll need unlocking (top-right button → `openApplication`).
struct LockedSessionGallery: View {
    let items: [CameraModel.RollItem]
    @Binding var index: Int
    let onClose: () -> Void
    let onOpenApp: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            TabView(selection: $index) {
                ForEach(Array(items.indices), id: \.self) { offset in
                    LockedShotImage(item: items[offset])
                        .tag(offset)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(.black.opacity(0.55)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(L("关闭", "Close")))

                    Spacer()

                    if items.count > 1 {
                        Text("\(min(index + 1, items.count)) / \(items.count)")
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(Capsule().fill(.black.opacity(0.55)))
                    }

                    Spacer()

                    Button(action: onOpenApp) {
                        HStack(spacing: 5) {
                            Image(systemName: "lock.open")
                                .font(.system(size: 11, weight: .semibold))
                            Text("LumaFilm")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(Capsule().fill(.black.opacity(0.55)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(L("解锁打开 LumaFilm 查看全部照片", "Unlock LumaFilm to see all photos")))
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)

                Spacer()

                Text(L("本次拍摄 · 完整相册与拍摄记录需解锁后查看",
                       "This session only — unlock for the full library and captures"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
            }
        }
    }
}

// MARK: - Pinch / double-tap zoomable image

/// Adapted from the app's roll viewer: fit the whole image first, pinch up to
/// `max(fit * 6, 1)` (1:1 pixels for big renders), double-tap toggles 2.5×.
struct LockedZoomImageView: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> LockedZoomScrollView {
        let view = LockedZoomScrollView()
        view.setImage(image)
        return view
    }

    func updateUIView(_ view: LockedZoomScrollView, context: Context) {
        view.setImage(image)
    }
}

final class LockedZoomScrollView: UIScrollView, UIScrollViewDelegate {
    private let imageView = UIImageView()
    /// Untransformed pixel size of the current image (UIScrollView changes
    /// `imageView.frame` while zooming, so the frame can't be used for fit).
    private var imageSize: CGSize = .zero
    private var hasFitted = false
    private var fittedBoundsSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        bouncesZoom = true
        decelerationRate = .fast
        backgroundColor = .clear
        contentInsetAdjustmentBehavior = .never
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        addSubview(imageView)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        imageView.addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setImage(_ image: UIImage) {
        guard imageView.image !== image else { return }
        imageView.image = image
        let size = image.size.width > 0 && image.size.height > 0 ? image.size : CGSize(width: 1, height: 1)
        imageSize = size
        imageView.transform = .identity
        imageView.frame = CGRect(origin: .zero, size: size)
        contentSize = size
        zoomScale = 1
        hasFitted = false
        fittedBoundsSize = .zero
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard imageView.image != nil, bounds.width > 0, bounds.height > 0,
              imageSize.width > 0, imageSize.height > 0 else { return }
        let fit = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        minimumZoomScale = fit
        maximumZoomScale = max(fit * 6, 1.0)
        if !hasFitted || fittedBoundsSize != bounds.size {
            // First layout for this image (or the view was resized): start at
            // the fit scale so the whole frame is visible, never at 1:1 pixels.
            hasFitted = true
            fittedBoundsSize = bounds.size
            if abs(zoomScale - fit) > 0.0001 { zoomScale = fit }
        } else if zoomScale < fit - 0.001 {
            zoomScale = fit
        }
        centerContent()
    }

    private func centerContent() {
        let scaledW = imageSize.width * zoomScale
        let scaledH = imageSize.height * zoomScale
        let dx = max((bounds.width - scaledW) / 2, 0)
        let dy = max((bounds.height - scaledH) / 2, 0)
        let inset = UIEdgeInsets(top: dy, left: dx, bottom: dy, right: dx)
        if contentInset != inset { contentInset = inset }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerContent()
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale + 0.01 {
            setZoomScale(minimumZoomScale, animated: true)
        } else {
            let target = min(maximumZoomScale, minimumZoomScale * 2.5)
            let point = gesture.location(in: imageView)
            let size = CGSize(width: bounds.width / target, height: bounds.height / target)
            zoom(to: CGRect(
                x: point.x - size.width / 2,
                y: point.y - size.height / 2,
                width: size.width,
                height: size.height
            ), animated: true)
        }
    }
}
