import SwiftUI

/// A part of a page that is made again only when its key changed, not whenever something else on the page did: a pointer
/// that moves over one row must not lay out the headline again. The key holds everything the part shows; what its closures
/// do may only depend on the key and on objects that stay the same. Used as `DashKept.view(key) { … }`.
struct DashKept<Key: Equatable & Sendable, Content: View>: View, Equatable {
    let key: Key
    let content: () -> Content
    nonisolated static func == (a: Self, b: Self) -> Bool { a.key == b.key }
    var body: some View { content() }

    static func view(_ key: Key, @ViewBuilder _ content: @escaping () -> Content) -> EquatableView<Self> { EquatableView(content: Self(key: key, content: content)) }
}
