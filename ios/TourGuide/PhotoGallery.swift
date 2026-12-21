import SwiftUI

/// A stop's photos in the layout its author chose. Tapping one opens it full screen.
struct PhotoGallery: View {
    @Environment(Store.self) private var store
    let photos: [Media]
    var layout = PhotoLayout.carousel
    let subject: String
    let tourID: String
    @State private var opened: Media?
    /// The photo last on screen in the viewer, which is where it closes to.
    @State private var viewed: String?
    /// The picture missing from the page because it's in the viewer.
    @State private var lifted: String?
    @State private var frames = Frames()

    var body: some View {
        content.fullScreenCover(item: $opened) { photo in
            PhotoViewer(photos: photos, subject: subject, tourID: tourID, startingAt: photo.id) { id in
                viewed = id
                lifted = source(of: id)
            } frame: { frames.of[source(of: $0)] } closed: {
                lifted = nil
                withoutAnimation { opened = nil }
            }
            .presentationBackground(.clear)
        }
    }

    private func withoutAnimation(_ change: () -> Void) {
        var plain = Transaction()
        plain.disablesAnimations = true
        withTransaction(plain, change)
    }

    /// The picture on the page that stands for a photo: its own, unless the layout tucks it behind another.
    private func source(of id: String) -> String {
        guard photos.count > 1, let i = photos.firstIndex(where: { $0.id == id }) else { return id }
        return switch layout {
        case .feature: photos[min(i, 3)].id
        case .compare: photos[i < 2 ? 0 : i].id
        default: id
        }
    }

    private func open(_ photo: Media) {
        viewed = photo.id
        withoutAnimation { opened = photo } // the viewer moves the photo itself
    }

    @ViewBuilder private var content: some View {
        if photos.count == 1 {
            captioned(photos[0]) { tile(photos[0], shape: .natural) }
        } else {
            switch layout {
            case .carousel: carousel
            case .feature: feature
            case .grid: grid
            case .stack: VStack(spacing: 22) { ForEach(photos) { photo in captioned(photo) { tile(photo, shape: .natural) } } }
            case .compare: compare
            }
        }
    }

    private var carousel: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(photos) { photo in
                    captioned(photo) { tile(photo, shape: .ratio(4 / 3)) }
                        // Leaves the edge of the next photo showing.
                        .containerRelativeFrame(.horizontal) { width, _ in width * 0.92 }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $viewed, anchor: .leading) // follows the viewer, so the photo it closes to is in sight
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private var feature: some View {
        VStack(alignment: .leading, spacing: 8) {
            tile(photos[0], shape: .ratio(4 / 3))
            HStack(spacing: 8) {
                ForEach(photos.dropFirst().prefix(3)) { photo in
                    tile(photo, shape: .ratio(photos.count == 2 ? 2 : 1), hidden: photo == photos[min(3, photos.count - 1)] ? photos.count - 4 : 0)
                }
            }
            PhotoNote(photo: photos[0])
        }
    }

    private var grid: some View {
        // Rows of two, with a wide photo first when the count is odd.
        let wide = photos.count % 2 == 1
        let rest = Array(photos.dropFirst(wide ? 1 : 0))
        return VStack(alignment: .leading, spacing: 8) {
            if wide { tile(photos[0], shape: .ratio(16 / 9)) }
            ForEach(Array(stride(from: 0, to: rest.count, by: 2)), id: \.self) { i in
                HStack(spacing: 8) {
                    tile(rest[i], shape: .ratio(1))
                    tile(rest[i + 1], shape: .ratio(1))
                }
            }
            Text("Tap a photo to see more").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var compare: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                PhotoComparison(before: photos[0], after: photos[1], tourID: tourID, open: open)
                    .modifier(Liftable(id: photos[0].id, frames: frames, lifted: lifted))
                HStack(alignment: .top, spacing: 16) {
                    PhotoNote(photo: photos[0])
                    PhotoNote(photo: photos[1], alignment: .trailing)
                }
            }
            ForEach(photos.dropFirst(2)) { photo in captioned(photo) { tile(photo, shape: .natural) } }
        }
    }

    private func captioned(_ photo: Media, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            content()
            PhotoNote(photo: photo)
            if !photo.points.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(photo.points.enumerated()), id: \.offset) { i, point in
                        Label { Text(point.label) } icon: { PointBadge(number: i + 1, size: 20) }
                    }
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func tile(_ photo: Media, shape: MediaImage.Shape, hidden: Int = 0) -> some View {
        Button { open(photo) } label: {
            MediaImage(url: store.url(for: photo, in: tourID), shape: shape, points: photo.points)
                .overlay {
                    if hidden > 0 {
                        Color.black.opacity(0.5).overlay { Text("+\(hidden)").font(.title2.weight(.heavy)).foregroundStyle(.white) }
                    }
                }
                .clipShape(.rect(cornerRadius: 20))
                .contentShape(.rect)
                .modifier(Liftable(id: photo.id, frames: frames, lifted: lifted))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(photo.caption.isEmpty ? String(localized: "Photo of \(subject)") : photo.caption)
        .accessibilityHint("Opens full screen")
        .accessibilityAddTraits(.isImage)
    }
}

/// Where each picture on the page is on screen. Not observed, as it changes with every bit of scrolling.
private final class Frames { var of: [String: CGRect] = [:] }

private struct Liftable: ViewModifier {
    let id: String
    let frames: Frames
    let lifted: String?

    func body(content: Content) -> some View {
        content.opacity(lifted == id ? 0 : 1)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.of[id] = $0 }
    }
}

private struct PhotoNote: View {
    let photo: Media
    var alignment = HorizontalAlignment.leading
    /// Only where the photo fills the screen, for the few whose licence asks for a name.
    var showsCredit = false

    var body: some View {
        VStack(alignment: alignment, spacing: 2) {
            if !photo.caption.isEmpty { Text(photo.caption).font(.footnote) }
            if showsCredit, !photo.credit.isEmpty { Text(photo.credit).font(.caption2).foregroundStyle(.secondary) }
        }
        .multilineTextAlignment(alignment == .trailing ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .top))
    }
}

/// Two photos of the same view, with a handle that wipes between them.
private struct PhotoComparison: View {
    @Environment(Store.self) private var store
    let before: Media
    let after: Media
    let tourID: String
    let open: (Media) -> Void
    @State private var split = 0.5

    var body: some View {
        MediaImage(url: store.url(for: after, in: tourID), shape: .ratio(4 / 3))
            .overlay {
                MediaImage(url: store.url(for: before, in: tourID))
                    .mask(alignment: .leading) { GeometryReader { g in Rectangle().frame(width: g.size.width * split) } }
            }
            .overlay {
                GeometryReader { g in
                    Color.clear.contentShape(.rect)
                        .onTapGesture { open($0.x < g.size.width * split ? before : after) }
                    ZStack {
                        Rectangle().fill(.white).frame(width: 3)
                        Image(systemName: "chevron.left.chevron.right").font(.subheadline.bold()).foregroundStyle(.black)
                            .frame(width: 42, height: 42).background(.white, in: .circle)
                    }
                    .shadow(color: .black.opacity(0.35), radius: 5)
                    .frame(width: 60, height: g.size.height)
                    .contentShape(.rect)
                    .position(x: g.size.width * split, y: g.size.height / 2)
                    // Only the handle drags, so swiping elsewhere still changes stop.
                    .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("comparison")).onChanged {
                        split = min(0.97, max(0.03, $0.location.x / g.size.width))
                    })
                }
            }
            .coordinateSpace(.named("comparison"))
            .clipShape(.rect(cornerRadius: 20))
            .accessibilityElement()
            .accessibilityLabel("Comparison of \(before.caption) and \(after.caption)")
            .accessibilityValue("\(Int(split * 100)) percent")
            .accessibilityAdjustableAction { split = min(0.97, max(0.03, split + ($0 == .increment ? 0.1 : -0.1))) }
    }
}

struct PointBadge: View {
    let number: Int
    var size = 26.0
    var selected = false

    var body: some View {
        Text("\(number)")
            .font(.system(size: size * 0.5, weight: .bold, design: .default))
            .foregroundStyle(selected ? Color(.systemBackground) : .black)
            .frame(width: size, height: size)
            .background(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.white), in: .circle)
            .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
    }
}

/// Numbered points over a photo that fills its frame and may be cropped by it.
struct PointOverlay: View {
    let points: [Annotation]
    let imageSize: CGSize
    var selected: Int?
    var select: ((Int) -> Void)?

    var body: some View {
        GeometryReader { g in
            let small = g.size.width < 180
            ForEach(Array(points.enumerated()), id: \.offset) { i, point in
                let at = Self.position(of: point, imageSize: imageSize, in: g.size)
                if CGRect(origin: .zero, size: g.size).contains(at) {
                    let width = small ? 0 : 2 * (point.radius ?? 0) * Self.scaled(imageSize, toFill: g.size).width
                    // With a ring, the number sits just outside it so it doesn't cover what's inside.
                    let aside = width > 0 ? width * 0.354 + 8 : 0
                    let badge = CGPoint(x: at.x + aside, y: at.y - aside)
                    if width > 0 {
                        Circle().strokeBorder(.white, lineWidth: 3).shadow(color: .black.opacity(0.6), radius: 2)
                            .frame(width: width, height: width).position(at).allowsHitTesting(false)
                    }
                    if small {
                        Circle().fill(.white).frame(width: 9, height: 9).shadow(radius: 2).position(at)
                    } else if let select {
                        Button { select(i) } label: { PointBadge(number: i + 1, size: 30, selected: selected == i).frame(width: 44, height: 44) }
                            .buttonStyle(.plain).position(badge).accessibilityLabel(point.label)
                    } else {
                        PointBadge(number: i + 1).position(badge)
                    }
                }
            }
        }
    }

    nonisolated static func scaled(_ image: CGSize, toFill frame: CGSize) -> CGSize {
        let scale = max(frame.width / image.width, frame.height / image.height)
        return CGSize(width: image.width * scale, height: image.height * scale)
    }

    nonisolated static func position(of point: Annotation, imageSize: CGSize, in frame: CGSize) -> CGPoint {
        let size = scaled(imageSize, toFill: frame)
        return CGPoint(x: (frame.width - size.width) / 2 + point.x * size.width, y: (frame.height - size.height) / 2 + point.y * size.height)
    }
}

/// Full screen photos: swipe between them, pinch or double-tap to zoom, tap a point to read about it.
/// The photo flies here from its place on the page, and back to it when closed or dragged away.
private struct PhotoViewer: View {
    @Environment(Store.self) private var store
    let photos: [Media]
    let subject: String
    let tourID: String
    @State private var current: String?
    @State private var point: Int?
    private let moved: (String) -> Void
    /// Where a photo is on the page underneath, if it's there.
    private let frame: (String) -> CGRect?
    private let closed: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum Stage { case opening, open, dragging, closing }
    @State private var stage = Stage.opening
    /// From 0, on the page, to 1, full screen.
    @State private var arrival = 0.0
    @State private var drag = CGSize.zero
    /// The space each photo is fitted into.
    @State private var room = CGRect.zero
    @State private var zoomed = false

    init(photos: [Media], subject: String, tourID: String, startingAt id: String,
         moved: @escaping (String) -> Void, frame: @escaping (String) -> CGRect?, closed: @escaping () -> Void) {
        (self.photos, self.subject, self.tourID, self.moved, self.frame, self.closed) = (photos, subject, tourID, moved, frame, closed)
        _current = State(initialValue: id)
    }

    private var index: Int { photos.firstIndex { $0.id == current } ?? 0 }

    private var photo: Media { photos[index] }
    /// How far the photo has been dragged towards closing, from 0 to 1.
    private var pull: Double { min(1, abs(drag.height) / 400) }

    var body: some View {
        pages
            .opacity(arrival * (1 - pull))
            .overlay { if stage != .open, let image = MediaImage.ready(store.url(for: photo, in: tourID)) { flying(image) } }
            .onChange(of: room, initial: true) { if stage == .opening, arrival == 0, room.height > 0 { arrive() } }
            .accessibilityAction(.escape) { close() }
            // Not preferredColorScheme, which leaves the rest of the app dark afterwards.
            .environment(\.colorScheme, .dark)
            .onChange(of: current) {
                point = nil
                zoomed = false
                if let current { moved(current) }
            }
    }

    /// The photo between the page and the screen: cropped as it is on the page at one end, whole at the other.
    private func flying(_ image: UIImage) -> some View {
        GeometryReader { space in
            let origin = space.frame(in: .global).origin
            let there = fitted(image.size)
            let start = home(space.frame(in: .global))
            let here = start ?? there.insetBy(dx: there.width * 0.06, dy: there.height * 0.06)
            let box = CGRect(x: mix(here.minX, there.minX), y: mix(here.minY, there.minY), width: mix(here.width, there.width), height: mix(here.height, there.height))
            Color.clear
                .overlay { Image(uiImage: image).resizable().scaledToFill() }
                .overlay { PointOverlay(points: photo.points, imageSize: image.size) }
                .clipShape(.rect(cornerRadius: max(0, 20 * (1 - arrival))))
                .frame(width: max(1, box.width), height: max(1, box.height))
                .scaleEffect(1 - pull * 0.25)
                .position(x: box.midX - origin.x + drag.width, y: box.midY - origin.y + drag.height)
                .opacity(start == nil ? arrival : 1)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * arrival }

    private func fitted(_ size: CGSize) -> CGRect {
        let scale = min(room.width / size.width, room.height / size.height)
        let (width, height) = (size.width * scale, size.height * scale)
        return CGRect(x: room.midX - width / 2, y: room.midY - height / 2, width: width, height: height)
    }

    /// The photo's place on the page, unless that's scrolled out of sight.
    private func home(_ screen: CGRect) -> CGRect? {
        guard !reduceMotion, let place = frame(photo.id), place.width > 1, place.intersects(screen) else { return nil }
        return place
    }

    private func arrive() {
        moved(photo.id)
        Task { // once it has been drawn where it starts from
            try? await Task.sleep(for: .milliseconds(30))
            guard stage == .opening, arrival == 0 else { return } // the layout can settle more than once
            withAnimation(.spring(duration: 0.42, bounce: 0.12)) { arrival = 1 } completion: { if stage == .opening { stage = .open } }
        }
    }

    private func close() {
        guard stage != .closing else { return }
        stage = .closing
        withAnimation(.spring(duration: 0.38, bounce: 0.08)) { arrival = 0; drag = .zero } completion: { closed() }
    }

    /// Dragging up or down pulls the photo off the screen. Sideways still changes photo.
    private var dragAway: some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .global)
            .onChanged { value in
                if stage == .open, !zoomed, abs(value.translation.height) > abs(value.translation.width) * 1.4 { stage = .dragging }
                if stage == .dragging { drag = value.translation }
            }
            .onEnded { value in
                guard stage == .dragging else { return }
                if abs(value.predictedEndTranslation.height) > 220 { close(); return }
                withAnimation(.spring(duration: 0.35, bounce: 0.15)) { drag = .zero } completion: { if stage == .dragging { stage = .open } }
            }
    }

    private var pages: some View {
        NavigationStack {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(photos) { photo in
                        ZoomablePhoto(url: store.url(for: photo, in: tourID), label: photo.caption.isEmpty ? String(localized: "Photo of \(subject)") : photo.caption, zoomed: $zoomed) { size in
                            PointOverlay(points: photo.points, imageSize: size, selected: photo.id == current ? point : nil) { i in
                                withAnimation { point = point == i ? nil : i }
                            }
                        }
                        .opacity(stage == .open || photo.id != current ? 1 : 0) // while it's flying
                        .containerRelativeFrame([.horizontal, .vertical])
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $current)
            .scrollDisabled(stage == .dragging)
            .simultaneousGesture(dragAway)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if stage == .opening || stage == .open { room = $0 } }
            .scrollIndicators(.hidden)
            .background(.black)
            .safeAreaInset(edge: .bottom) { details(photos[index]) }
            .navigationTitle(photos.count > 1 ? "\(index + 1) of \(photos.count)" : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Close photo", systemImage: "xmark") { close() }.tint(.primary) } }
        }
    }

    private func details(_ photo: Media) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let point, photo.points.indices.contains(point) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(photo.points[point].label).font(.headline)
                    if let text = photo.points[point].text, !text.isEmpty { Text(text).font(.subheadline) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                PhotoNote(photo: photo, showsCredit: true)
            }
            if !photo.points.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        ForEach(Array(photo.points.enumerated()), id: \.offset) { i, item in
                            Button { withAnimation { point = point == i ? nil : i } } label: {
                                HStack(spacing: 7) { PointBadge(number: i + 1, size: 24, selected: point == i); Text(item.label).font(.subheadline) }
                                    .frame(minHeight: 44)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(.black)
    }
}

/// Pinch or double-tap to zoom. The overlay is drawn over the picture at every zoom, given the picture's own size.
struct ZoomablePhoto<Overlay: View>: View {
    let url: URL
    let label: String
    @Binding var zoomed: Bool
    @ViewBuilder let overlay: (CGSize) -> Overlay
    @State private var loaded: UIImage?
    private var image: UIImage? { loaded ?? MediaImage.ready(url) }
    @State private var zoom = 1.0
    @State private var zoomAtStart: Double?
    @State private var offset = CGPoint.zero
    @State private var position = ScrollPosition()

    var body: some View {
        GeometryReader { g in
            if let image, g.size.width > 0, g.size.height > 0 {
                let fit = min(g.size.width / image.size.width, g.size.height / image.size.height)
                let size = CGSize(width: image.size.width * fit * zoom, height: image.size.height * fit * zoom)
                ScrollView([.horizontal, .vertical]) {
                    Image(uiImage: image).resizable()
                        .accessibilityLabel(label)
                        .overlay { overlay(image.size) }
                        .frame(width: size.width, height: size.height)
                        .frame(minWidth: g.size.width, minHeight: g.size.height)
                        .contentShape(.rect)
                        .onTapGesture(count: 2) { at in
                            let target = zoom > 1 ? 1 : 2.5
                            setZoom(target, keeping: CGPoint(x: at.x - offset.x, y: at.y - offset.y), in: g.size)
                        }
                }
                .scrollPosition($position)
                .scrollIndicators(.hidden)
                .scrollDisabled(zoom <= 1)
                .onScrollGeometryChange(for: CGPoint.self) { $0.contentOffset } action: { offset = $1 }
                .simultaneousGesture(MagnifyGesture()
                    .onChanged { value in
                        let start = zoomAtStart ?? zoom
                        zoomAtStart = start
                        setZoom(min(5, max(1, start * value.magnification)), keeping: value.startLocation, in: g.size)
                    }
                    .onEnded { _ in zoomAtStart = nil })
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: url) { loaded = await MediaImage.load(url, maxPixels: 3000) }
    }

    /// Zooms so that whatever is under the fingers stays there.
    private func setZoom(_ target: Double, keeping spot: CGPoint, in frame: CGSize) {
        let change = target / zoom
        zoom = target
        zoomed = target > 1
        position.scrollTo(point: CGPoint(x: max(0, (offset.x + spot.x) * change - spot.x), y: max(0, (offset.y + spot.y) * change - spot.y)))
    }
}
