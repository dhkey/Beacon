import Foundation

extension LauncherModel {
    func openVault() {
        show(.vault)
        changeVault(orShow: "Couldn’t open the vault.") { [vault] in try await vault.load() }
    }

    func addToVault(_ files: [URL]) {
        openVault()
        Task {
            var failures: [(file: URL, error: Error)] = []
            for file in files {
                do {
                    try await vault.add(file)
                } catch {
                    failures.append((file, error))
                }
            }
            guard let failure = failures.first else { return }
            let failedFiles = failures.count == 1 ? "“\(failure.file.lastPathComponent)”" : "\(failures.count) files"
            showError("Couldn’t add \(failedFiles) to the vault. \(failure.error.localizedDescription)")
        }
    }

    func copy(_ item: VaultItem, pastes: Bool) {
        startCopying(pastes: pastes) { [self] in
            do {
                try await vault.copy(item)
                return true
            } catch {
                showError("Couldn’t copy “\(item.name)”. \(error.localizedDescription)")
                return false
            }
        }
    }

    func openVaultItemName(of item: VaultItem) {
        show(.vaultItemName(item))
        query = item.name
    }

    func saveName(_ name: String, of item: VaultItem) {
        show(.vault)
        if let index = results.firstIndex(where: { $0.target == .vaultItem(item) }) {
            selectResult(at: index)
        }
        changeVault(orShow: "Couldn’t rename “\(item.name)”.") { [vault] in try await vault.rename(item, to: name) }
    }

    func remove(_ item: VaultItem) {
        changeVault(orShow: "Couldn’t delete “\(item.name)”.") { [vault] in try await vault.remove(item) }
    }

    func confirmVaultItemRemoval() {
        toggleOptions()
        guard let index = optionsMenu?.options.firstIndex(where: \.isDestructive) else { return }
        selectOption(at: index)
        chooseSelectedOption()
    }

    private func changeVault(orShow message: String, _ change: @escaping () async throws -> Void) {
        Task {
            do {
                try await change()
            } catch {
                showError("\(message) \(error.localizedDescription)")
            }
        }
    }
}
