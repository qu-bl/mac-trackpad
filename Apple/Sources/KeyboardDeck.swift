import SwiftUI

/// All rectangles use the same full-window coordinates as the touch surfaces.
/// A division may be a zero-thickness line on a fully opened inner display.
struct KeyboardDeck: Equatable {
    enum Mode { case phone, tablet, stacked, sideBySide }
    let mode:Mode
    let keyboard:CGRect
    let pad:CGRect
    let divider:CGRect?
    var corner:CGFloat {mode == .tablet ? min(22,pad.height/6,pad.width/6):0}

    init(size:CGSize,safe:EdgeInsets,tablet:Bool,division:CGRect?=nil,
         cameraOnLeft:Bool?=nil,occlusions:[CGRect]=[]) {
        let width=max(0,size.width),height=max(0,size.height)
        let screen=CGRect(x:0,y:0,width:width,height:height)
        let safeBox=CGRect(x:safe.leading,y:safe.top,
                           width:max(0,width-safe.leading-safe.trailing),
                           height:max(0,height-safe.top-safe.bottom))
        let ratio=KeyboardPhotoMap.crop.height/KeyboardPhotoMap.crop.width
        func fitted(in box:CGRect,centered:Bool=false)->CGRect {
            guard !box.isNull,!box.isEmpty else{return .zero}
            let w=min(box.width,box.height/ratio),h=w*ratio
            return CGRect(x:box.midX-w/2,y:centered ? box.midY-h/2:box.minY,width:w,height:h)
        }
        if let fold=division,!fold.isNull {
            // Only an interior division separates the two panels. Never allocate
            // the blank part of the keyboard's panel to the trackpad.
            if fold.width>fold.height,fold.midY>0,fold.midY<height {
                mode = .stacked
                let top=CGRect(x:0,y:0,width:width,height:max(0,fold.minY))
                keyboard=fitted(in:top.intersection(safeBox),centered:true)
                pad=CGRect(x:0,y:fold.maxY,width:width,height:max(0,height-fold.maxY))
                divider=CGRect(x:0,y:fold.midY-0.5,width:width,height:1)
                return
            }
            if fold.height>fold.width,fold.midX>0,fold.midX<width {
                mode = .sideBySide
                let left=CGRect(x:0,y:0,width:max(0,fold.minX),height:height)
                keyboard=fitted(in:left.intersection(safeBox),centered:true)
                pad=CGRect(x:fold.maxX,y:0,width:max(0,width-fold.maxX),height:height)
                divider=CGRect(x:fold.midX-0.5,y:0,width:1,height:height)
                return
            }
        }
        divider=nil
        if tablet {
            mode = .tablet
            let gap=min(16,safeBox.height*0.02)
            let limit=CGRect(x:safeBox.minX,y:safeBox.minY+gap*0.5,width:safeBox.width,
                             height:safeBox.height*0.64)
            let keys=fitted(in:limit)
            keyboard=keys
            let y=keys.maxY+gap
            let h=max(0,safeBox.maxY-y-gap)
            // Grow the palm rests in landscape, retain a usable area in portrait.
            let w=min(safeBox.width*0.74,max(safeBox.width*0.50,h*1.62))
            pad=CGRect(x:safeBox.midX-w/2,y:y,width:w,height:h)
            return
        }
        mode = .phone
        var box=safeBox
        if width>height {
            let cutout=occlusions.first{!$0.isEmpty && $0.intersects(screen) && ($0.midX<width*0.2 || $0.midX>width*0.8)}
            let left=cutout.map{$0.midX<width/2} ?? cameraOnLeft
            let guardWidth=max(safe.leading,safe.trailing)
            let cornerMargin=min(8,guardWidth)
            var leading=left == false ? cornerMargin : safe.leading
            var trailing=left == true ? cornerMargin : safe.trailing
            if let cutout {
                if cutout.midX<width/2 {leading=max(leading,cutout.maxX+2)}
                else {trailing=max(trailing,width-cutout.minX+2)}
            }
            let top=max(safe.top,guardWidth>0 ? 10:0)
            box=CGRect(x:leading,y:top,width:max(0,width-leading-trailing),
                       height:max(0,height-top-safe.bottom))
        }
        keyboard=fitted(in:box)
        pad=CGRect(x:0,y:keyboard.maxY,width:width,height:max(0,height-keyboard.maxY))
    }
}

struct KeyboardDeckGuide:View {
    let deck:KeyboardDeck
    var body:some View {
        if deck.mode == .tablet {
            RoundedRectangle(cornerRadius:deck.corner,style:.circular)
                .strokeBorder(.white.opacity(0.42),lineWidth:1.5)
                .frame(width:deck.pad.width,height:deck.pad.height)
                .position(x:deck.pad.midX,y:deck.pad.midY)
        } else if let divider=deck.divider {
            Rectangle().fill(.white.opacity(0.30))
                .frame(width:divider.width,height:divider.height)
                .position(x:divider.midX,y:divider.midY)
        }
    }
}

#if os(iOS)
import UIKit

extension KeyboardDeck {
    @MainActor init(window:GeometryProxy,safe:EdgeInsets) {
        var fold:CGRect?
        var cutouts=[CGRect]()
        #if compiler(>=6.4)
        if #available(iOS 27.1,*) {
            fold=window.reservedRegions(kind:.division,options:.includeInactive).first?.frame
            cutouts=window.reservedRegions(kind:.occlusion).map(\.frame)
        }
        #endif
        var cameraLeft:Bool?
        if window.size.width>window.size.height,fold == nil,
           let scene=UIApplication.shared.connectedScenes.compactMap({$0 as? UIWindowScene})
             .first(where:{$0.activationState == .foregroundActive}) {
            let orientation:UIInterfaceOrientation
            if #available(iOS 26.0,*) {orientation=scene.effectiveGeometry.interfaceOrientation}
            else {orientation=scene.interfaceOrientation}
            if orientation.isLandscape {cameraLeft=orientation == .landscapeRight}
        }
        self.init(size:window.size,safe:safe,tablet:UIDevice.current.userInterfaceIdiom == .pad,
                  division:fold,cameraOnLeft:cameraLeft,occlusions:cutouts)
    }
}
#endif
