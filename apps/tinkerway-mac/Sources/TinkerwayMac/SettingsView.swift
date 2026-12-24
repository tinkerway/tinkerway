import SwiftUI
import TinkerwayMacCore
import TinkerwayVaultKeychain

struct SettingsView: View {
    @Bindable var model: VaultModel

    var body: some View {
        Form {
            Section("Vault") {
                LabeledContent("Folder") {
                    Text(model.vaultRoot.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Keychain item") {
                    Text("\(KeychainKeyStore.defaultService) / \(KeychainKeyStore.defaultAccount)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 150)
    }
}
