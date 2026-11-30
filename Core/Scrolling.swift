import AppKit
import SwiftUI
import ApplicationServices

enum Stitcher {
    // Compare reduced grayscale strips; reject ambiguous or weak matches instead of inventing continuity.
    static func gray(_ image:CGImage,width:Int = 96) -> (bytes:[UInt8],height:Int) {
        let h = max(1,Int(Double(image.height)*Double(width)/Double(image.width)))
        var bytes = [UInt8](repeating:0,count:width*h)
        bytes.withUnsafeMutableBytes { buffer in
            if let ctx = CGContext(data:buffer.baseAddress,width:width,height:h,bitsPerComponent:8,bytesPerRow:width,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) {ctx.interpolationQuality = .low;ctx.draw(image,in:CGRect(x:0,y:0,width:width,height:h))}
        }; return (bytes,h)
    }
    static func overlap(_ previous:CGImage,_ next:CGImage) -> Int? {
        guard previous.width == next.width,previous.height == next.height else {return nil}
        let a = gray(previous), b = gray(next); let w = 96,h = a.height
        guard h>24 else {return nil}
        var best = Double.infinity;var bestOverlap = 0;var second = Double.infinity
        // CGContext memory is top-down when interpreted as a CGImage; matching is validated with synthetic tests.
        for overlap in max(12,h/6)...max(12,h-8) {
            var sum = 0.0;var count = 0
            for y in stride(from:0,to:overlap,by:3) {for x in stride(from:8,to:w-8,by:3) {sum += Double(abs(Int(a.bytes[(h-overlap+y)*w+x])-Int(b.bytes[y*w+x])));count += 1}}
            let error = sum/Double(max(1,count))
            if error<best {second = best;best = error;bestOverlap = overlap} else {second = min(second,error)}
        }
        guard best<12, second-best>0.05 else {return nil}
        return Int(Double(bestOverlap)*Double(previous.height)/Double(h))
    }
    static func same(_ a:CGImage,_ b:CGImage) -> Bool { let x = gray(a),y = gray(b);guard x.bytes.count == y.bytes.count else{return false};return zip(x.bytes,y.bytes).reduce(0.0){$0+Double(abs(Int($1.0)-Int($1.1)))}/Double(x.bytes.count)<1.2 }
    static func append(_ image:CGImage,_ next:CGImage,overlap:Int) throws -> CGImage {
        let extra = next.height-overlap
        guard extra>0,overlap>=0,overlap<next.height,image.width == next.width else {throw SnapError(message:"Invalid overlap.")}
        let ctx = try ImageProcessor.context(width:image.width,height:image.height+extra)
        ctx.draw(image,in:CGRect(x:0,y:extra,width:image.width,height:image.height))
        guard let strip = next.cropping(to:CGRect(x:0,y:overlap,width:next.width,height:extra)) else {throw SnapError(message:"Cannot crop scroll frame.")}
        ctx.draw(strip,in:CGRect(x:0,y:0,width:next.width,height:extra));return ctx.makeImage()!
    }
}
@MainActor final class ScrollProgress:ObservableObject { @Published var frames = 1;@Published var status = "Capturing…";var add = false;var stop = false;var cancel = false }
struct ScrollProgressView:View {
    @ObservedObject var progress:ScrollProgress;let manual:Bool
    var body:some View {VStack(alignment:.leading,spacing:14) {Text("Scrolling Capture").font(.headline);Text("\(progress.frames) frames • \(progress.status)");if manual {Text("Scroll the selected content by about half a page, wait for it to settle, then add a frame.").font(.caption);Button("Add Frame") {progress.add = true}};HStack {Button("Cancel",role:.destructive) {progress.cancel = true};Spacer();Button("Stop & Keep") {progress.stop = true}}}.padding(20).frame(width:340)}
}
extension AppController {
    func scrolling(rect:CGRect,first:CGImage) async throws -> CGImage {
        let progress = ScrollProgress();let manual = settings.value.manualScroll || !AXIsProcessTrusted();stopScroll = false
        let panel = NSPanel(contentRect:CGRect(x:0,y:0,width:380,height:170),styleMask:[.titled,.nonactivatingPanel],backing:.buffered,defer:false);panel.level = .floating;panel.title = "Scrolling Capture";panel.contentView = NSHostingView(rootView:ScrollProgressView(progress:progress,manual:manual));panel.center();panel.orderFrontRegardless()
        defer {panel.orderOut(nil)}
        var stitched = first;var previous = first
        for frame in 2...max(2,settings.value.scrollLimit) {
            if progress.cancel {throw CancellationError()};if progress.stop || stopScroll {break}
            if manual {progress.status = "Waiting for manual scroll";progress.add = false;while !progress.add && !progress.stop && !progress.cancel && !stopScroll {try await Task.sleep(for:.milliseconds(100))};if progress.cancel {throw CancellationError()};if progress.stop || stopScroll {break}}
            else {
                guard let event = CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,wheel1:-Int32(rect.height*0.55),wheel2:0,wheel3:0) else {throw SnapError(message:"Cannot create scroll event. Use manual scrolling mode.")}
                event.location = CGPoint(x:rect.midX,y:rect.midY);event.post(tap:.cghidEventTap)
                try await Task.sleep(for:.milliseconds(650))
            }
            var next = try await capture.capture(rect)
            // Wait for two reasonably stable frames, bounded to avoid indefinite capture on animation.
            for _ in 0..<3 {try await Task.sleep(for:.milliseconds(200));let check = try await capture.capture(rect);if Stitcher.same(next,check) {next = check;break};next = check}
            if Stitcher.same(previous,next) {progress.status = "End reached";break}
            let a = previous,b = next
            guard let overlap = await Task.detached(priority:.userInitiated,operation:{Stitcher.overlap(a,b)}).value else {throw SnapError(message:"Scrolling overlap could not be matched reliably. Try manual mode, scroll less, and exclude sticky headers or animated content. The incomplete capture was discarded.")}
            let output = stitched
            stitched = try await Task.detached(priority:.userInitiated) {try Stitcher.append(output,b,overlap:overlap)}.value
            previous = next;progress.frames = frame;progress.status = "Capturing…"
            if stitched.height>30000 {break}
        }
        if progress.cancel {throw CancellationError()};return stitched
    }
}
