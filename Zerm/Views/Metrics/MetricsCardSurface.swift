import SwiftUI

/// The dashboard's card surface. It is the shared opaque surface: the dashboard stacks eight
/// cards inside one scroll view, where a material blur would be redrawn on every frame.
extension View {
    func metricsCardSurface<S: InsettableShape>(_ shape: S) -> some View {
        zermSurface(shape)
    }

    func metricsCardSurface(cornerRadius: CGFloat = 16) -> some View {
        zermSurface(cornerRadius: cornerRadius)
    }
}
