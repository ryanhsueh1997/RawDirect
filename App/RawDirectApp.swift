import SwiftUI

@main
struct RawDirectApp: App {
    var body: some Scene {
        WindowGroup {
            GalleryView()
                .preferredColorScheme(.dark)
        }
    }
}
