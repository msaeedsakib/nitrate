import SwiftUI

/// The frame around the selected thing on top, over the picture. It is dragged to move the thing and pulled at a corner to
/// size it around its centre.
struct TopFrame: View {
    private static let space = "picture"

    /// The thing as it was when the drag began.
    @Local private var dragged: Top?
    /// It also becomes false when macOS breaks a drag off.
    @GestureState private var isDragging = false
    let session: EditSession
    let preview: Preview
    /// How many points a pixel of the video takes.
    let scale: Double

    private var selected: (thing: Top, drawn: DrawnThing)? {
        guard !preview.playing, case .top(let id) = session.selection, let drawn = preview.drawn[id],
            let thing = session.contents.top.first(where: { $0.id == id }),
            let placed = preview.times.top.first(where: { $0.id == id }), placed.plays(at: preview.time)
        else { return nil }
        return (thing, drawn)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let (thing, drawn) = selected {
                let space = thing.type == .text ? -5.0 : 0
                let frame = drawn.frame.applying(CGAffineTransform(scaleX: scale, y: scale)).insetBy(dx: space, dy: space)
                Rectangle()
                    .strokeBorder(.white, lineWidth: 1.5)
                    .shadow(color: .black.opacity(0.6), radius: 1)
                    .contentShape(.rect)
                    .gesture(drag(thing) { mouse, old, new in
                        new.x = (old.x + mouse.translation.width / scale).rounded()
                        new.y = (old.y + mouse.translation.height / scale).rounded()
                    })
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                ForEach(Corner.allCases, id: \.self) { corner in
                    let place = corner.place(in: frame)
                    Circle()
                        .fill(.white)
                        .frame(width: 9, height: 9)
                        .shadow(color: .black.opacity(0.6), radius: 1)
                        .frame(width: 16, height: 16)
                        .contentShape(.rect)
                        .pointerStyle(.frameResize(position: corner.position))
                        .gesture(drag(thing) { mouse, old, new in
                            let centre = CGPoint(x: old.x * scale, y: old.y * scale)
                            let factor = mouse.location.distance(to: centre) / mouse.startLocation.distance(to: centre)
                            // From where it was, since it can have been held inside while it was smaller.
                            (new.x, new.y) = (old.x, old.y)
                            new.measure = (old.measure * factor).rounded()
                        })
                        .offset(x: place.x - 8, y: place.y - 8)
                }
            }
        }
        // So it takes no more place than the picture, however large the thing is.
        .frame(width: 0, height: 0, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .coordinateSpace(.named(Self.space))
        .onChange(of: isDragging) {
            if isDragging { return }
            dragged = nil
            session.endGroup()
        }
    }

    private func drag(_ thing: Top, _ edit: @escaping (DragGesture.Value, Top, inout Top) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.space))
            .updating($isDragging) { _, isDragging, _ in isDragging = true }
            .onChanged { mouse in
                let old = dragged ?? thing
                dragged = old
                session.change(group: "drag") {
                    $0.changeTop(old.id, least: preview.drawn[old.id]?.least ?? .zero) { edit(mouse, old, &$0) }
                }
            }
    }

    private enum Corner: CaseIterable {
        case topLeading, topTrailing, bottomLeading, bottomTrailing

        var position: FrameResizePosition {
            switch self {
            case .topLeading: .topLeading
            case .topTrailing: .topTrailing
            case .bottomLeading: .bottomLeading
            case .bottomTrailing: .bottomTrailing
            }
        }

        func place(in frame: CGRect) -> CGPoint {
            CGPoint(
                x: self == .topLeading || self == .bottomLeading ? frame.minX : frame.maxX,
                y: self == .topLeading || self == .topTrailing ? frame.minY : frame.maxY)
        }
    }
}

extension CGPoint {
    fileprivate func distance(to other: CGPoint) -> Double {
        hypot(x - other.x, y - other.y)
    }
}
