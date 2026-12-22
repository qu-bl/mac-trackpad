import SwiftUI

@main struct DeckCheck {
    static func main(){
        let portrait=CGSize(width:402,height:874),landscape=CGSize(width:874,height:402)
        let safe=EdgeInsets(top:62,leading:0,bottom:34,trailing:0)
        let outer=KeyboardDeck(size:portrait,safe:safe,tablet:false)
        precondition(outer.mode == .phone && outer.keyboard.minY==62 && outer.keyboard.width==402)
        precondition(outer.pad.minY==outer.keyboard.maxY && outer.pad.maxY==portrait.height)
        var layouts=[outer]
        for left in [true,false] {
            let side=EdgeInsets(top:0,leading:62,bottom:21,trailing:62)
            let deck=KeyboardDeck(size:landscape,safe:side,tablet:false,cameraOnLeft:left)
            precondition(deck.keyboard.width==804 && deck.keyboard.minX==(left ? 62:8))
            precondition(deck.pad.height>44)
            layouts.append(deck)
            let cutout=CGRect(x:left ? 0:812,y:145,width:62,height:112)
            let actual=KeyboardDeck(size:landscape,safe:side,tablet:false,cameraOnLeft:!left,occlusions:[cutout])
            precondition(actual.keyboard.width==802 && actual.keyboard.minX==(left ? 64:8))
            precondition(!actual.keyboard.intersects(cutout))
            layouts.append(actual)
        }
        for (w,h) in [(1024,768),(1194,834),(1366,1024),(820,1180),(744,1133),(480,720),(640,320)] {
            let size=CGSize(width:w,height:h)
            let iPad=KeyboardDeck(size:size,safe:EdgeInsets(top:24,leading:0,bottom:20,trailing:0),tablet:true)
            precondition(iPad.mode == .tablet && iPad.keyboard.minY<=32)
            precondition(iPad.pad.midX==size.width/2 && iPad.pad.minY>iPad.keyboard.maxY)
            precondition(iPad.pad.width<size.width*0.8 && iPad.pad.minX>0 && iPad.corner>0)
            precondition(!iPad.pad.contains(CGPoint(x:20,y:iPad.pad.midY)))
            layouts.append(iPad)
        }
        for thickness in [CGFloat(0),16,44] {
            let line=CGRect(x:0,y:364-thickness/2,width:820,height:thickness)
            let seam=CGRect(x:410-thickness/2,y:0,width:thickness,height:728)
            let size=CGSize(width:820,height:728)
            let stacked=KeyboardDeck(size:size,safe:EdgeInsets(),tablet:false,division:line)
            let split=KeyboardDeck(size:size,safe:EdgeInsets(),tablet:false,division:seam)
            precondition(stacked.mode == .stacked && stacked.pad.minY==line.maxY && stacked.pad.width==820)
            precondition(split.mode == .sideBySide && split.pad.minX==seam.maxX && split.pad.height==728)
            precondition(stacked.keyboard.maxY<=line.minY && split.keyboard.maxX<=seam.minX)
            precondition(!split.pad.contains(CGPoint(x:200,y:32)) && !stacked.pad.contains(CGPoint(x:40,y:1)))
            precondition(split.pad.maxX==820 && stacked.pad.maxY==728)
            layouts += [stacked,split]
        }
        for deck in layouts {
            let keys=deck.keyboard
            precondition(!keys.intersects(deck.pad) && deck.pad.height>0 && keys.width>0)
            for (key,rect) in KeyboardPhotoMap.targets {
                let local=KeyboardPhotoMap.local(rect,in:keys.size)
                let pt=CGPoint(x:local.midX,y:local.midY)
                precondition(KeyboardPhotoMap.hit(pt,size:keys.size)==key)
                precondition(!deck.pad.contains(CGPoint(x:pt.x+keys.minX,y:pt.y+keys.minY)))
            }
        }
        print("PASS: 77 keys in",layouts.count,"phone, iPad, flat Duo, bent Duo and cover layouts")
    }
}
