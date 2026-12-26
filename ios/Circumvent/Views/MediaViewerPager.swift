import AVKit
import SwiftUI
import UIKit

/// What a swipe down on the page does.
enum ViewerSwipe {
    case moved(CGSize)
    case ended(translation: CGSize, velocity: CGSize)
    case cancelled
}

/// The photos and videos of the full-screen viewer side by side. Built on UIKit, where a zoomed
/// photo hands a swipe to the pager once it reaches its edge.
struct MediaViewerPager: UIViewControllerRepresentable {
    let items: [MediaViewerItem]
    /// The page on screen. Swiping changes it.
    @Binding var currentId: String
    let onSwipe: (ViewerSwipe) -> Void

    func makeUIViewController(context: Context) -> MediaPagerController {
        MediaPagerController(items: items, startId: currentId)
    }

    func updateUIViewController(_ controller: MediaPagerController, context: Context) {
        controller.onSwipe = onSwipe
        controller.onShown = { currentId = $0 }
        controller.show(items)
    }

    static func dismantleUIViewController(_ controller: MediaPagerController, coordinator: ()) {
        controller.close()
    }
}

final class MediaPagerController: UIPageViewController, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    var onSwipe: ((ViewerSwipe) -> Void)?
    var onShown: ((String) -> Void)?

    private(set) var currentId: String
    private var items: [MediaViewerItem]
    /// The page on screen and the ones beside it, which load ahead.
    private(set) var pages: [String: MediaPageController] = [:]
    /// Where videos were left, for coming back to them.
    private var playback: [String: VideoPlayback]
    private var isTurning = false
    /// New items came while a page was being turned.
    private var needsNeighbors = false

    init(items: [MediaViewerItem], startId: String) {
        self.items = items
        currentId = startId
        // Only the video that was tapped starts by itself.
        playback = [startId: VideoPlayback(isPlaying: true)]
        super.init(
            transitionStyle: .scroll,
            navigationOrientation: .horizontal,
            options: [.interPageSpacing: 16]
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        dataSource = self
        delegate = self
        guard let page = page(for: currentId) else { return }
        setViewControllers([page], direction: .forward, animated: false)
        page.setCurrent(true)
        loadNeighbors()
    }

    func show(_ newItems: [MediaViewerItem]) {
        guard newItems != items else { return }
        items = newItems
        if isTurning { needsNeighbors = true } else { refreshNeighbors() }
    }

    /// The viewer is gone; stops the sound.
    func close() {
        for page in pages.values { page.setCurrent(false) }
    }

    private var currentIndex: Int? { items.firstIndex { $0.id == currentId } }

    private func page(for id: String) -> MediaPageController? {
        if let page = pages[id] { return page }
        guard let item = items.first(where: { $0.id == id }) else { return nil }
        let page: MediaPageController
        switch item.target {
        case .image(let path, let previewPath):
            page = PhotoPageController(id: id, path: path, previewPath: previewPath)
        case .video(let path, let previewPath):
            page = VideoPageController(
                id: id, path: path, previewPath: previewPath, playback: playback[id] ?? VideoPlayback()
            ) { [weak self] in self?.playback[id] = $0 }
        }
        page.onSwipe = { [weak self] in self?.onSwipe?($0) }
        pages[id] = page
        return page
    }

    /// Keeps only the current page and those beside it.
    private func loadNeighbors() {
        guard let index = currentIndex else { return }
        let near = items[max(index - 1, 0)...min(index + 1, items.count - 1)].map(\.id)
        for id in pages.keys where !near.contains(id) { pages[id] = nil }
        for id in near { page(for: id)?.loadViewIfNeeded() }
    }

    /// The page controller remembers the pages beside the current one until its data source is set again.
    private func refreshNeighbors() {
        needsNeighbors = false
        loadNeighbors()
        dataSource = nil
        dataSource = self
    }

    private func neighbor(of controller: UIViewController, offset: Int) -> UIViewController? {
        guard let id = (controller as? MediaPageController)?.id,
              let index = items.firstIndex(where: { $0.id == id }),
              items.indices.contains(index + offset) else { return nil }
        return page(for: items[index + offset].id)
    }

    func pageViewController(
        _ pager: UIPageViewController, viewControllerBefore controller: UIViewController
    ) -> UIViewController? {
        neighbor(of: controller, offset: -1)
    }

    func pageViewController(
        _ pager: UIPageViewController, viewControllerAfter controller: UIViewController
    ) -> UIViewController? {
        neighbor(of: controller, offset: 1)
    }

    func pageViewController(_ pager: UIPageViewController, willTransitionTo pending: [UIViewController]) {
        isTurning = true
    }

    func pageViewController(
        _ pager: UIPageViewController,
        didFinishAnimating finished: Bool,
        previousViewControllers: [UIViewController],
        transitionCompleted completed: Bool
    ) {
        isTurning = false
        if let shown = viewControllers?.first as? MediaPageController, shown.id != currentId {
            for page in pages.values where page !== shown { page.setCurrent(false) }
            currentId = shown.id
            pages[shown.id] = shown
            shown.setCurrent(true)
            loadNeighbors()
            onShown?(shown.id)
        }
        if needsNeighbors { refreshNeighbors() }
    }
}

/// One photo or video, with the swipe down that closes the viewer.
class MediaPageController: UIViewController, UIGestureRecognizerDelegate {
    let id: String
    var onSwipe: ((ViewerSwipe) -> Void)?
    fileprivate let swipe = UIPanGestureRecognizer()

    init(id: String) {
        self.id = id
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        // Clear, so the viewer's own black background is what fades during a swipe.
        view.backgroundColor = .clear
        swipe.addTarget(self, action: #selector(swiped))
        swipe.maximumNumberOfTouches = 1
        swipe.delegate = self
        view.addGestureRecognizer(swipe)
    }

    /// Whether this is the page on screen.
    func setCurrent(_ isCurrent: Bool) {}

    /// Zoomed in, a drag moves the photo instead.
    var zoom: CGFloat { 1 }

    @objc private func swiped(_ pan: UIPanGestureRecognizer) {
        // Measured in the window because this view moves with the finger.
        let translation = pan.translation(in: view.window)
        let velocity = pan.velocity(in: view.window)
        let moved = CGSize(width: translation.x, height: translation.y)
        switch pan.state {
        case .began, .changed:
            onSwipe?(.moved(moved))
        case .ended:
            onSwipe?(.ended(translation: moved, velocity: CGSize(width: velocity.x, height: velocity.y)))
        case .cancelled, .failed:
            onSwipe?(.cancelled)
        default:
            break
        }
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { true }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard recognizer === swipe else { return true }
        var direction = swipe.translation(in: view.window)
        if direction == .zero { direction = swipe.velocity(in: view.window) }
        return PhotoSwipeDismiss.shouldBegin(
            translation: CGSize(width: direction.x, height: direction.y),
            scale: zoom
        )
    }

    func gestureRecognizer(
        _ recognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { false }

    /// Turning the page waits until it is clear that this isn't a swipe down.
    func gestureRecognizer(
        _ recognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        isPager(other)
    }

    fileprivate func isPager(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let scrollView = recognizer.view as? UIScrollView else { return false }
        return scrollView !== view && view.isDescendant(of: scrollView)
    }
}

/// A photo or GIF: pinch or double-tap to zoom.
final class PhotoPageController: MediaPageController {
    private let path: String
    private let previewPath: String?
    private let zoomView = PhotoZoomView()
    private let status = PageStatusView()
    private var isFull = false
    private var loading: Task<Void, Never>?

    init(id: String, path: String, previewPath: String?) {
        self.path = path
        self.previewPath = previewPath
        super.init(id: id)
    }

    deinit { loading?.cancel() }

    override var zoom: CGFloat { zoomView.zoomScale }

    override func viewDidLoad() {
        super.viewDidLoad()
        zoomView.fill(view)
        status.fill(view)
        load()
    }

    override func setCurrent(_ isCurrent: Bool) {
        if isCurrent {
            // Again, in case loading it ahead failed.
            if isViewLoaded { load() }
        } else {
            zoomView.setZoomScale(1, animated: false)
        }
    }

    private func load() {
        guard !isFull, loading == nil else { return }
        let cache = MediaImageCache.shared
        if zoomView.image == nil {
            zoomView.image = cache.cachedImage(for: path) ?? previewPath.flatMap(cache.cachedImage)
        }
        status.show(zoomView.image == nil ? .loading : .none)
        let path = path
        let previewPath = previewPath
        loading = Task { [weak self] in
            if self?.zoomView.image == nil, let previewPath, let preview = await cache.image(for: previewPath) {
                self?.showPreview(preview)
            }
            var gif: Data?
            var full: UIImage?
            if MediaPaths.isGif(path) {
                gif = await cache.gif(for: path)
                full = gif.flatMap(UIImage.init)
            } else if let image = await cache.image(for: path) {
                // Decoded here, so that swiping to it doesn't stutter.
                full = await image.byPreparingForDisplay() ?? image
            }
            self?.finish(full, gif: full == nil ? nil : gif)
        }
    }

    private func showPreview(_ image: UIImage) {
        zoomView.image = image
        status.show(.none)
    }

    private func finish(_ image: UIImage?, gif: Data?) {
        loading = nil
        if let image {
            isFull = true
            zoomView.image = image
            if let gif { zoomView.play(gif) }
        }
        status.show(zoomView.image == nil ? .failed("Couldn't load photo") : .none)
    }
}

/// Fits a photo to the screen and zooms it. At its edge, the pager around it takes over.
final class PhotoZoomView: UIScrollView, UIScrollViewDelegate {
    static let maximumZoom: CGFloat = 5
    static let doubleTapZoom: CGFloat = 2.5

    private let imageView = UIImageView()
    private var gifView: GifPlayerView?
    private var laidOutSize: CGSize = .zero

    var image: UIImage? {
        get { imageView.image }
        set {
            let oldSize = imageView.image?.size
            imageView.image = newValue
            maximumZoomScale = newValue == nil ? 1 : Self.maximumZoom
            // The full photo replacing its thumbnail keeps the zoom.
            if !Self.isSameShape(oldSize, newValue?.size) {
                laidOutSize = .zero
                setNeedsLayout()
            }
        }
    }

    init() {
        super.init(frame: .zero)
        backgroundColor = .clear
        delegate = self
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        decelerationRate = .fast
        maximumZoomScale = 1
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = "Photo"
        imageView.accessibilityTraits = .image
        addSubview(imageView)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func play(_ gif: Data) {
        let player = gifView ?? GifPlayerView()
        gifView = player
        player.fill(imageView)
        player.setData(gif)
    }

    static func isSameShape(_ a: CGSize?, _ b: CGSize?) -> Bool {
        guard let a, let b, a.height > 0, b.height > 0 else { return false }
        return abs((a.width / a.height) / (b.width / b.height) - 1) < 0.02
    }

    static func fittedSize(_ photo: CGSize, in screen: CGSize) -> CGSize {
        guard photo.width > 0, photo.height > 0 else { return .zero }
        let scale = min(screen.width / photo.width, screen.height / photo.height)
        return CGSize(width: photo.width * scale, height: photo.height * scale)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != laidOutSize, let image {
            laidOutSize = bounds.size
            zoomScale = 1
            imageView.frame = CGRect(origin: .zero, size: Self.fittedSize(image.size, in: bounds.size))
            contentSize = imageView.frame.size
            contentOffset = .zero
        }
        // In the middle while smaller than the screen.
        let size = imageView.frame.size
        let center = CGPoint(x: max(size.width, bounds.width) / 2, y: max(size.height, bounds.height) / 2)
        if imageView.center != center { imageView.center = center }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { setNeedsLayout() }

    @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
        guard image != nil else { return }
        if zoomScale > 1 {
            setZoomScale(1, animated: true)
        } else {
            let point = tap.location(in: imageView)
            let size = CGSize(width: bounds.width / Self.doubleTapZoom, height: bounds.height / Self.doubleTapZoom)
            zoom(
                to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height),
                animated: true
            )
        }
    }
}

/// Where a video was left.
struct VideoPlayback: Equatable {
    var time: CMTime = .zero
    /// It was playing, so it goes on when it is back on screen.
    var isPlaying = false
}

/// A video in the system player. It loads when it comes on screen and pauses when it leaves.
final class VideoPageController: MediaPageController {
    private let path: String
    private let previewPath: String?
    private var playback: VideoPlayback
    private let onLeft: (VideoPlayback) -> Void

    private let poster = UIImageView()
    private let playerController = AVPlayerViewController()
    private let status = PageStatusView()
    /// Shown until the video is started, instead of the player's controls. Not a `UIButton`, which
    /// would keep a swipe that starts on it from turning the page.
    private(set) lazy var playButton = UIImageView(image: UIImage(
        systemName: "play.circle.fill",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 64)
            .applying(UIImage.SymbolConfiguration(paletteColors: [.white, UIColor(white: 0.25, alpha: 0.8)]))
    ))
    /// Takes drags on the player's own controls, which would turn the page otherwise.
    private let controlDrag = UIPanGestureRecognizer()
    private var isCurrent = false
    private var loading: Task<Void, Never>?
    private var posterLoading: Task<Void, Never>?
    private var readiness: NSKeyValueObservation?

    init(
        id: String, path: String, previewPath: String?, playback: VideoPlayback,
        onLeft: @escaping (VideoPlayback) -> Void
    ) {
        self.path = path
        self.previewPath = previewPath
        self.playback = playback
        self.onLeft = onLeft
        super.init(id: id)
    }

    deinit {
        loading?.cancel()
        posterLoading?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        poster.contentMode = .scaleAspectFit
        poster.fill(view)
        playerController.showsPlaybackControls = false
        playerController.allowsPictureInPicturePlayback = false
        addChild(playerController)
        playerController.view.backgroundColor = .clear
        playerController.view.fill(view)
        playerController.didMove(toParent: self)
        status.fill(view)

        playButton.isHidden = playback.isPlaying
        playButton.isUserInteractionEnabled = true
        playButton.isAccessibilityElement = true
        playButton.accessibilityLabel = "Play video"
        playButton.accessibilityTraits = .button
        playButton.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(playTapped)))
        playButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(playButton)
        NSLayoutConstraint.activate([
            playButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            playButton.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])

        controlDrag.delegate = self
        controlDrag.cancelsTouchesInView = false
        controlDrag.delaysTouchesEnded = false
        view.addGestureRecognizer(controlDrag)

        readiness = playerController.observe(\.isReadyForDisplay) { [weak self] controller, _ in
            let isReady = controller.isReadyForDisplay
            DispatchQueue.main.async { self?.poster.isHidden = isReady }
        }
        loadPoster()
        if isCurrent { loadVideo() }
    }

    override func setCurrent(_ isCurrent: Bool) {
        guard isCurrent != self.isCurrent else { return }
        self.isCurrent = isCurrent
        if isCurrent {
            if isViewLoaded { loadVideo() }
        } else {
            leave()
        }
    }

    @objc func playTapped() {
        playback.isPlaying = true
        loadVideo()
    }

    private func leave() {
        // Closed while loading: don't start sound with nothing on screen.
        if loading != nil {
            loading?.cancel()
            loading = nil
            status.show(.none)
        }
        guard let player = playerController.player else { return }
        let time = player.currentTime()
        let duration = player.currentItem?.duration ?? .indefinite
        let hasEnded = duration.isNumeric && time >= duration
        playback = VideoPlayback(time: hasEnded ? .zero : time, isPlaying: player.rate > 0 && !hasEnded)
        player.pause()
        if hasEnded { player.seek(to: .zero) }
        onLeft(playback)
    }

    private func loadPoster() {
        guard let previewPath else { return }
        poster.image = MediaImageCache.shared.cachedImage(for: previewPath)
        guard poster.image == nil else { return }
        posterLoading = Task { [weak self] in
            let image = await MediaImageCache.shared.image(for: previewPath)
            self?.poster.image = image
        }
    }

    private func loadVideo() {
        if let player = playerController.player, player.currentItem?.status != .failed {
            playIfWanted(player)
            return
        }
        // While the Play button shows, the video loads behind it.
        playButton.isHidden = playback.isPlaying
        status.show(playback.isPlaying ? .loading : .none)
        guard loading == nil else { return }
        let path = path
        loading = Task { [weak self] in
            let url = try? await MediaRepository().downloadURL(path: path)
            guard !Task.isCancelled else { return }
            self?.start(url)
        }
    }

    func start(_ url: URL?) {
        loading = nil
        guard let url else {
            playButton.isHidden = true
            status.show(.failed("Couldn't load video"))
            return
        }
        status.show(.none)
        playButton.isHidden = playback.isPlaying
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        let player = AVPlayer(url: url)
        if playback.time > .zero { player.seek(to: playback.time) }
        playerController.player = player
        playIfWanted(player)
    }

    private func playIfWanted(_ player: AVPlayer) {
        guard playback.isPlaying else { return }
        playButton.isHidden = true
        playerController.showsPlaybackControls = true
        player.play()
    }

    override func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let isOnControls = isOnPlayerControls(touch)
        return recognizer === controlDrag ? isOnControls : !isOnControls
    }

    private func isOnPlayerControls(_ touch: UITouch) -> Bool {
        guard playerController.showsPlaybackControls else { return false }
        if PhotoSwipeDismiss.isOnTimeline(
            y: touch.location(in: view).y,
            playerHeight: view.bounds.height,
            bottomInset: view.safeAreaInsets.bottom
        ) { return true }
        // Volume and other player controls keep their own drags. A control that covers
        // most of the screen is only a tap catcher, so it doesn't count.
        var touched = touch.view
        while let current = touched, current !== view {
            if current is UIControl, current.bounds.height < view.bounds.height / 2 { return true }
            touched = current.superview
        }
        return false
    }

    /// The player's own recognizers must not block the swipe, but a pinch and a swipe don't mix.
    override func gestureRecognizer(
        _ recognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        !isPager(other) && (recognizer === controlDrag || !(other is UIPinchGestureRecognizer))
    }
}

/// The spinner or error in the middle of a page.
private final class PageStatusView: UIView {
    enum Status {
        case none, loading, failed(String)
    }

    private let spinner = UIActivityIndicatorView(style: .medium)
    private let label = UILabel()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        spinner.color = .white
        label.textColor = .white
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.textAlignment = .center
        label.numberOfLines = 0
        for view in [spinner, label] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([
                view.centerXAnchor.constraint(equalTo: centerXAnchor),
                view.centerYAnchor.constraint(equalTo: centerYAnchor),
                view.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -32)
            ])
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ status: Status) {
        switch status {
        case .none:
            spinner.stopAnimating()
            label.text = nil
        case .loading:
            spinner.startAnimating()
            label.text = nil
        case .failed(let text):
            spinner.stopAnimating()
            label.text = text
        }
    }
}

private extension UIView {
    /// Adds this view over all of `parent`.
    func fill(_ parent: UIView) {
        frame = parent.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        parent.addSubview(self)
    }
}
