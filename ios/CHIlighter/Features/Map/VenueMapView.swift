import SwiftUI

/// The venue's floor plans, a card per floor (the website's Map page). Opened
/// for a room, it starts at that room's floor, names the room under the
/// floor's name, picks it out among the floor's rooms and pins it on the plan.
struct VenueMapView: View {
    var room: Int? = nil

    @Environment(Program.self) private var program
    @State private var scrolled = false
    /// The floor at the top of the screen; set once, when it opens for a room.
    @State private var position: Int?
    @State private var viewing: Floor?

    var body: some View {
        if program.floors.isEmpty {
            Text("This programme has no floor plans.")
                .font(.system(size: 14))
                .foregroundStyle(Theme.faint)
                .padding(.horizontal, Theme.pageMargin)
                .padding(.top, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .pageChrome(title: "Map")
        } else {
            let here = program.floor(ofRoom: room)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(program.floors) { floor in
                        FloorCard(floor: floor, room: floor.id == here?.id ? room : nil) { viewing = floor }
                            // (the gap above a card is where the screen starts when opened at it)
                            .padding(.top, 10)
                            .padding(.bottom, 2)
                            .id(floor.id)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, Theme.pageMargin)
                .padding(.top, 2)
                .padding(.bottom, 10)
            }
            .scrollPosition(id: $position, anchor: .top)
            .onAppear {
                guard !scrolled else { return }
                scrolled = true
                position = here?.id
                if let wanted = Self.launchViewer(program: program, here: here) { viewing = wanted }
            }
            .pageChrome(title: "Map")
            .safeAreaInset(edge: .bottom, spacing: 0) { BottomBar(current: .map) }
            .fullScreenCover(item: $viewing) { floor in
                FloorPlanViewer(floor: floor, pin: floor.id == here?.id ? pin(on: floor) : nil)
            }
        }
    }

    private func pin(on floor: Floor) -> [Double]? {
        floor.rooms.first { $0.id == room }?.pin
    }

    /// `-mapViewer <floor id>` opens that floor's plan full screen at once
    /// (`-mapViewer here`: the floor of the room the map was opened for), for
    /// taking pictures of the viewer without a tap.
    private static func launchViewer(program: Program, here: Floor?) -> Floor? {
        guard let arg = UserDefaults.standard.string(forKey: "mapViewer") else { return nil }
        UserDefaults.standard.removeObject(forKey: "mapViewer")
        if let id = Int(arg) { return program.floors.first { $0.id == id } }
        return here ?? program.floors.first
    }
}

/// One floor: its name, the room the map was opened for (if it is here), the
/// plan (a tap opens it full screen) and the floor's rooms.
struct FloorCard: View {
    let floor: Floor
    /// The room the map was opened for, if it is on this floor.
    let room: Int?
    let open: () -> Void

    var body: some View {
        let here = floor.rooms.first { $0.id == room }
        VStack(alignment: .leading, spacing: 0) {
            Text(floor.name)
                .font(.system(size: 17, weight: .bold))
                .kerning(-0.17)
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            if let here {
                Text("\(Text(here.name).bold()) is on this floor")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.blue)
                    .padding(.top, 3)
            }
            Button(action: open) {
                FloorPlanPicture(floor: floor, pin: floor.plan.isEmpty ? nil : here?.pin)
            }
            .buttonStyle(.plain)
            .padding(.top, 10)
            .accessibilityLabel("Open the floor plan of \(floor.name) full size")
            if !floor.rooms.isEmpty {
                FlowRow(spacing: 6, lineSpacing: 6) {
                    ForEach(floor.rooms) { r in
                        let on = r.id == room
                        Text(r.name)
                            .font(.system(size: 12, weight: on ? .semibold : .regular))
                            .foregroundStyle(on ? .white : Theme.text2)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(on ? Theme.blue : Theme.chip, in: Capsule())
                    }
                }
                .padding(.top, 10)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { CardShape(radius: Theme.cardRadius) }
    }
}
