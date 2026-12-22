import Foundation

enum HostInputSource: Hashable { case appleCable, appleWireless, androidCable, androidWireless, harmonyCable, harmonyWireless }
struct InputArbiter {
    enum Decision: Equatable { case skip, send, resetThenSend }
    private(set) var dragOwner:HostInputSource?
    private(set) var lastSource:HostInputSource?
    mutating func decide(source:HostInputSource, kind:UInt8)->Decision {
        guard kind != 8 && kind != 9 else{return .skip}
        if let dragOwner,dragOwner != source{return .skip}
        // A completed tap is a new gesture. Recover a missing end-drag from
        // the same controller without disturbing a different device's drag.
        if dragOwner==source && (kind==5 || kind==6 || kind==15) {
            dragOwner=nil
            return .resetThenSend
        }
        if kind==4 || kind==7 {
            guard dragOwner==source else{return .skip}
            dragOwner=nil
            return .send
        }
        let changed=lastSource != nil && lastSource != source
        lastSource=source
        if kind==3{dragOwner=source}
        return changed ? .resetThenSend:.send
    }
    mutating func lost(_ source:HostInputSource)->Bool {
        let wasLast=lastSource==source
        if wasLast{lastSource=nil}
        if dragOwner==source{dragOwner=nil;return true}
        return wasLast && dragOwner==nil
    }
    mutating func reset(){dragOwner=nil;lastSource=nil}
}
