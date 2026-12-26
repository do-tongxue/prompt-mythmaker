import AppKit

/// Offscreen animation study using the same text layout, avatar and motion paths as the app.
/// Place Avatar.png next to this test executable and pass a directory for the frame sequence.
@main enum SampleMotion {
    static func main() throws {
        let output = URL(fileURLWithPath:CommandLine.arguments[1])
        let root = FlippedView(frame:NSRect(x:0,y:0,width:728,height:250))
        let wave = WidgetButton(.mic,"")
        let copy = WidgetButton(.copy,"","square.on.square")
        let ref = WidgetButton(.source,"参考 ···")
        let muse = MuseButton(frame:NSRect(x:634,y:-3,width:94,height:94))
        let card = ResultBackground(frame:NSRect(x:0,y:89,width:728,height:161))
        wave.frame = NSRect(x:15,y:27.5,width:39,height:34)
        copy.frame = NSRect(x:662,y:198,width:38,height:38)
        ref.frame = NSRect(x:12,y:203,width:72,height:38)
        let line = "导出 WAV 时又闪退了，麻烦帮我修复一下吧。"
        let input = NSTextView(frame:NSRect(x:56,y:32.5,width:572,height:24))
        let body = NSTextView(frame:NSRect(x:27,y:110,width:674,height:81))
        for text in [input,body] {
            text.drawsBackground = false
            text.textContainer?.lineFragmentPadding = 0
            text.textContainer?.containerSize = NSSize(width:text.bounds.width,height:1000)
            text.textContainerInset = .zero
        }
        input.textStorage?.setAttributedString(Design.label(line,size:17,weight:.regular,color:.glassText))
        let result = OfflineTranslator.translate(line)
        body.textStorage?.setAttributedString(Design.formatPrompt(result.prompt, references: result.referenceIDs))
        let flow = WordFlow(frame:root.bounds)
        flow.inputCenterY = 44.5
        for view in [card,wave,copy,ref,muse,input,body,flow] as [NSView] {
            root.addSubview(view)
        }
        func play(_ state:WordFlow.Phase) {
            flow.start(state,text:state == .eating ? input : body,muse:muse,boundary:89) {}
        }
        play(.eating)
        let release = flow.duration
        flow.stop()
        var phase: WordFlow.Phase?
        for frame in 0..<111 {
            try autoreleasepool {
                let t = CGFloat(frame)/25 - 0.64
                let ready = t >= release
                muse.canSend = !ready
                muse.busy = t>=0 && !ready
                wave.isEnabled = !muse.busy
                if t >= 0 && phase == nil { play(.eating); phase = .eating }
                if ready && phase == .eating { play(.returning); phase = .returning }
                if flow.isAnimating {
                    let elapsed = ready ? t-release : t
                    if ready && elapsed >= flow.duration { flow.stop() }
                    else { flow.tick(elapsed) }
                }
                let ctx = CGContext(data:nil,width:1600,height:644,bitsPerComponent:8,bytesPerRow:0,
                    space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
                ctx.translateBy(x:0,y:644)
                ctx.scaleBy(x:2,y:-2)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext:ctx,flipped:true)
                NSColor(rgb:0x875043).setFill()
                NSRect(x:0,y:0,width:800,height:322).fill()
                ctx.translateBy(x:36,y:36)
                func draw(_ view:NSView) {
                    ctx.saveGState()
                    ctx.translateBy(x:view.frame.minX,y:view.frame.minY)
                    ctx.clip(to:view.bounds)
                    view.draw(view.bounds)
                    ctx.restoreGState()
                }
                let frameRect = NSRect(x:0,y:0,width:728,height:ready ? 250 : 89)
                let shape = NSBezierPath(roundedRect:frameRect,xRadius:23,yRadius:23)
                ctx.saveGState()
                ctx.setShadow(offset:CGSize(width:0,height:8),blur:30,color:NSColor.black.withAlphaComponent(0.22).cgColor)
                NSColor.charcoal.setFill()
                shape.fill()
                ctx.restoreGState()
                shape.addClip()
                NSGradient(starting: .charcoal, ending: NSColor(rgb:0x75462f))?.draw(in:shape, angle:0)
                draw(wave); draw(muse)
                if ready {
                    draw(card); draw(copy); draw(ref)
                    Design.label("再来一句…",size:17,weight:.regular,color:.glassMuted).draw(at:NSPoint(x:56,y:32.5))
                }
                if flow.isAnimating { draw(flow) }
                else {
                    let settledText = ready ? body : input
                    if let layout = settledText.layoutManager {
                        layout.drawGlyphs(forGlyphRange:NSRange(location:0,length:layout.numberOfGlyphs),at:settledText.frame.origin)
                    }
                }
                NSGraphicsContext.restoreGraphicsState()
                let pixel = NSBitmapImageRep(cgImage:ctx.makeImage()!)
                try pixel.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(String(format:"frame-%03d.png",frame)))
            }
        }
        flow.stop()
    }
}
