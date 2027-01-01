import ReplayCore
import SwiftUI

/// Posts side by side, each as its first picture and nothing else, with the
/// same dark line between them that a page has between its pictures.
enum PictureWall {
    static let line = CGFloat(PageComposer.hairline)

    /// How wide one of `across` tiles is on a wall this wide.
    static func side(across: Int, in width: CGFloat) -> CGFloat {
        max(1, (width - line * CGFloat(across - 1)) / CGFloat(across))
    }

    /// How a wall that cannot be scrolled fills its room: as many tiles across
    /// as there are posts to fill every row with, and as many rows as bring a
    /// tile nearest to three by four.
    struct Filling: Equatable {
        let across: Int
        let rows: Int
        let tile: CGSize
        var count: Int { across * rows }

        init(room: CGSize, posts: Int, mostAcross: Int = 4) {
            func rows(_ across: Int) -> Int {
                let height = PictureWall.side(across: across, in: room.width) * 4 / 3
                return max(1, Int(((room.height + line) / (height + line)).rounded()))
            }
            let across = (1...max(1, mostAcross)).last { $0 * rows($0) <= posts } ?? 1
            // One or two posts have the width to themselves.
            let down = across > 1 ? rows(across) : max(1, min(2, posts))
            self.across = across
            self.rows = down
            tile = CGSize(
                width: PictureWall.side(across: across, in: room.width),
                height: max(1, (room.height - line * CGFloat(down - 1)) / CGFloat(down))
            )
        }
    }
}

/// One post on a wall. A small copy of its picture is asked for, never the one
/// a page is made of, and a clip is its still.
struct WallTile: View {
    @Environment(AppModel.self) private var model
    let post: PostSpec
    let size: CGSize

    var body: some View {
        Group {
            if let picture = model.tilePicture(of: post, size: size) {
                PagePictureView(
                    picture: picture, page: size, shade: PageShade(top: 0, bottom: 0),
                    isTile: true
                )
            } else {
                Color.clear
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .contentShape(.rect)
    }
}
