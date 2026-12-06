import SwiftUI

/// A floor's plan on its card. Our own plans are whole pages of the venue's
/// PDF with a title strip across the top that repeats the floor's name: the
/// card shows the page without it (a box the shape of the rest, the picture
/// fitted to its width and anchored at the bottom). Floors we have no picture
/// of show the program export's, fitted inside a box of its shape.
struct FloorPlanPicture: View {
    let floor: Floor
    /// Where the room the map was opened for is: fractions of the cropped plan's width and height.
    let pin: [Double]?

    @Environment(Program.self) private var program
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        if let url = program.floorPlanURL(floor.plan) {
            Color.white
                .aspectRatio(2000.0 / 1230.0, contentMode: .fit)
                .overlay(alignment: .bottom) {
                    if let shown = image ?? ImageStore.shared.cached(url) {
                        Image(uiImage: shown).resizable().scaledToFill()
                    }
                }
                .clipped()
                .overlay {
                    GeometryReader { geo in
                        if let pin, pin.count == 2 {
                            PinDot().position(x: pin[0] * geo.size.width, y: pin[1] * geo.size.height)
                        }
                        // (decoded at the size it is shown, in steps so that small changes do not decode it again)
                        let pixels = Int((geo.size.width * displayScale / 200).rounded(.up) * 200)
                        Color.clear.task(id: pixels) {
                            guard pixels > 0, image == nil else { return }
                            image = await ImageStore.shared.image(url, maxPixels: pixels)
                        }
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("Floor plan: \(floor.name)")
        } else {
            Theme.page
                .aspectRatio(1000.0 / 583.0, contentMode: .fit)
                .overlay {
                    AsyncImage(url: URL(string: floor.img)) { picture in
                        picture.resizable().scaledToFit()
                    } placeholder: {
                        Color.clear
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityElement()
                .accessibilityLabel("Floor plan: \(floor.name)")
        }
    }
}

/// The room the map was opened for: a blue dot with a white edge, so that it
/// shows on any colour, with a ring spreading out from it to catch the eye.
struct PinDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spread = false

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Theme.blue, lineWidth: 2)
                .frame(width: 16, height: 16)
                .scaleEffect(spread ? 3.4 : 1)
                .opacity(reduceMotion ? 1 : spread ? 0 : 0.9)
            Circle()
                .fill(Theme.blue)
                .overlay { Circle().strokeBorder(.white, lineWidth: 3) }
                .frame(width: 16, height: 16)
                .shadow(color: .black.opacity(0.55), radius: 2.5, x: 0, y: 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) { spread = true }
        }
    }
}
