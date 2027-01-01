import AppKit
import SwiftUI

struct ResultThumbnail: View {
    let image: NSImage
    let scheme: ColorScheme

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .scaledToFit()
            .frame(width: ImageSource.thumbnailSize.width, height: ImageSource.thumbnailSize.height)
            .background(Color.beaconBorder(scheme).opacity(0.3))
            .overlay(Rectangle().strokeBorder(Color.beaconBorder(scheme)))
            .accessibilityHidden(true)
    }
}
