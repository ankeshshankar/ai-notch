import SwiftUI

/// The pull request's page while none is open: nothing asks for you, or a branch on this Mac is being picked. The same
/// sky and quay, with the parcels of the list on it.
struct PullRequestDetailQuiet<Content: View>: View {
    let title: String, line: String
    var side: PullRequestDetailState.Side?
    @Binding var showOld: Bool
    let actions: PullRequestDetailActions
    var button: (name: String, run: () -> Void)?
    @ViewBuilder var content: (CGFloat) -> Content
    @State private var hovered: String?

    var body: some View { PageFrame { room in page(room) } }

    @ViewBuilder private func page(_ room: PageRoom) -> some View {
        let isBig = room.isBig, isOpen = Content.self != EmptyView.self
        let list = room.w - 2 * room.pad >= 1040 ? side : nil
        // A branch's own words need the room: a lower picture.
        let quay = (isOpen ? room.pick(222, 162) : min(room.pick(358, 230) + room.extra * 0.7, room.h * 0.64)).rounded()
        let map = map(list, room, quay: quay), ground = quay + room.pick(40, 30), top = ground + 7
        BandPicture(scene: map.scene, size: map.size, hovered: hovered, words: list == nil ? "An empty quay" : PageAge.count(map.scene.parcels.count, "parcel") + " on the quay",
                    hands: BandHands(over: { hovered = $0 }, pick: actions.pick)).placed(0, DK.bar)
        PageGround().frame(width: room.w, height: max(room.h - ground, 1)).placed(0, ground)
        VStack(alignment: .leading, spacing: 0) {
            if list == nil, let back = actions.back {
                Button(action: back) { Text("\u{2039} All pull requests").font(.page(room.pick(13.5, 12.5), 600)).foregroundStyle(PageInk.row).fixedSize().contentShape(Rectangle()) }
                    .buttonStyle(.plain).keyboardShortcut("[", modifiers: .command).help("All pull requests (\u{2318}[)").padding(.bottom, room.pick(4, 2))
            }
            Text(title).font(.page(room.pick(28, 21), 600)).foregroundStyle(PageInk.strong).fixedSize().accessibilityAddTraits(.isHeader)
            DKWords(line).font(.page(room.pick(15, 13))).foregroundStyle(PageInk.line).padding(.top, room.pick(3, 1))
            if let button { Button(button.name, action: button.run).buttonStyle(.page(main: true, room.pick(34, 32))).padding(.top, room.pick(16, 11)) }
        }
        .frame(width: room.w - 2 * room.pad, alignment: .leading).placed(room.pad, PullRequestDetailStreet.top(room))
        if let list {
            let width = room.pick(262, 236), high = max(room.h - top - 14, 60), x = room.pad + width + room.pick(40, 24)
            PRDetailPlank(width: width, isBig: isBig) {
                if let back = actions.back { PageLink("All pull requests", isBig: isBig, arrow: .before, isOnWood: true, action: back).keyboardShortcut("[", modifiers: .command).help("All pull requests (\u{2318}[)") }
                else { PRDetailPlankTitle("Pull requests", isBig: isBig) }
            }.placed(room.pad, quay + room.pick(14, 9.5))
            PRDetailSide(side: list, showOld: $showOld, hovered: { id, on in if on { hovered = id } else if hovered == id { hovered = nil } }, isOver: { hovered == $0 }, width: width, isBig: isBig, actions: actions)
                .frame(width: width + 20, height: high, alignment: .top).placed(room.pad - 10, top)
            content(room.w - room.pad - x).frame(width: room.w - room.pad - x, height: high, alignment: .top).placed(x, top)
        } else {
            content(room.w - 2 * room.pad).frame(width: room.w - 2 * room.pad, height: max(room.h - top - 14, 60), alignment: .top).placed(room.pad, top)
        }
    }

    private func map(_ list: PullRequestDetailState.Side?, _ room: PageRoom, quay: CGFloat) -> (scene: BandScene, size: BandSize) {
        let size = BandSize(width: Double(room.w), isBig: room.isBig, quay: Double(quay - DK.bar), foot: Double(quay + room.pick(40, 30) - DK.bar), window: Double(room.h))
        var scene = BandScene.empty
        if let list {
            scene.parcels = BandPile(list.all.map { ($0.id, PullRequestDetailStreet.mood($0.tone)) }, x: Double(room.pad), y: size.quay + (room.isBig ? 4 : 3), room: Double(room.pick(262, 236)), isBig: room.isBig).parcels
        } else { scene.host = Double(room.pad + room.pick(60, 42)); scene.isHostGlad = true }
        return (scene, size)
    }
}
