import SwiftUI

struct VaultDropOverlay: View {
    let scheme: ColorScheme

    var body: some View {
        Label("Add to Vault", systemImage: "archivebox")
            .font(.beacon(13, weight: .medium))
            .foregroundStyle(Color.beaconAccent(scheme))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.beaconCanvas(scheme).opacity(0.9))
            .overlay(Rectangle().strokeBorder(Color.beaconAccent(scheme)))
            .accessibilityIdentifier("vaultDropOverlay")
    }
}
