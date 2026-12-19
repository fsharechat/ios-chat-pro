// App/ConversationListViewController.swift
import UIKit
import Combine
import IMKit
import IMStorage

final class ConversationListViewController: UIViewController {
    private let viewModel: ConversationListViewModel
    private var cancellables = Set<AnyCancellable>()
    /// 列表项身份只取会话主键，置顶 / 免打扰 / 新消息等内容变化走 reconfigure
    /// 原地刷新同一个 cell；若用整个 `ConversationRow` 做身份，任一字段变化都会
    /// 变成删除 + 插入，cell 被替换导致名称闪一下。
    private struct RowKey: Hashable {
        let conversationType: ConversationType
        let target: String
        let line: Int

        init(_ row: ConversationRow) {
            conversationType = row.conversationType
            target = row.target
            line = row.line
        }
    }

    private var dataSource: UITableViewDiffableDataSource<Int, RowKey>!
    private var rowsByKey: [RowKey: ConversationRow] = [:]

    private let tableView = UITableView()
    private lazy var skeletonView = ConversationSkeletonView()
    private lazy var emptyView: UIView = {
        let label = UILabel()
        label.text = "暂无会话"
        label.font = Ember.Typography.meta.font.withSize(14)
        label.textColor = Theme.textSecondary
        label.textAlignment = .center
        return label
    }()

    /// Set by `SceneDelegate` — pushes the chat screen for the tapped row.
    /// A placeholder until a later plan builds the real one.
    var onConversationSelected: ((ConversationRow) -> Void)?

    /// Set by `SceneDelegate` — the three "+" menu entries.
    var onStartChatTapped: (() -> Void)?
    var onAddFriendTapped: (() -> Void)?
    var onScanTapped: (() -> Void)?

    init(viewModel: ConversationListViewModel) {
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)
        title = "消息"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.backgroundPrimary
        layoutTableView()
        configureDataSource()
        bindViewModel()
    }

    /// 加号菜单由三个 tab 共用的固定顶栏触发（见 `AppHeaderBar`），所以宿主
    /// 视图和锚点都从外部传入，而不是取自己的导航栏。
    func showPlusMenu(in hostView: UIView, anchorRect: CGRect) {
        PlusMenuView.show(in: hostView, anchorRect: anchorRect, items: [
            .init(symbolName: "ellipsis.message", title: "发起聊天") { [weak self] in self?.onStartChatTapped?() },
            .init(symbolName: "person.badge.plus", title: "添加朋友") { [weak self] in self?.onAddFriendTapped?() },
            .init(symbolName: "qrcode.viewfinder", title: "扫一扫") { [weak self] in self?.onScanTapped?() },
        ])
    }

    private func layoutTableView() {
        tableView.register(ConversationListCell.self, forCellReuseIdentifier: ConversationListCell.reuseIdentifier)
        tableView.delegate = self
        tableView.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(rowLongPressed(_:))))
        tableView.backgroundColor = Theme.backgroundPrimary
        tableView.separatorStyle = .none
        tableView.showsVerticalScrollIndicator = false
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            // 顶到 safe area（已含固定顶栏让出的高度）而不是 view 顶端：
            // 列表内容不铺到顶栏底下，顶栏在 push/pop 转场中淡出时才不会
            // 把列表内容透出来。
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func configureDataSource() {
        dataSource = UITableViewDiffableDataSource<Int, RowKey>(tableView: tableView) { [weak self] tableView, indexPath, key in
            let cell = tableView.dequeueReusableCell(withIdentifier: ConversationListCell.reuseIdentifier, for: indexPath) as! ConversationListCell
            if let row = self?.rowsByKey[key] { cell.configure(with: row) }
            return cell
        }
    }

    private func bindViewModel() {
        viewModel.$rows
            .sink { [weak self] rows in
                guard let self else { return }
                let oldRows = self.rowsByKey
                var newRows: [RowKey: ConversationRow] = [:]
                var keys: [RowKey] = []
                for row in rows {
                    let key = RowKey(row)
                    // 防御：同一会话重复出现时只取第一条，diffable 不允许重复标识。
                    guard newRows[key] == nil else { continue }
                    newRows[key] = row
                    keys.append(key)
                }
                self.rowsByKey = newRows
                var snapshot = NSDiffableDataSourceSnapshot<Int, RowKey>()
                snapshot.appendSections([0])
                snapshot.appendItems(keys, toSection: 0)
                let changed = keys.filter { oldRows[$0] != nil && oldRows[$0] != newRows[$0] }
                if !changed.isEmpty { snapshot.reconfigureItems(changed) }
                // 微信风格：来新消息/顺序变化直接刷新，不带切换动画。
                self.dataSource.apply(snapshot, animatingDifferences: false)
            }
            .store(in: &cancellables)

        // 首次登录拉取期间列表为空：骨架屏铺满列表；拉取结束仍为空才显示「暂无会话」。
        Publishers.CombineLatest(viewModel.$rows.map(\.isEmpty), viewModel.$isInitialSyncing)
            .removeDuplicates { $0 == $1 }
            .sink { [weak self] isEmpty, isSyncing in
                guard let self else { return }
                if !isEmpty {
                    self.tableView.backgroundView = nil
                } else if isSyncing {
                    self.tableView.backgroundView = self.skeletonView
                } else {
                    self.tableView.backgroundView = self.emptyView
                }
            }
            .store(in: &cancellables)
    }
}

extension ConversationListViewController: TabSwipeAdapting {
    func setTabSwipeTouchSuspended(_ suspended: Bool) {
        tableView.setSelectionSuspendedForTabSwipe(suspended)
    }

    func resetStuckTouchState() {
        tableView.resetStuckTouchState()
    }
}

extension ConversationListViewController: UITableViewDelegate {
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let key = dataSource.itemIdentifier(for: indexPath), let row = rowsByKey[key] else { return }
        onConversationSelected?(row)
    }

}

private extension ConversationListViewController {
    @objc func rowLongPressed(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began,
              let indexPath = tableView.indexPathForRow(at: recognizer.location(in: tableView)),
              let key = dataSource.itemIdentifier(for: indexPath),
              let row = rowsByKey[key],
              let hostView = navigationController?.view else { return }
        let anchorRect = tableView.convert(tableView.rectForRow(at: indexPath), to: hostView)
        PlusMenuView.show(in: hostView, anchorRect: anchorRect, items: makeMenuItems(for: row))
    }

    func makeMenuItems(for row: ConversationRow) -> [PlusMenuView.Item] {
        let pinTitle = row.isTop ? "取消置顶" : "置顶"
        let pinSymbol = row.isTop ? "pin.slash" : "pin"
        return [
            .init(symbolName: pinSymbol, title: pinTitle) { [weak self] in
                do {
                    try self?.viewModel.setTop(!row.isTop, for: row)
                } catch {
                    self?.showStorageError(error)
                }
            },
            .init(symbolName: row.isMuted ? "bell" : "bell.slash",
                  title: row.isMuted ? "取消免打扰" : "消息免打扰") { [weak self] in
                do {
                    try self?.viewModel.setMuted(!row.isMuted, for: row)
                } catch {
                    self?.showStorageError(error)
                }
            },
            .init(symbolName: "trash", title: "清空会话", isDestructive: true) { [weak self] in
                self?.confirmDestructive(title: "清空会话") {
                    try self?.viewModel.clearConversation(row)
                }
            },
            .init(symbolName: "xmark.circle", title: "删除会话", isDestructive: true) { [weak self] in
                self?.confirmDestructive(title: "删除会话") {
                    try self?.viewModel.deleteConversation(row)
                }
            },
        ]
    }

    func confirmDestructive(title: String, action: @escaping () throws -> Void) {
        let alert = AppDialog(title: title, message: "此操作不可撤销。")
        alert.addAction(title: "取消", style: .cancel)
        alert.addAction(title: "确认", style: .destructive) { [weak self] _ in
            do {
                try action()
            } catch {
                self?.showStorageError(error)
            }
        }
        present(alert, animated: true)
    }

    func showStorageError(_ error: Error) {
        let alert = AppDialog(title: "操作失败", message: error.localizedDescription)
        alert.addAction(title: "好", style: .default)
        present(alert, animated: true)
    }
}
