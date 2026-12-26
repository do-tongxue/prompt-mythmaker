import AppKit
import QuartzCore

struct PotatoPose {
    var squash: CGFloat = 0
    var lift: CGFloat = 0
    var mouthScale: CGFloat = 1
}

/// The portrait and the point where words enter it use the same image coordinates.
final class MuseButton: NSButton {
    var busy = false { didSet { needsDisplay = true } }
    var canSend = false { didSet { needsDisplay = true } }
    var pose = PotatoPose() { didSet { needsDisplay = true } }
    private var hovered = false
    private var tracking: NSTrackingArea?
    private let mouthCenter = CGPoint(x:0.489,y:0.564)
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame:frame)
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .exterior
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect],owner:self)
        tracking = t
        addTrackingArea(t)
        super.updateTrackingAreas()
    }
    override func resetCursorRects() { addCursorRect(bounds,cursor:.pointingHand) }
    override func mouseEntered(with event:NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event:NSEvent) { hovered = false; needsDisplay = true }
    private var art: NSRect {
        let interaction: CGFloat = Design.reduced ? 0 : ((hovered && canSend && !busy ? -2 : 0) + (isHighlighted ? 2 : 0))
        let size = min(94, bounds.width, bounds.height)
        let width = size * (1 + 0.14 * pose.squash)
        let height = size * (1 - 0.17 * pose.squash)
        let sole: CGFloat = 0.91
        let baseY = bounds.midY + size*(sole-0.5) - 2 + interaction - pose.lift
        return NSRect(x:bounds.midX-width/2,y:baseY-height*sole,width:width,height:height)
    }
    var mouth: CGPoint {
        let rect = art
        return CGPoint(x:rect.minX + rect.width*mouthCenter.x,y:rect.minY + rect.height*mouthCenter.y)
    }

    private func drawPortrait(in rect:NSRect) {
        let portrait = Design.portrait
        guard abs(pose.mouthScale-1) > 0.01, let context = NSGraphicsContext.current?.cgContext else {
            portrait.draw(in:rect,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
            return
        }

        // Stretch the painted mouth vertically around the glyph anchor. The head and feet
        // bands share its edges, so the original texture stays continuous through each bite.
        let source: [CGFloat] = [0,0.487,0.644,1]
        let center = mouthCenter.y
        let upper = center + (source[1]-center)*pose.mouthScale
        let lower = center + (source[2]-center)*pose.mouthScale
        let target = [0,upper,lower,1]
        for index in 0..<3 {
            let top = rect.minY + rect.height*target[index]
            let height = rect.height*(target[index+1]-target[index])
            // Snap the shared edges before scaling and clipping. Fractional clips can leave
            // a translucent line where two otherwise adjacent strips meet.
            let device = context.convertToDeviceSpace(CGRect(x:rect.minX,y:top,width:rect.width,height:height)).standardized
            let pixelTop = device.minY.rounded()
            let pixelHeight = device.maxY.rounded() - pixelTop
            let band = context.convertToUserSpace(CGRect(x:device.minX,y:pixelTop,width:device.width,height:pixelHeight)).standardized
            let imageHeight = band.height/(source[index+1]-source[index])
            let imageFrame = NSRect(x:rect.minX,y:band.minY-imageHeight*source[index],
                                    width:rect.width,height:imageHeight)
            context.saveGState()
            context.clip(to:band)
            portrait.draw(in:imageFrame,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
            context.restoreGState()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let portrait = art
        if abs(pose.squash) > 0.02 || abs(pose.mouthScale-1) > 0.02 {
            let center = CGPoint(x:portrait.midX,y:portrait.midY+4)
            NSGradient(starting:NSColor.coral.withAlphaComponent(0.24),ending:NSColor.coral.withAlphaComponent(0))?
                .draw(fromCenter:center,radius:16,toCenter:center,radius:45,options:.drawsBeforeStartingLocation)
        }
        drawPortrait(in:portrait)
    }
}

private func dot(_ center: CGPoint, diameter: CGFloat, color: NSColor) {
    color.setFill()
    NSBezierPath(ovalIn:NSRect(x:center.x-diameter/2,y:center.y-diameter/2,width:diameter,height:diameter)).fill()
}

/// Use the text system's own glyphs and final line breaks, including IME text, ligatures and emoji.
final class WordFlow: FlippedView {
    enum Phase { case eating, thinking, returning }
    private struct Piece {
        let range: NSRange
        let center: CGPoint
        let row: Int
        let fraction: CGFloat
    }
    private weak var muse: MuseButton?
    private weak var manager: NSLayoutManager?
    private var pieces: [Piece] = []
    private var phase: Phase = .thinking
    private var start: CFTimeInterval = 0
    private var elapsed: CGFloat = 0
    private var timer: Timer?
    private var onEnd: (() -> Void)?
    private var inset = CGPoint.zero
    private var limitY: CGFloat = 0
    var inputCenterY: CGFloat?
    private var textBand: NSRect = .zero
    private var travel: CGFloat { phase == .eating ? 0.5 : 0.48 }
    private let chewBeat: CGFloat = 0.21
    private let launchDelay: CGFloat = 0.12
    private var rows: Int { (pieces.last?.row ?? 0)+1 }
    private var spread: CGFloat {
        let wanted = CGFloat(max(pieces.count-1,0))*0.038
        return min(phase == .eating ? 0.55 : 0.82,wanted)
    }
    private var glyphDuration: CGFloat { travel + spread }
    var duration: CGFloat {
        switch phase {
        case .eating: glyphDuration + 2*chewBeat
        case .thinking: .infinity
        case .returning: launchDelay + glyphDuration
        }
    }
    var isAnimating: Bool { !isHidden }
    override func hitTest(_ point:NSPoint) -> NSView? { nil }

    func stop() {
        timer?.invalidate()
        timer = nil
        onEnd = nil
        manager = nil
        pieces.removeAll()
        isHidden = true
        muse?.pose = PotatoPose()
    }

    func start(_ phase:Phase, text:NSTextView, muse:MuseButton, boundary:CGFloat, finish:@escaping ()->Void) {
        stop()
        self.phase = phase
        self.muse = muse
        limitY = boundary
        if phase != .thinking { mapGlyphs(text) }
        start = CACurrentMediaTime()
        onEnd = finish
        isHidden = false
        tick(0)
        if phase == .thinking && Design.reduced { return }
        let clock = Timer(timeInterval:1/60, repeats:true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let delta = CACurrentMediaTime()-self.start
            if self.phase != .thinking && delta >= self.duration {
                let done = self.onEnd
                self.stop()
                done?()
            } else {
                self.tick(delta)
            }
        }
        timer = clock
        RunLoop.main.add(clock,forMode:.common)
    }

    private func mapGlyphs(_ text: NSTextView) {
        guard let layout = text.layoutManager, let container = text.textContainer else { return }
        self.manager = layout
        layout.ensureLayout(for:container)
        inset = convert(text.textContainerOrigin,from:text)
        let clip = text.enclosingScrollView?.contentView
        textBand = clip.map { convert($0.bounds,from:$0) } ?? convert(text.bounds,from:text)
        let visible = textBand.offsetBy(dx:-inset.x,dy:-inset.y)
        let range = layout.glyphRange(forBoundingRect:visible,in:container)
        let group = max(1,Int(ceil(Double(range.length) / (phase == .eating ? 60 : 128))))
        layout.enumerateLineFragments(forGlyphRange:range) { _,_,_,line,_ in
            let part = NSIntersectionRange(line,range)
            let row = self.pieces.last.map { $0.row+1 } ?? 0
            var index = part.location
            while index < NSMaxRange(part) {
                let amount = min(group,NSMaxRange(part)-index)
                var chars = layout.characterRange(forGlyphRange:NSRange(location:index,length:amount),actualGlyphRange:nil)
                if NSMaxRange(chars) <= text.string.utf16.count {
                    chars = (text.string as NSString).rangeOfComposedCharacterSequences(for:chars)
                }
                let span = NSIntersectionRange(layout.glyphRange(forCharacterRange:chars,actualCharacterRange:nil),part)
                let box = layout.boundingRect(forGlyphRange:span,in:container)
                if box.width > 0, box.intersects(visible), span.length > 0 {
                    let fraction = CGFloat(index-part.location) / CGFloat(max(1,part.length-1))
                    self.pieces.append(Piece(range:span,center:CGPoint(x:box.midX+self.inset.x,y:box.midY+self.inset.y),
                                             row:row,fraction:fraction))
                }
                index = max(index+amount,NSMaxRange(span))
            }
        }
    }

    func tick(_ time:CGFloat) {
        elapsed = time
        muse?.pose = Design.reduced ? PotatoPose() : pose(at:time)
        needsDisplay = true
    }

    private func pose(at time:CGFloat) -> PotatoPose {
        switch phase {
        case .eating:
            if time >= glyphDuration { return chew(at:time-glyphDuration,strength:1) }
            let opening = ease(time/0.15) * ease((glyphDuration-time)/0.10)
            return PotatoPose(squash:-0.26*opening,lift:1.4*opening,mouthScale:1+0.24*opening)
        case .thinking:
            let cycle = time.truncatingRemainder(dividingBy:2*chewBeat+0.36)
            return chew(at:cycle,strength:0.50)
        case .returning:
            let afterLaunch = max(0,time-launchDelay)
            let brace = sin(.pi * min(1,time/launchDelay))
            let recoil = sin(.pi * min(1,afterLaunch/0.22))
            let burst = 1-ease(afterLaunch/0.26)
            let tail = 1-ease((afterLaunch-spread)/0.20)
            let opening = ease(time/launchDelay) * (0.82*burst + 0.18*tail)
            return PotatoPose(squash:0.54*brace-0.66*recoil,lift:4*recoil,
                              mouthScale:1-0.67*brace+0.40*opening)
        }
    }

    private func chew(at time:CGFloat,strength:CGFloat) -> PotatoPose {
        guard time < 2*chewBeat else { return PotatoPose() }
        let bite = (1-cos(2 * .pi * time/chewBeat))/2
        return PotatoPose(squash:strength*bite,lift:-1.4*strength*bite,mouthScale:1-0.87*strength*bite)
    }

    private func ease(_ progress:CGFloat) -> CGFloat {
        let t = min(1,max(0,progress))
        return t*t*(3-2*t)
    }

    override func draw(_ dirtyRect:NSRect) {
        if phase == .thinking {
            let y = inputCenterY ?? (limitY+29)/2
            for i in 0..<3 {
                let pulse = Design.reduced ? 0 : max(0,sin(elapsed*7 - CGFloat(i)*1.16))
                let center = CGPoint(x:58+CGFloat(i)*9,y:y-2*pulse)
                dot(center,diameter:3.6,color:.coral.withAlphaComponent(0.46+0.42*pulse))
            }
            return
        }
        guard let layout = manager, let muse else { return }
        let eating = phase == .eating
        let glyphTime = elapsed - (eating ? 0 : launchDelay)
        guard (0...glyphDuration).contains(glyphTime) else { return }
        let anchor = convert(muse.mouth,from:muse)
        for (i,piece) in pieces.enumerated() {
            // The edge nearest the mouth moves first. On the way out, lead with
            // the first word of each line, keeping completed rows clear of the stream.
            let order = eating ? 1-piece.fraction : piece.fraction
            let delay = spread * (CGFloat(piece.row)+order) / CGFloat(rows)
            let u = min(1,max(0,(glyphTime-delay)/travel))
            if eating && u>=1 || !eating && u<=0 { continue }
            let p = piece.center
            let s = eating ? u : 1-u
            let mouth = anchor
            let wave = sin(s * .pi)
            let progress = eating ? 0.35*s+0.65*s*s : pow(s,1.6)
            var x = p.x + (mouth.x-p.x)*progress
            let y: CGFloat
            if eating {
                y = p.y + (mouth.y-p.y)*progress - min(25,max(10,p.y-35)) * wave
            } else if piece.row == 0 {
                y = p.y + (mouth.y-p.y)*pow(s,4) + 3*wave
            } else {
                // Turn below the portrait before passing through earlier lines.
                let edge = bounds.maxX - 18
                let radius = min(22, max(0, edge-p.x))
                let drop = hypot(edge-mouth.x,p.y-radius-mouth.y)
                let turn = 1.7 * radius
                let track = drop + turn + edge-radius-p.x
                let d = (1-pow(1-u,1.6))*track
                if d < drop {
                    x = mouth.x + (edge-mouth.x)*d/drop
                    y = mouth.y + (p.y-radius-mouth.y)*d/drop
                } else if d < drop+turn {
                    let f = (d-drop)/turn
                    x = edge-radius*f*f
                    y = p.y-radius*(1-f)*(1-f)
                } else {
                    x = p.x + track-d
                    y = p.y
                }
            }
            let shrink = max(0,(s-0.25)/0.75)
            let size = eating ? 1-shrink*shrink*0.84 : 1-pow(shrink,0.72)*0.88
            let opacity = min(1,(1-s)*6)
            guard piece.range.upperBound <= layout.numberOfGlyphs else { return }
            NSGraphicsContext.saveGraphicsState()
            if let ctx = NSGraphicsContext.current?.cgContext {
                if !eating && u >= 1 { ctx.clip(to:textBand) }
                ctx.setAlpha(opacity)
                ctx.translateBy(x:x,y:y)
                ctx.rotate(by:wave*(eating ? -0.18 : 0.13))
                ctx.scaleBy(x:size,y:size)
                ctx.translateBy(x:-p.x,y:-p.y)
            }
            let lit = !eating && y < limitY+3
            if lit {
                layout.addTemporaryAttribute(.foregroundColor,value:NSColor(rgb:0xffcf92),forCharacterRange:layout.characterRange(forGlyphRange:piece.range,actualGlyphRange:nil))
            }
            layout.drawGlyphs(forGlyphRange:piece.range,at:inset)
            if lit {
                layout.removeTemporaryAttribute(.foregroundColor,forCharacterRange:layout.characterRange(forGlyphRange:piece.range,actualGlyphRange:nil))
            }
            NSGraphicsContext.restoreGraphicsState()
            if wave > 0.25 && i%8 == 0 {
                dot(CGPoint(x:x+6,y:y-7),diameter:1.8*wave,color:.coral.withAlphaComponent(0.34*wave))
            }
        }
        for i in 0..<3 {
            let f = (glyphTime*2.8 + CGFloat(i)/3).truncatingRemainder(dividingBy:1)
            let r = (eating ? 1-f : f)*24 + 5
            let a = (eating ? -0.44 : 0.85) + CGFloat(i)*0.19
            let p = CGPoint(x:anchor.x-cos(a)*r,y:anchor.y+sin(a)*r)
            let shimmer = sin(f * .pi)
            dot(p,diameter:2*shimmer,color:.coral.withAlphaComponent(0.52*shimmer))
        }
    }
}
