#if os(iOS)
import SwiftUI
import UIKit

// UIKit owns the swipe and moves the existing cells. SwiftUI supplies the
// same typography, context menus and library controls as the rest of Rerun.
struct ScriptTable<Header: View, Sample: View, Row: View>: UIViewRepresentable {
    let scripts: [Script]
    let pinned: Set<Script.ID>
    let alphabetical: Bool
    let showSample: Bool
    let header: Header
    let sample: Sample
    let row: (Script, Bool) -> Row
    let pin: (Script) -> Void
    let delete: (Script) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITableView {
        let table = UITableView(frame: .zero, style: .plain)
        table.backgroundColor = UIColor(Color.paper)
        table.separatorStyle = .none
        table.rowHeight = UITableView.automaticDimension
        table.estimatedRowHeight = 84
        table.sectionHeaderTopPadding = 0
        table.contentInset.bottom = 8
        table.register(UITableViewCell.self, forCellReuseIdentifier: "library")
        context.coordinator.attach(to: table)
        return table
    }

    func updateUIView(_ table: UITableView, context: Context) {
        context.coordinator.update(self, reduceMotion: context.environment.accessibilityReduceMotion)
    }

    private nonisolated enum Item: Hashable {
        case header, script(Script.ID), sample
    }

    private final class Source: UITableViewDiffableDataSource<Int, Item> {
        override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
            if case .script = itemIdentifier(for: indexPath) { return true }
            return false
        }
    }

    @MainActor final class Coordinator: NSObject, UITableViewDelegate {
        private var parent: ScriptTable
        private var files: [Script.ID: Script] = [:]
        private var source: Source!
        private var pendingPin: Script.ID?

        init(_ parent: ScriptTable) { self.parent = parent }

        func attach(to table: UITableView) {
            table.delegate = self
            source = Source(tableView: table) { [weak self] table, path, item in
                guard let self else { return nil }
                let cell = table.dequeueReusableCell(withIdentifier: "library", for: path)
                cell.backgroundColor = UIColor(Color.paper)
                cell.selectionStyle = .none
                cell.contentConfiguration = UIHostingConfiguration {
                    self.content(item)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24)
                        .tint(Color.stage)
                }.margins(.all, 0)
                return cell
            }
        }

        @ViewBuilder private func content(_ item: Item) -> some View {
            switch item {
            case .header: parent.header
            case .sample: parent.sample
            case .script(let id):
                if let script = files[id] {
                    VStack(spacing: 0) {
                        Divider()
                        parent.row(script, parent.pinned.contains(id))
                    }
                }
            }
        }

        func update(_ next: ScriptTable, reduceMotion: Bool) {
            var changes: [Item] = []
            if parent.alphabetical != next.alphabetical { changes.append(.header) }
            for script in next.scripts {
                guard let old = files[script.id] else { continue }
                if old.title != script.title || old.imported != script.imported ||
                    parent.pinned.contains(script.id) != next.pinned.contains(script.id) {
                    changes.append(.script(script.id))
                }
            }
            var items: [Item] = [.header]
            items += next.scripts.map { .script($0.id) }
            if next.showSample { items.append(.sample) }
            let previous = source.snapshot().itemIdentifiers
            parent = next
            guard items != previous || !changes.isEmpty else { return }
            files = Dictionary(uniqueKeysWithValues: next.scripts.map { ($0.id, $0) })
            var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
            snapshot.appendSections([0])
            snapshot.appendItems(items)
            // A pin changes the badge, never the identity of the row.
            snapshot.reconfigureItems(changes)
            source.apply(snapshot, animatingDifferences: !previous.isEmpty && !reduceMotion)
        }

        func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt path: IndexPath)
            -> UISwipeActionsConfiguration? {
            guard case .script(let id) = source.itemIdentifier(for: path) else { return nil }
            let pinned = parent.pinned.contains(id)
            let pin = UIContextualAction(style: .normal, title: pinned ? "Unpin" : "Pin") {
                [weak self, weak tableView] _, _, finish in
                self?.pendingPin = id
                finish(true)
                // VoiceOver can invoke an action without opening the swipe UI.
                if tableView?.isEditing == false { self?.commitPin() }
            }
            pin.image = UIImage(systemName: pinned ? "pin.slash.fill" : "pin.fill")
            pin.backgroundColor = .systemOrange

            // The alert in HomeView owns the destructive action.
            let delete = UIContextualAction(style: .normal, title: "Delete") { [weak self] _, _, finish in
                finish(true)
                guard let self, let script = self.files[id] else { return }
                self.parent.delete(script)
            }
            delete.image = UIImage(systemName: "trash.fill")
            delete.backgroundColor = .systemRed
            let actions = UISwipeActionsConfiguration(actions: [delete, pin])
            actions.performsFirstActionWithFullSwipe = false
            return actions
        }

        func tableView(_ tableView: UITableView, didEndEditingRowAt indexPath: IndexPath?) {
            commitPin()
        }

        private func commitPin() {
            guard let id = pendingPin else { return }
            pendingPin = nil
            if let script = files[id] { parent.pin(script) }
        }
    }
}
#endif
