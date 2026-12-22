import Foundation
import SceneKit
import simd
#if os(macOS)
import AppKit
private typealias ClayColor = NSColor
#else
import UIKit
private typealias ClayColor = UIColor
#endif

/// Original clay figure shared by the icon renderer and the live gesture guide.
enum ClayGestureHand {
    static func make(fingers: Int, thumbGesture: Bool = false) -> SCNNode {
        let root = SCNNode()
        let skin = material(0.96, 0.65, 0.48)
        let cuff = material(0.57, 0.49, 0.83)
        func oval(_ p: SIMD3<Float>, _ scale: SIMD3<Float>, _ material: SCNMaterial) -> SCNNode {
            let sphere = SCNSphere(radius: 1)
            sphere.segmentCount = 32
            sphere.firstMaterial = material
            let n = SCNNode(geometry: sphere)
            n.simdPosition = p
            n.simdScale = scale
            root.addChildNode(n)
            return n
        }
        func capsule(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ r: CGFloat, _ name: String? = nil) {
            let axis = b-a
            let capsule = SCNCapsule(capRadius: r, height: CGFloat(simd_length(axis)) + 2*r)
            capsule.firstMaterial = skin
            capsule.radialSegmentCount = 28
            let n = SCNNode(geometry: capsule)
            n.name = name
            n.simdPosition = (a+b)*0.5
            n.simdOrientation = simd_quatf(from: SIMD3<Float>(0,1,0), to: simd_normalize(axis))
            n.simdScale.z = 0.90
            root.addChildNode(n)
        }
        let wrist = SCNCylinder(radius: 0.36, height: 0.34)
        wrist.radialSegmentCount = 40
        wrist.firstMaterial = cuff
        let wristNode = SCNNode(geometry: wrist)
        wristNode.simdPosition = SIMD3(0.07,-0.69,-0.025)
        wristNode.simdScale.z = 0.74
        root.addChildNode(wristNode)
        _ = oval(SIMD3(0.07,-0.81,-0.025), SIMD3(0.36,0.11,0.27), cuff)
        _ = oval(SIMD3(0.02,-0.26,0), SIMD3(0.58,0.54,0.36), skin)
        if thumbGesture {
            capsule(SIMD3(-0.35,-0.30,0.05), SIMD3(-0.78,-0.02,0.12), 0.18, "spread-thumb")
        } else {
            capsule(SIMD3(-0.34,-0.33,0.12), SIMD3(-0.45,-0.11,0.24), 0.19)
        }
        let bases:[Float] = [-0.32,-0.05,0.22,0.45]
        let ends:[Float] = [-0.41,-0.05,0.29,0.60]
        let heights:[Float] = [0.84,0.89,0.75,0.53]
        let radii:[CGFloat] = [0.171,0.168,0.159,0.138]
        for i in bases.indices {
            if i < max(1,min(4,fingers)) {
                capsule(SIMD3(bases[i],0.06,0), SIMD3(ends[i],heights[i],0.01), radii[i], "active-\(i)")
            } else {
                _ = oval(SIMD3(bases[i]+0.02,0.12-(i==3 ? 0.12:0),0.13),
                         SIMD3(Float(radii[i])*1.05,0.21,0.19),skin)
            }
        }
        return root
    }
    private static func material(_ r:CGFloat,_ g:CGFloat,_ b:CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = ClayColor(red:r,green:g,blue:b,alpha:1)
        m.roughness.contents = 0.84
        m.metalness.contents = 0.0
        return m
    }
    static func light(_ scene: SCNScene) {
        func lamp(_ type:SCNLight.LightType, _ color:ClayColor, _ intensity:CGFloat, _ p:SIMD3<Float>) {
            let n=SCNNode(), l=SCNLight()
            l.type=type; l.color=color; l.intensity=intensity
            n.light=l; n.simdPosition=p; scene.rootNode.addChildNode(n)
        }
        lamp(.ambient,ClayColor(red:1,green:0.95,blue:0.91,alpha:1),105,SIMD3.zero)
        lamp(.omni,ClayColor(red:1,green:0.94,blue:0.90,alpha:1),320,SIMD3(-3,4,5))
        lamp(.omni,ClayColor(red:0.80,green:0.86,blue:1,alpha:1),115,SIMD3(4,1,3))
    }
}
