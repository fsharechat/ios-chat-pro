// App/ContactListViewController.swift
import UIKit
import Combine
import IMKit

/// `UITableViewDiffableDataSource` doesn't provide section headers or the
/// native A-Z index sidebar by default — both require overriding these
/// three `UITableViewDataSource` methods on a subclass (per Apple's
/// documented pattern for diffable data sources + index titles).
final class ContactListDataSource: UITableViewDiffableDataSource<String, ContactRow> {
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        snapshot().sectionIdentifiers[section]
    }

    override func sectionIndexTitles(for tableView: UITableView) -> [String]? {
        let titles = snapshot().sectionIdentifiers
        return titles.isEmpty ? nil : titles
    }

    override func tableView(_ tableView: UITableView, sectionForSectionIndexTitle title: String, at index: Int) -> Int {
        snapshot().sectionIdentifiers.firstIndex(of: title) ?? 0
    }
}

final class ContactListViewController: UIViewController {
    private let viewModel: ContactListViewModel
    private var cancellables = Set<AnyCancellable>()
    private var dataSource: ContactListDataSource!

    private let tableView = UITableView()
    private let newFriendsEntryView = NewFriendsEntryView()
    private let groupEntryView = GroupEntryView()
    private let headerContainerView = UIView()

    /// Set by `SceneDelegate` — pushes the chat screen for the tapped contact.
    var onContactSelected: ((ContactRow) -> Void)?

    /// Set by `SceneDelegate` — pushes `NewFriendsViewController`.
    var onNewFriendsEntryTapped: (() -> Void)?

    /// Set by `SceneDelegate` — pushes `FavGroupListViewController`.
    var onGroupEntryTapped: (() -> Void)?

    /// tab 横移期间为真：右侧 A-Z 索引条不随内容滚动、贴着屏幕右缘，
    /// 页面横移时会糊在两页交界处，所以转场期间把它藏起来。
    private var isSectionIndexHidden = false {
        didSet { applySectionIndexVisibility() }
    }

    init(viewModel: ContactListViewModel) {
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)
        title = "联系人"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.backgroundPrimary
        layoutTableView()
        configureDataSource()
        bindViewModel()
        newFriendsEntryView.onTapped = { [weak self] in self?.onNewFriendsEntryTapped?() }
        groupEntryView.onTapped = { [weak self] in self?.onGroupEntryTapped?() }

        let separator = UIView()
        separator.backgroundColor = .clear
        separator.translatesAutoresizingMaskIntoConstraints = false

        newFriendsEntryView.translatesAutoresizingMaskIntoConstraints = false
        groupEntryView.translatesAutoresizingMaskIntoConstraints = false
        headerContainerView.addSubview(newFriendsEntryView)
        headerContainerView.addSubview(separator)
        headerContainerView.addSubview(groupEntryView)
        NSLayoutConstraint.activate([
            newFriendsEntryView.topAnchor.constraint(equalTo: headerContainerView.topAnchor),
            newFriendsEntryView.leadingAnchor.constraint(equalTo: headerContainerView.leadingAnchor),
            newFriendsEntryView.trailingAnchor.constraint(equalTo: headerContainerView.trailingAnchor),
            newFriendsEntryView.heightAnchor.constraint(equalToConstant: 56),

            separator.topAnchor.constraint(equalTo: newFriendsEntryView.bottomAnchor),
            separator.leadingAnchor.constraint(equalTo: headerContainerView.leadingAnchor, constant: 60),
            separator.trailingAnchor.constraint(equalTo: headerContainerView.trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 0.5),

            groupEntryView.topAnchor.constraint(equalTo: separator.bottomAnchor),
            groupEntryView.leadingAnchor.constraint(equalTo: headerContainerView.leadingAnchor),
            groupEntryView.trailingAnchor.constraint(equalTo: headerContainerView.trailingAnchor),
            groupEntryView.heightAnchor.constraint(equalToConstant: 56),

            headerContainerView.bottomAnchor.constraint(equalTo: groupEntryView.bottomAnchor),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard headerContainerView.frame.width != tableView.bounds.width else { return }
        headerContainerView.frame = CGRect(x: 0, y: 0, width: tableView.bounds.width, height: 112)
        tableView.tableHeaderView = headerContainerView
    }

    private func layoutTableView() {
        tableView.register(ContactListCell.self, forCellReuseIdentifier: ContactListCell.reuseIdentifier)
        tableView.delegate = self
        tableView.backgroundColor = Theme.backgroundPrimary
        tableView.separatorStyle = .none
        applySectionIndexVisibility()
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            // 见 ConversationListViewController：不铺到固定顶栏底下。
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func configureDataSource() {
        dataSource = ContactListDataSource(tableView: tableView) { tableView, indexPath, row in
            let cell = tableView.dequeueReusableCell(withIdentifier: ContactListCell.reuseIdentifier, for: indexPath) as! ContactListCell
            cell.configure(with: row)
            return cell
        }
    }

    private func bindViewModel() {
        viewModel.$sections
            .sink { [weak self] sections in self?.applySnapshot(sections: sections) }
            .store(in: &cancellables)
        viewModel.$unreadFriendRequestCount
            .sink { [weak self] count in self?.newFriendsEntryView.setUnreadCount(count) }
            .store(in: &cancellables)
    }

    private func applySnapshot(sections: [(letter: String, rows: [ContactRow])]) {
        var snapshot = NSDiffableDataSourceSnapshot<String, ContactRow>()
        snapshot.appendSections(sections.map { $0.letter })
        for section in sections {
            snapshot.appendItems(section.rows, toSection: section.letter)
        }
        dataSource.apply(snapshot, animatingDifferences: true)
    }
}

extension ContactListViewController: TabSwipeAdapting {
    func setTabSwipeActive(_ active: Bool) {
        isSectionIndexHidden = active
    }

    func setTabSwipeTouchSuspended(_ suspended: Bool) {
        tableView.setSelectionSuspendedForTabSwipe(suspended)
    }

    func resetStuckTouchState() {
        tableView.resetStuckTouchState()
    }

    /// 走颜色而不是 `sectionIndexTitles` 返回 nil：后者会真的移除索引条，
    /// 引起 cell 内容区宽度变化和一次重排，切回来时看得见闪跳。
    private func applySectionIndexVisibility() {
        tableView.sectionIndexColor = isSectionIndexHidden ? .clear : Theme.accent
    }
}

extension ContactListViewController: UITableViewDelegate {
    /// A-Z 分组标题：Ember eyebrow（11pt / 700 / +1.4 字距，次要色），canvas 底。
    func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        guard let header = view as? UITableViewHeaderFooterView else { return }
        var background = UIBackgroundConfiguration.clear()
        background.backgroundColor = Theme.backgroundPrimary
        header.backgroundConfiguration = background
        header.textLabel?.font = Ember.Typography.eyebrow.font
        header.textLabel?.textColor = Theme.textSecondary
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let row = dataSource.itemIdentifier(for: indexPath) else { return }
        onContactSelected?(row)
    }
}
