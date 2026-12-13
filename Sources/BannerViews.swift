import SwiftUI
import AppKit

struct CroppedImage: View {
    var data: Data?
    var crop: BannerCrop
    var body: some View {
        GeometryReader { g in
            if let image = LocalImage.display(data) {
                let scale = max(g.size.width/max(1,image.size.width),g.size.height/max(1,image.size.height))*crop.zoom
                let width = image.size.width*scale; let height = image.size.height*scale
                Image(nsImage:image).resizable().frame(width:width,height:height).offset(x:(g.size.width-width)*crop.x,y:(g.size.height-height)*crop.y)
            }
        }.clipped().allowsHitTesting(false)
        // Cropping clips pixels, not hit testing. Decorative oversized images must
        // never intercept controls above or below the visible banner.
    }
}
@MainActor
enum BannerPanSurfaceTracker {
    static var surfaces: [ObjectIdentifier: () -> (window: NSWindow?, rect: CGRect, active: Bool)] = [:]
    static func contains(_ event: NSEvent) -> Bool {
        let win = event.window ?? NSApp.keyWindow
        let pt = event.locationInWindow
        let optionHeld = event.modifierFlags.contains(.option)
        return surfaces.values.contains { provider in
            let info = provider()
            guard let w = info.window, w == win, (info.active || optionHeld) else { return false }
            return info.rect.contains(pt)
        }
    }
}

private func clampedBannerZoom(_ z: Double) -> Double { min(3.0, max(1.0, z)) }

private func bannerOverflowRange(imageData: Data?, canvasSize: CGSize, zoom: Double) -> (Double, Double) {
    guard let image = LocalImage.display(imageData) else {
        return (max(40.0, canvasSize.width * 0.5), max(40.0, canvasSize.height * 0.5))
    }
    let baseScale = max(canvasSize.width / max(1, image.size.width), canvasSize.height / max(1, image.size.height))
    let scaledW = image.size.width * baseScale * zoom
    let scaledH = image.size.height * baseScale * zoom
    return (max(40.0, scaledW - canvasSize.width), max(40.0, scaledH - canvasSize.height))
}

private func applyBannerPanDelta(_ crop: inout BannerCrop, dx: CGFloat, dy: CGFloat, from base: BannerCrop, imageData: Data?, canvasSize: CGSize) {
    let (ox, oy) = bannerOverflowRange(imageData: imageData, canvasSize: canvasSize, zoom: crop.zoom)
    crop.x = min(1.0, max(0.0, base.x - Double(dx) / ox))
    crop.y = min(1.0, max(0.0, base.y - Double(dy) / oy))
}

private struct BannerCropHUD: View {
    @Binding var crop: BannerCrop
    @Binding var showSliders: Bool
    var onReset: () -> Void
    var onDone: (() -> Void)? = nil
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 8) {
            if showSliders {
                VStack(spacing: 6) {
                    compactSlider(label: "H", value: $crop.x, range: 0...1)
                    compactSlider(label: "V", value: $crop.y, range: 0...1)
                    compactSlider(label: "Z", value: $crop.zoom, range: 1...3)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(bannerControls.opacity(colorScheme == .dark ? 0.78 : 0.90), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(bannerInk.opacity(0.12)))
                .frame(maxWidth: 310)
            }
            HStack(spacing: 8) {
                Button { crop.zoom = clampedBannerZoom(crop.zoom - 0.15) } label: { Image(systemName: "minus") }
                    .buttonStyle(.plain).disabled(crop.zoom <= 1.001)
                Text(String(format: "%.1f×", crop.zoom)).font(.system(size: 11, weight: .semibold)).monospacedDigit().frame(minWidth: 32)
                Button { crop.zoom = clampedBannerZoom(crop.zoom + 0.15) } label: { Image(systemName: "plus") }
                    .buttonStyle(.plain).disabled(crop.zoom >= 2.999)
                Divider().frame(height: 12).opacity(0.35)
                Button("Reset", action: onReset).buttonStyle(.plain).lineLimit(1)
                Divider().frame(height: 12).opacity(0.35)
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { showSliders.toggle() }
                } label: {
                    Label(showSliders ? "Hide" : "Adjust", systemImage: "slider.horizontal.3").lineLimit(1)
                }.buttonStyle(.plain).foregroundStyle(showSliders ? gold : bannerInk)
                if let onDone {
                    Divider().frame(height: 12).opacity(0.35)
                    Button("Done", action: onDone).buttonStyle(.plain).foregroundStyle(gold).lineLimit(1)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .font(.system(size: 11, weight: .medium)).foregroundStyle(bannerInk.opacity(0.94))
            .padding(.horizontal, 11).padding(.vertical, 6)
            .background(bannerControls.opacity(colorScheme == .dark ? 0.78 : 0.90), in: Capsule())
            .overlay(Capsule().stroke(bannerInk.opacity(0.12)))
        }
    }

    private func compactSlider(label: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 10, weight: .bold)).foregroundStyle(bannerInk.opacity(0.75)).frame(width: 14, alignment: .leading)
            Slider(value: value, in: range).controlSize(.mini)
        }
    }
}

private struct BannerCropTouchpadSurface: NSViewRepresentable {
    var active: Bool
    var onScroll: (CGFloat, CGFloat) -> Void
    var onMagnify: (CGFloat) -> Void
    var onOptionInteraction: (() -> Void)? = nil

    func makeNSView(context: Context) -> SurfaceView {
        let view = SurfaceView()
        view.active = active
        view.onScroll = onScroll
        view.onMagnify = onMagnify
        view.onOptionInteraction = onOptionInteraction
        return view
    }

    func updateNSView(_ view: SurfaceView, context: Context) {
        view.active = active
        view.onScroll = onScroll
        view.onMagnify = onMagnify
        view.onOptionInteraction = onOptionInteraction
    }

    final class SurfaceView: NSView {
        var active = false
        var onScroll: ((CGFloat, CGFloat) -> Void)?
        var onMagnify: ((CGFloat) -> Void)?
        var onOptionInteraction: (() -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let key = ObjectIdentifier(self)
            if window != nil {
                BannerPanSurfaceTracker.surfaces[key] = { [weak self] in
                    guard let self else { return (nil, .zero, false) }
                    return (self.window, self.convert(self.bounds, to: nil), self.active)
                }
                startMonitor()
            } else {
                BannerPanSurfaceTracker.surfaces.removeValue(forKey: key)
                stopMonitor()
            }
        }

        deinit {
            let key = ObjectIdentifier(self)
            Task { @MainActor in BannerPanSurfaceTracker.surfaces.removeValue(forKey: key) }
            if let monitor { NSEvent.removeMonitor(monitor) }
        }

        private func startMonitor() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] event in
                guard let self, let win = self.window, event.window == win else { return event }
                let optionHeld = event.modifierFlags.contains(.option)
                guard self.active || optionHeld else { return event }
                let rect = self.convert(self.bounds, to: nil)
                guard rect.contains(event.locationInWindow) else { return event }
                if !self.active && optionHeld { self.onOptionInteraction?() }
                if event.type == .magnify {
                    self.onMagnify?(event.magnification)
                    return nil
                }
                if event.type == .scrollWheel, event.hasPreciseScrollingDeltas {
                    self.onScroll?(event.scrollingDeltaX, event.scrollingDeltaY)
                    return nil
                }
                return event
            }
        }

        private func stopMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        }
    }
}

private struct InlineBannerGestureLayer: View {
    @Binding var crop: BannerCrop
    var imageData: Data?
    var canvasSize: CGSize
    var isActive: Bool
    var onOptionActivate: () -> Void
    @State private var dragStartCrop: BannerCrop?
    @State private var pinchStartZoom: Double?

    var body: some View {
        Group {
            if isActive {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { val in
                                if dragStartCrop == nil { dragStartCrop = crop }
                                applyBannerPanDelta(&crop, dx: val.translation.width, dy: val.translation.height, from: dragStartCrop ?? crop, imageData: imageData, canvasSize: canvasSize)
                            }
                            .onEnded { _ in dragStartCrop = nil }
                    )
                    .gesture(
                        MagnificationGesture()
                            .onChanged { scale in
                                if pinchStartZoom == nil { pinchStartZoom = crop.zoom }
                                crop.zoom = clampedBannerZoom((pinchStartZoom ?? 1.0) * scale)
                            }
                            .onEnded { _ in pinchStartZoom = nil }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.easeOut(duration: 0.16)) { crop = BannerCrop() }
                    }
            }
        }
        .background(
            BannerCropTouchpadSurface(
                active: isActive,
                onScroll: { dx, dy in
                    applyBannerPanDelta(&crop, dx: dx, dy: dy, from: crop, imageData: imageData, canvasSize: canvasSize)
                },
                onMagnify: { delta in
                    crop.zoom = clampedBannerZoom(crop.zoom * (1.0 + Double(delta)))
                },
                onOptionInteraction: onOptionActivate
            )
        )
    }
}

struct CharacterBanner: View {
    @Binding var hero: Hero
    @Binding var expanded: Bool
    var previewAspectRatio: CGFloat
    var edit: ()->Void
    var more: AnyView
    var levelUp:(()->Void)? = nil
    var resetSize:(()->Void)? = nil
    @State var cropping = false
    @State private var inlineFraming = false
    @State private var showInlineSliders = false
    @State private var bannerHovered = false
    @State private var canvasSize: CGSize = CGSize(width: 600, height: 220)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    private var cropBinding: Binding<BannerCrop> {
        Binding(get: { hero.bannerCrop ?? BannerCrop() }, set: { hero.bannerCrop = $0 })
    }
    var body: some View {
        ZStack(alignment:.bottomLeading) {
            Rectangle().fill(surface.gradient)
            CroppedImage(data:hero.portrait,crop:hero.bannerCrop ?? BannerCrop())
            BannerImageOverlay()
            HStack(alignment:.bottom) {
                VStack(alignment:.leading,spacing:8) {
                    Text(hero.name).font(.system(size:27,weight:.semibold)).foregroundStyle(bannerInk).lineLimit(1).minimumScaleFactor(0.65)
                    Text("\(hero.ancestry) · \(hero.characterClass) · Level \(hero.level)").font(.system(size:12)).foregroundStyle(bannerInk.opacity(0.8)).lineLimit(1)
                    if !hero.canAct { Label("Actions unavailable · active condition",systemImage:"exclamationmark.circle").font(.caption).foregroundStyle(gold) }
                }
                Spacer()
            }.padding(20).opacity(inlineFraming ? 0.55 : 1.0)
        }
        .overlay {
            if hero.portrait != nil {
                GeometryReader { geo in
                    InlineBannerGestureLayer(crop: cropBinding, imageData: hero.portrait, canvasSize: canvasSize, isActive: inlineFraming) {
                        withAnimation(.easeInOut(duration: 0.14)) { inlineFraming = true }
                    }
                    .onAppear { canvasSize = geo.size }
                    .onChange(of: geo.size) { _, next in canvasSize = next }
                }
            }
        }
        .overlay(alignment:.bottom) {
            if inlineFraming {
                BannerCropHUD(crop: cropBinding, showSliders: $showInlineSliders, onReset: { hero.bannerCrop = nil }) {
                    withAnimation(.easeInOut(duration: 0.16)) { inlineFraming = false; showInlineSliders = false }
                }
                .padding(.bottom, 10)
            }
        }
        .overlay(alignment:.topTrailing) {
            HStack(spacing:4) {
                Button(action:edit) { Label("Edit",systemImage:"pencil").padding(.horizontal,10).frame(height:30) }.buttonStyle(.plain)
                Button {
                    withAnimation(reduceMotion ? nil:.easeInOut(duration:0.2)) { expanded.toggle() }
                } label: { Image(systemName:expanded ? "arrow.down.right.and.arrow.up.left":"arrow.up.left.and.arrow.down.right").frame(width:30,height:30) }
                    .buttonStyle(.plain).contextMenu {
                        Button("Expanded") { expanded=true };Button("Compact") { expanded=false }
                        if let resetSize { Divider();Button("Use page default",action:resetSize) }
                    }.help(expanded ? "Compact banner":"Expand banner").accessibilityLabel(expanded ? "Compact banner":"Expand banner")
                Menu {
                    if let levelUp { Button("Level up…",systemImage:"arrow.up",action:levelUp).disabled(hero.level >= 20) }
                    if hero.portrait != nil {
                        Button(inlineFraming ? "Done inline framing" : "Frame inline on banner", systemImage: "hand.draw") {
                            withAnimation(.easeInOut(duration: 0.16)) { inlineFraming.toggle(); showInlineSliders = false }
                        }
                    }
                    Button("Frame banner…",systemImage:"crop") { cropping = true }
                    Divider()
                    more
                } label: { Image(systemName:"ellipsis").frame(width:30,height:30) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(bannerInk)
                    .help("Character actions").accessibilityLabel("Character actions")
            }.font(.system(size:12,weight:.medium)).foregroundStyle(bannerInk.opacity(0.9))
                .padding(5).background(bannerControls.opacity(colorScheme == .dark ? 0.85:0.96),in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).stroke(bannerInk.opacity(0.08))).padding(12)
                .opacity(bannerHovered || inlineFraming ? 1.0 : 0.34)
                .animation(.easeInOut(duration: 0.18), value: bannerHovered || inlineFraming)
        }
        .onHover { bannerHovered = $0 }
        .clipShape(RoundedRectangle(cornerRadius:12)).overlay(RoundedRectangle(cornerRadius:12).stroke(inlineFraming ? gold.opacity(0.45) : bannerInk.opacity(0.08), lineWidth: inlineFraming ? 1.5 : 1))
        .sheet(isPresented:$cropping) { BannerEditor(hero:$hero,previewAspectRatio:previewAspectRatio) }
    }
}
struct BannerEditor: View {
    @Binding var hero: Hero
    var previewAspectRatio: CGFloat
    @Environment(\.dismiss) var dismiss
    var body: some View {
        InteractiveBannerCropSheet(
            title:"Banner framing",
            imageData:hero.portrait,
            initialCrop:hero.bannerCrop ?? BannerCrop(),
            previewAspectRatio:previewAspectRatio,
            fixedSize:nil,
            emptyHint:"Add a character image in Edit → Portrait to create a banner.",
            footerNote:"Framing is saved separately. Your full image remains available.",
            onApply:{ hero.bannerCrop = $0; dismiss() },
            onCancel:{ dismiss() }
        )
    }
}

struct CreatureBanner:View {
    @Binding var creature:Creature
    var height:CGFloat=250
    var showsName=true
    var edit:()->Void
    var remove:()->Void
    @State private var framing = false
    @State private var inlineFraming = false
    @State private var showInlineSliders = false
    @State private var bannerHovered = false
    @State private var canvasSize: CGSize = CGSize(width: 600, height: 140)
    private var cropBinding: Binding<BannerCrop> {
        Binding(get: { creature.bannerCrop ?? BannerCrop() }, set: { creature.bannerCrop = $0 })
    }
    var body:some View {
        ZStack(alignment:.bottomLeading) {
            Rectangle().fill(sky.opacity(0.08).gradient)
            CroppedImage(data:creature.image,crop:creature.bannerCrop ?? BannerCrop())
            BannerImageOverlay(leadingOpacity:0.8,centerOpacity:0.12,bottomOpacity:0.65)
            HStack(alignment:.bottom) {
                VStack(alignment:.leading,spacing:7) {
                    if showsName { Text(creature.name).font(.system(size:24,weight:.semibold)).foregroundStyle(bannerInk) }
                    Text(creature.type.isEmpty ? "Custom creature":creature.type).font(.caption).foregroundStyle(bannerInk.opacity(0.8))
                    HStack(spacing:14) { Label("AC \(creature.ac)",systemImage:"shield"); Label("\(creature.speed) ft",systemImage:"figure.walk") }.font(.system(size:11)).foregroundStyle(sky)
                }.opacity(inlineFraming ? 0.55 : 1.0)
                Spacer()
                HStack(spacing:8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { inlineFraming.toggle(); showInlineSliders = false }
                    } label: { Image(systemName: inlineFraming ? "checkmark.circle.fill" : "crop") }
                        .foregroundStyle(inlineFraming ? gold : bannerInk)
                        .help(inlineFraming ? "Done framing banner" : "Frame creature banner inline (or hold ⌥ while panning/pinching)")
                    Button("Edit",action:edit)
                    Menu {
                        Button("Frame in window…", systemImage: "crop") { framing = true }
                        CreatureLayoutPicker(creature:$creature)
                        Divider()
                        Button("Remove creature",role:.destructive,action:remove)
                    } label: { Image(systemName:"ellipsis") }.menuStyle(.borderlessButton).frame(width:20)
                }
                .opacity(bannerHovered || inlineFraming ? 1.0 : 0.34)
                .animation(.easeInOut(duration: 0.18), value: bannerHovered || inlineFraming)
            }.padding(18)
        }
        .frame(height:height)
        .overlay {
            if creature.image != nil {
                GeometryReader { geo in
                    InlineBannerGestureLayer(crop: cropBinding, imageData: creature.image, canvasSize: canvasSize, isActive: inlineFraming) {
                        withAnimation(.easeInOut(duration: 0.14)) { inlineFraming = true }
                    }
                    .onAppear { canvasSize = geo.size }
                    .onChange(of: geo.size) { _, next in canvasSize = next }
                }
            }
        }
        .overlay(alignment:.bottom) {
            if inlineFraming {
                BannerCropHUD(crop: cropBinding, showSliders: $showInlineSliders, onReset: { creature.bannerCrop = nil }) {
                    withAnimation(.easeInOut(duration: 0.16)) { inlineFraming = false; showInlineSliders = false }
                }
                .padding(.bottom, 8)
            }
        }
        .onHover { bannerHovered = $0 }
        .contentShape(Rectangle())
        .clipShape(RoundedRectangle(cornerRadius:10))
        .overlay(RoundedRectangle(cornerRadius:10).stroke(inlineFraming ? gold.opacity(0.45) : .clear, lineWidth: 1.5))
        .sheet(isPresented:$framing) { CreatureBannerEditor(creature:$creature) }
    }
}
struct CreatureBannerEditor:View {
    @Binding var creature:Creature
    @Environment(\.dismiss) private var dismiss
    private var previewSize: CGSize {
        let isBanner = creature.imageLayout == nil || creature.imageLayout == .banner
        return CGSize(width:isBanner ? 600 : 180,height:250)
    }
    var body:some View {
        InteractiveBannerCropSheet(
            title:"\(creature.name) · image framing",
            imageData:creature.image,
            initialCrop:creature.bannerCrop ?? BannerCrop(),
            previewAspectRatio:nil,
            fixedSize:previewSize,
            emptyHint:"Add an image in the creature editor.",
            footerNote:nil,
            onApply:{ creature.bannerCrop = $0; dismiss() },
            onCancel:{ dismiss() }
        )
    }
}

private struct InteractiveBannerCropSheet: View {
    var title: String
    var imageData: Data?
    @State var crop: BannerCrop
    var previewAspectRatio: CGFloat?
    var fixedSize: CGSize?
    var emptyHint: String
    var footerNote: String?
    var onApply: (BannerCrop) -> Void
    var onCancel: () -> Void

    @State private var showSliders = false
    @State private var dragStartCrop: BannerCrop?
    @State private var pinchStartZoom: Double?
    @State private var canvasSize: CGSize = CGSize(width:600,height:200)

    init(title:String,imageData:Data?,initialCrop:BannerCrop,previewAspectRatio:CGFloat?,fixedSize:CGSize?,emptyHint:String,footerNote:String?,onApply:@escaping (BannerCrop)->Void,onCancel:@escaping ()->Void) {
        self.title = title; self.imageData = imageData; _crop = State(initialValue:initialCrop)
        self.previewAspectRatio = previewAspectRatio; self.fixedSize = fixedSize
        self.emptyHint = emptyHint; self.footerNote = footerNote
        self.onApply = onApply; self.onCancel = onCancel
    }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text("Drag or two-finger scroll to pan · Pinch to zoom").font(.caption2).foregroundStyle(.secondary)
            }
            CroppedImage(data:imageData,crop:crop)
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .background(surface)
                .overlay(
                    GeometryReader { geo in
                        BannerCropTouchpadSurface(
                            active: true,
                            onScroll: { dx, dy in
                                applyBannerPanDelta(&crop, dx: dx, dy: dy, from: crop, imageData: imageData, canvasSize: canvasSize)
                            },
                            onMagnify: { delta in
                                crop.zoom = clampedBannerZoom(crop.zoom * (1.0 + Double(delta)))
                            }
                        )
                        .onAppear { canvasSize = geo.size }
                        .onChange(of:geo.size) { _,next in canvasSize = next }
                    }
                )
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance:1)
                        .onChanged { val in
                            if dragStartCrop == nil { dragStartCrop = crop }
                            applyBannerPanDelta(&crop, dx: val.translation.width, dy: val.translation.height, from: dragStartCrop ?? crop, imageData: imageData, canvasSize: canvasSize)
                        }
                        .onEnded { _ in dragStartCrop = nil }
                )
                .gesture(
                    MagnificationGesture()
                        .onChanged { scale in
                            if pinchStartZoom == nil { pinchStartZoom = crop.zoom }
                            crop.zoom = clampedBannerZoom((pinchStartZoom ?? 1) * scale)
                        }
                        .onEnded { _ in pinchStartZoom = nil }
                )
                .onTapGesture(count:2) {
                    withAnimation(.easeOut(duration:0.18)) { crop = BannerCrop() }
                }
                .modifier(PreviewFrameModifier(aspectRatio:previewAspectRatio,fixedSize:fixedSize))
                .clipShape(RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).stroke(ink.opacity(0.10)))
                .frame(maxWidth:.infinity)

            BannerCropHUD(crop: $crop, showSliders: $showSliders, onReset: { crop = BannerCrop() })
                .frame(maxWidth: .infinity)

            if imageData == nil {
                Text(emptyHint).font(.caption).foregroundStyle(.secondary)
            } else if let footerNote {
                Text(footerNote).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("Reset framing") { crop = BannerCrop() }
                Spacer()
                Button("Cancel",action:onCancel)
                Button("Apply banner") { onApply(crop) }.buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width:650)
        .tint(accent)
    }
}

private struct PreviewFrameModifier: ViewModifier {
    var aspectRatio: CGFloat?
    var fixedSize: CGSize?
    func body(content:Content) -> some View {
        if let fixedSize {
            content.frame(width:fixedSize.width,height:fixedSize.height)
        } else if let aspectRatio {
            content.aspectRatio(aspectRatio,contentMode:.fit)
        } else {
            content
        }
    }
}

struct CreatureLayoutPicker:View {
    @Binding var creature:Creature
    var body:some View { Picker("Image layout",selection:Binding(get:{ creature.imageLayout ?? .banner },set:{ creature.imageLayout=$0 })) { ForEach(CreatureImageLayout.allCases,id:\.self) { Text($0.rawValue).tag($0) } } }
}
struct CreatureCompactHeader:View {
    @Binding var creature:Creature
    var showsName=true
    var edit:()->Void
    var remove:()->Void
    @State private var framing=false
    var body:some View {
        HStack(alignment:.top) { VStack(alignment:.leading,spacing:5) { if showsName { Text(creature.name).font(.title2.bold()) };Text(creature.type).font(.caption).foregroundStyle(.secondary);HStack { Label("AC \(creature.ac)",systemImage:"shield");Label("\(creature.speed) ft",systemImage:"figure.walk") }.font(.caption).foregroundStyle(sky) };Spacer();Button { framing=true } label: { Image(systemName:"crop") };Button("Edit",action:edit);Menu { CreatureLayoutPicker(creature:$creature);Button("Remove creature",role:.destructive,action:remove) } label: { Image(systemName:"ellipsis") }.menuStyle(.borderlessButton).frame(width:20) }.sheet(isPresented:$framing) { CreatureBannerEditor(creature:$creature) }
    }
}
