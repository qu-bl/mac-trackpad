import SwiftUI
import AppKit

// Render the production Mac photo view in memory without sending any events.
// Compare every pixel, including the gutters between adjacent keycaps.
@main @MainActor struct KeyboardMaskCheck {
    static let width=632,height=300
    static func pixels(_ pressed:Set<Int>,dismiss:Bool?=nil)->[UInt32] {
        let view=KeyboardProductPhoto(pressed:pressed,dismissPressed:dismiss).frame(width:316,height:150)
        let renderer=ImageRenderer(content:view)
        renderer.scale=2
        let image=renderer.cgImage!
        var data=[UInt32](repeating:0,count:width*height)
        data.withUnsafeMutableBytes { pixels in
            let context=CGContext(data:pixels.baseAddress,width:width,height:height,bitsPerComponent:8,
                bytesPerRow:width*4,space:CGColorSpaceCreateDeviceRGB(),
                bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image,in:CGRect(x:0,y:0,width:width,height:height))
        }
        return data
    }
    static func main() {
        #if PAD_APPLE_COMPANION || PAD_STORE_DISTRIBUTION
        precondition(KeyboardProductPhoto.cachedPhoto == nil)
        #else
        precondition(Bundle.main.url(forResource:"AppleMagicKeyboard-MXCK3",withExtension:"png") != nil)
        #if PHONE_ARTWORK
        precondition(KeyboardProductPhoto.cachedPhoto?.width==3808)
        #else
        precondition(KeyboardProductPhoto.cachedPhoto?.width==1142)
        #endif
        #endif
        let rest=pixels([])
        let crop=KeyboardPhotoMap.crop
        let scale=CGFloat(width)/crop.width,dy=(CGFloat(height)-crop.height*scale)/2
        let codes=PadKey.allowed.union([PadKey.globe.code])
        var regions=[Int:Set<Int>]()
        for id in codes {
            let f=id==PadKey.globe.code ? KeyboardPhotoMap.globe:KeyboardPhotoMap.key(id)!
            let rect=CGRect(x:(f.minX-crop.minX)*scale,y:(f.minY-crop.minY)*scale+dy,
                            width:f.width*scale,height:f.height*scale).insetBy(dx:-1,dy:-1)
            let pressed=pixels([id])
            let changed=Set(rest.indices.filter{rest[$0] != pressed[$0]})
            precondition(CGFloat(changed.count)>rect.width*rect.height*0.47,"Invisible cap \(id)")
            precondition(changed.allSatisfy{rect.contains(CGPoint(x:$0%width,y:$0/width))},"Leaking cap \(id)")
            regions[id]=changed
        }
        for chord:Set<Int> in [[55,56,8],[55,56],[55],[56,60,54,55],[125,126],codes] {
            let frame=pixels(chord)
            let changed=Set(rest.indices.filter{rest[$0] != frame[$0]})
            let union=chord.reduce(into:Set<Int>()){$0.formUnion(regions[$1]!)}
            precondition(changed==union,"Combination must only affect its own caps")
        }
        let phone=pixels([],dismiss:false),down=pixels([],dismiss:true)
        let hide=KeyboardPhotoMap.local(KeyboardPhotoMap.touchID,in:CGSize(width:CGFloat(width),height:crop.height*scale))
            .offsetBy(dx:0,dy:dy).insetBy(dx:-1,dy:-1)
        for (a,b) in [(rest,phone),(phone,down)] {
            let changes=rest.indices.filter{a[$0] != b[$0]}
            precondition(!changes.isEmpty && changes.allSatisfy{hide.contains(CGPoint(x:$0%width,y:$0/width))})
        }
        let combo:Set<Int>=[55,56,8,111,51]
        let macCombo=pixels(combo),phoneCombo=pixels(combo,dismiss:false)
        precondition(rest.indices.allSatisfy{hide.contains(CGPoint(x:$0%width,y:$0/width)) || macCombo[$0]==phoneCombo[$0]})
        print("PASS: Local hide control changes only the top-right key, including chords, F12 and Delete")
        print("PASS: SwiftUI rendered", codes.count, "independent masks and six combinations, no changes outside keys")
    }
}
