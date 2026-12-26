import SwiftUI
import UIKit

/// Sizes in the grid of pinned chats, from how wide a column is.
struct PinnedTileMetrics: Equatable {
    static let labelSpacing: CGFloat = 6
    static let padding: CGFloat = 8

    let avatarSize: CGFloat
    let textStyle: UIFont.TextStyle

    init(columnWidth: CGFloat) {
        // The same as on Android.
        avatarSize = min(columnWidth * 0.72, 96).rounded()
        textStyle = avatarSize >= 80 ? .subheadline : avatarSize >= 58 ? .caption1 : .caption2
    }

    /// Larger text would leave only a few letters of each name.
    static let largestText = DynamicTypeSize.xxxLarge

    func font(_ typeSize: DynamicTypeSize) -> UIFont {
        let category = UIContentSizeCategory(min(typeSize, Self.largestText))
        return .preferredFont(
            forTextStyle: textStyle, compatibleWith: UITraitCollection(preferredContentSizeCategory: category)
        )
    }

    /// With room for two lines of the name, so all tiles are the same.
    func tileHeight(_ typeSize: DynamicTypeSize) -> CGFloat {
        (Self.padding * 2 + avatarSize + Self.labelSpacing + font(typeSize).lineHeight * 2).rounded(.up) + 2
    }

    static func gridHeight(width: CGFloat, count: Int, columns: Int, typeSize: DynamicTypeSize) -> CGFloat {
        let rows = (count + columns - 1) / columns
        return CGFloat(rows) * PinnedTileMetrics(columnWidth: width / CGFloat(columns)).tileHeight(typeSize)
    }
}

/// The pinned chats above the chat list, as one row of it. Holding a tile opens its menu, and
/// holding and moving it changes the order. UIKit's collection view, because it can do both inside
/// a list, which SwiftUI's own menu and drag can't do for one part of a row.
struct PinnedChatsGrid: UIViewRepresentable {
    @Environment(AppSession.self) private var appSession

    let chatIds: [String]
    let columns: Int
    /// The chat open beside the list on iPad.
    var openChatId: String?
    let onOpen: (String) -> Void
    /// Takes the chats in the grid in their new order.
    let onReorder: ([String]) -> Void
    let menu: (String) -> [UIMenuElement]

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UICollectionView {
        context.coordinator.makeCollectionView(appSession: appSession, typeSize: context.environment.dynamicTypeSize)
    }

    func updateUIView(_ view: UICollectionView, context: Context) {
        context.coordinator.update(self, typeSize: context.environment.dynamicTypeSize)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UICollectionView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        return CGSize(width: width, height: PinnedTileMetrics.gridHeight(
            width: width, count: chatIds.count, columns: columns, typeSize: context.environment.dynamicTypeSize
        ))
    }

    static func dismantleUIView(_ view: UICollectionView, coordinator: Coordinator) {
        coordinator.stopEdgeScrolling()
    }

    @MainActor
    final class Coordinator: NSObject {
        private var grid: PinnedChatsGrid
        private var typeSize = DynamicTypeSize.large
        private weak var collectionView: UICollectionView?
        private var dataSource: UICollectionViewDiffableDataSource<Int, String>?
        private weak var dragSession: UIDragSession?
        private var edgeScrolling: CADisplayLink?

        init(_ grid: PinnedChatsGrid) {
            self.grid = grid
        }

        func makeCollectionView(appSession: AppSession, typeSize: DynamicTypeSize) -> UICollectionView {
            self.typeSize = typeSize
            let view = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
            view.backgroundColor = .clear
            // The chat list scrolls, with the grid in it.
            view.isScrollEnabled = false
            view.contentInsetAdjustmentBehavior = .never
            view.selfSizingInvalidation = .disabled
            view.clipsToBounds = false
            view.delegate = self
            view.dragDelegate = self
            view.dropDelegate = self
            view.dragInteractionEnabled = true
            view.accessibilityIdentifier = "pinnedChats"
            let registration = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
                guard let self else { return }
                cell.contentConfiguration = UIHostingConfiguration {
                    PinnedChatTile(
                        chatId: id,
                        isOpen: id == self.grid.openChatId,
                        onOpen: { [weak self] in self?.grid.onOpen(id) },
                        onMove: { [weak self] in self?.move(id, by: $0) }
                    )
                    .environment(appSession)
                }
                .margins(.all, 0)
                cell.backgroundConfiguration = .clear()
            }
            dataSource = UICollectionViewDiffableDataSource(collectionView: view) { view, indexPath, id in
                view.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: id)
            }
            collectionView = view
            show(grid.chatIds, animated: false)
            return view
        }

        private func makeLayout() -> UICollectionViewLayout {
            UICollectionViewCompositionalLayout { [weak self] _, environment in
                let columns = self?.grid.columns ?? PinnedChats.defaultColumns
                let width = environment.container.effectiveContentSize.width / CGFloat(columns)
                let height = PinnedTileMetrics(columnWidth: width).tileHeight(self?.typeSize ?? .large)
                let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1 / CGFloat(columns)), heightDimension: .fractionalHeight(1)
                ))
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: NSCollectionLayoutSize(
                        widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)
                    ),
                    repeatingSubitem: item, count: columns
                )
                return NSCollectionLayoutSection(group: group)
            }
        }

        func update(_ new: PinnedChatsGrid, typeSize: DynamicTypeSize) {
            let old = grid
            grid = new
            if old.columns != new.columns || self.typeSize != typeSize {
                self.typeSize = typeSize
                collectionView?.collectionViewLayout.invalidateLayout()
            }
            show(new.chatIds, animated: collectionView?.window != nil)
            if old.openChatId != new.openChatId, let dataSource {
                var snapshot = dataSource.snapshot()
                let changed = [old.openChatId, new.openChatId].compactMap { $0 }
                snapshot.reconfigureItems(snapshot.itemIdentifiers.filter(changed.contains))
                dataSource.apply(snapshot, animatingDifferences: false)
            }
        }

        private var shownIds: [String] { dataSource?.snapshot().itemIdentifiers ?? [] }

        private func show(_ ids: [String], animated: Bool) {
            guard let dataSource, ids != shownIds || dataSource.snapshot().numberOfSections == 0 else { return }
            var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
            snapshot.appendSections([0])
            snapshot.appendItems(ids)
            dataSource.apply(snapshot, animatingDifferences: animated)
        }

        /// For VoiceOver, in place of dragging.
        private func move(_ id: String, by distance: Int) {
            let ids = shownIds
            guard let from = ids.firstIndex(of: id), ids.indices.contains(from + distance) else { return }
            reorder(ids.moved(from: from, to: from + distance))
        }

        private func reorder(_ ids: [String]) {
            show(ids, animated: true)
            grid.onReorder(ids)
        }

        // MARK: Scrolling the chat list while a tile is held near its top or bottom

        private func startEdgeScrolling() {
            stopEdgeScrolling()
            let link = CADisplayLink(target: self, selector: #selector(scrollAtEdge))
            link.add(to: .main, forMode: .common)
            edgeScrolling = link
        }

        func stopEdgeScrolling() {
            edgeScrolling?.invalidate()
            edgeScrolling = nil
        }

        @objc private func scrollAtEdge() {
            guard let collectionView, let dragSession else { return stopEdgeScrolling() }
            guard let list = collectionView.enclosingScrollView else { return }
            let visible = list.bounds.inset(by: list.adjustedContentInset)
            let step = PinnedEdgeScroll.step(
                finger: dragSession.location(in: list).y,
                visible: visible.minY...max(visible.minY, visible.maxY),
                grid: {
                    let frame = collectionView.convert(collectionView.bounds, to: list)
                    return frame.minY...max(frame.minY, frame.maxY)
                }()
            )
            if step != 0 { list.contentOffset.y += step }
        }
    }
}

/// How far the chat list scrolls in one frame while a pinned chat is held near its edge.
enum PinnedEdgeScroll {
    static let zone: CGFloat = 60
    static let maxStep: CGFloat = 10

    /// Never past the grid: there is nowhere to put the tile outside it.
    static func step(finger: CGFloat, visible: ClosedRange<CGFloat>, grid: ClosedRange<CGFloat>) -> CGFloat {
        let above = visible.lowerBound + zone - finger
        let below = finger - (visible.upperBound - zone)
        if above > 0 {
            let hidden = max(0, visible.lowerBound - grid.lowerBound)
            return -min(above / zone * maxStep, maxStep, hidden)
        }
        if below > 0 {
            let hidden = max(0, grid.upperBound - visible.upperBound)
            return min(below / zone * maxStep, maxStep, hidden)
        }
        return 0
    }
}

extension PinnedChatsGrid.Coordinator: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        if let id = dataSource?.itemIdentifier(for: indexPath) { grid.onOpen(id) }
    }

    func collectionView(
        _ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let id = dataSource?.itemIdentifier(for: indexPath) else { return nil }
        return UIContextMenuConfiguration(identifier: id as NSString, previewProvider: nil) { [weak self] _ in
            UIMenu(children: self?.grid.menu(id) ?? [])
        }
    }

    func collectionView(
        _ collectionView: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration,
        highlightPreviewForItemAt indexPath: IndexPath
    ) -> UITargetedPreview? {
        preview(at: indexPath)
    }

    func collectionView(
        _ collectionView: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration,
        dismissalPreviewForItemAt indexPath: IndexPath
    ) -> UITargetedPreview? {
        preview(at: indexPath)
    }

    private func preview(at indexPath: IndexPath) -> UITargetedPreview? {
        guard let cell = collectionView?.cellForItem(at: indexPath), cell.window != nil else { return nil }
        return UITargetedPreview(view: cell, parameters: Self.previewParameters)
    }

    /// Only the tile itself, without a box around it.
    private static var previewParameters: UIDragPreviewParameters {
        let parameters = UIDragPreviewParameters()
        parameters.backgroundColor = .clear
        parameters.shadowPath = UIBezierPath()
        return parameters
    }
}

extension PinnedChatsGrid.Coordinator: UICollectionViewDragDelegate, UICollectionViewDropDelegate {
    func collectionView(
        _ collectionView: UICollectionView, itemsForBeginning session: UIDragSession, at indexPath: IndexPath
    ) -> [UIDragItem] {
        guard let id = dataSource?.itemIdentifier(for: indexPath) else { return [] }
        let item = UIDragItem(itemProvider: NSItemProvider())
        item.localObject = id
        return [item]
    }

    func collectionView(
        _ collectionView: UICollectionView, dragPreviewParametersForItemAt indexPath: IndexPath
    ) -> UIDragPreviewParameters? {
        Self.previewParameters
    }

    func collectionView(
        _ collectionView: UICollectionView, dropPreviewParametersForItemAt indexPath: IndexPath
    ) -> UIDragPreviewParameters? {
        Self.previewParameters
    }

    func collectionView(_ collectionView: UICollectionView, dragSessionIsRestrictedToDraggingApplication session: UIDragSession) -> Bool {
        true
    }

    func collectionView(_ collectionView: UICollectionView, dragSessionWillBegin session: UIDragSession) {
        dragSession = session
        startEdgeScrolling()
    }

    func collectionView(_ collectionView: UICollectionView, dragSessionDidEnd session: UIDragSession) {
        dragSession = nil
        stopEdgeScrolling()
    }

    func collectionView(_ collectionView: UICollectionView, canHandle session: UIDropSession) -> Bool {
        session.localDragSession != nil && session.localDragSession === dragSession
    }

    func collectionView(
        _ collectionView: UICollectionView, dropSessionDidUpdate session: UIDropSession,
        withDestinationIndexPath destinationIndexPath: IndexPath?
    ) -> UICollectionViewDropProposal {
        UICollectionViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath)
    }

    func collectionView(_ collectionView: UICollectionView, performDropWith coordinator: UICollectionViewDropCoordinator) {
        let ids = shownIds
        guard let item = coordinator.items.first, let id = item.dragItem.localObject as? String,
              let from = ids.firstIndex(of: id) else { return }
        // No destination: the empty space after the last tile.
        let to = min(coordinator.destinationIndexPath?.item ?? ids.count - 1, ids.count - 1)
        if from != to { reorder(ids.moved(from: from, to: to)) }
        coordinator.drop(item.dragItem, toItemAt: IndexPath(item: to, section: 0))
    }
}

private extension UIView {
    var enclosingScrollView: UIScrollView? {
        var view = superview
        while let current = view {
            if let scrollView = current as? UIScrollView { return scrollView }
            view = current.superview
        }
        return nil
    }
}

/// A pinned chat: its avatar with the name below.
struct PinnedChatTile: View {
    @Environment(AppSession.self) private var appSession
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let chatId: String
    /// Open beside the list on iPad.
    var isOpen = false
    var onOpen: () -> Void = {}
    /// How many places to move the tile, for VoiceOver.
    var onMove: (Int) -> Void = { _ in }

    var body: some View {
        GeometryReader { geometry in
            // Gone from the list: the grid is about to drop the tile.
            if let chat = appSession.chatList.first(where: { $0.id == chatId }) {
                tile(chat, metrics: PinnedTileMetrics(columnWidth: geometry.size.width))
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            }
        }
    }

    private func tile(_ chat: Chat, metrics: PinnedTileMetrics) -> some View {
        let isUnread = ReadReceiptLogic.isUnread(chat: chat, currentUid: appSession.auth.userId ?? "")
        let title = appSession.title(for: chat)
        return VStack(spacing: PinnedTileMetrics.labelSpacing) {
            ChatAvatarView(chat: chat, size: metrics.avatarSize)
                .overlay(alignment: .topTrailing) {
                    if isUnread {
                        Circle()
                            .fill(Color.accentColor)
                            .padding(2)
                            .background(Color.appBackground, in: Circle())
                            .frame(width: metrics.avatarSize * 0.27, height: metrics.avatarSize * 0.27)
                    }
                }
            Text(title)
                .font(Font(metrics.font(dynamicTypeSize)))
                .fontWeight(isUnread ? .bold : .regular)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .padding(.vertical, PinnedTileMetrics.padding)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            if isOpen {
                RoundedRectangle(cornerRadius: 16).fill(Color.accentColor.opacity(0.18))
            }
        }
        // The ring around overlapping group photos.
        .backgroundStyle(Color.appBackground)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(isUnread ? "Unread" : "")
        .accessibilityAddTraits(isOpen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onOpen() }
        .accessibilityAction(named: "Move earlier") { onMove(-1) }
        .accessibilityAction(named: "Move later") { onMove(1) }
    }
}

/// Settings: how many pinned chats go side by side above the chat list.
struct PinnedColumnsPicker: View {
    @Environment(AppSession.self) private var appSession
    @State private var showError = false

    var body: some View {
        Picker(selection: Binding(
            get: { appSession.pins.columns },
            set: { appSession.setPinnedColumns($0) { showError = true } }
        )) {
            ForEach(PinnedChats.columnChoices, id: \.self) { Text("\($0) across").tag($0) }
        } label: {
            Label("Pinned Chats", systemImage: "pin")
        }
        .accessibilityIdentifier("pinnedColumns")
        .alert("Couldn't change the layout. Please try again.", isPresented: $showError) {
            Button("OK", role: .cancel) {}
        }
    }
}
