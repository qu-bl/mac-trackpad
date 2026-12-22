"""Run against Apple's SDK for type checking, and isolated simulated StoreKit values for logic tests.
Does not read the user's purchases, contact the App Store or write device entitlements.
"""
from pathlib import Path
import os, subprocess, tempfile
os.chdir(Path(__file__).resolve().parents[1])
src=Path("Sources/PhoneApp.swift").read_text()
a=src.index("enum GuidePage:Hashable")
b=src.index("private struct SupportPress:ButtonStyle",a)
tmp = tempfile.TemporaryDirectory()
qa=Path(tmp.name)
model=src[a:b]
(qa/'real.swift').write_text('import Foundation\nimport Combine\nimport StoreKit\n'+model)
model=model.replace('UserDefaults.standard','FakeDefaults.standard')
model=model.replace('(Bundle.main.object(forInfoDictionaryKey:"TouchPadBuyoutProductID") as? String) ?? ""','"paid"')
s='''import Foundation
import Combine
class FakeDefaults {
    static let standard=FakeDefaults()
    var backing=[String:Any]()
    func double(forKey k:String)->Double {backing[k] as? Double ?? 0}
    func string(forKey k:String)->String? {backing[k] as? String}
    func set(_ value:Any,forKey k:String){backing[k]=value}
    func removeObject(forKey k:String){backing[k]=nil}
}
enum StoreKitError:Error {case userCancelled,networkFailure}
enum StoreKit {
    enum AppStore {
        static var duringSync:(@MainActor () async -> Void)?
        static var failure:StoreKitError?
        static var syncCount=0
        @MainActor static func sync() async throws {
            syncCount+=1
            await duringSync?()
            if let failure {throw failure}
        }
    }
    enum Verification {case verified(Transaction),unverified(Transaction,Int)}
    enum Result {case success(Verification),pending,userCancelled}
    struct Transaction {
        let productID:String
        var revocationDate:Date?=nil
        var purchaseDate=Date().addingTimeInterval(3)
        enum Environment {case production,sandbox,xcode}
        enum Reason {case purchase,renewal}
        var environment=Environment.production
        var reason=Reason.purchase
        var productType=Product.ProductType.nonConsumable
        var price:Decimal?=Decimal(3)
        var id:UInt64=17
        var originalID:UInt64=17
        enum Ownership {case purchased,familyShared}
        var ownershipType=Ownership.purchased
        static var current:[Verification]=[]
        static var changes:[Verification]=[]
        static var updates:AsyncStream<Verification>{stream(changes)}
        static var currentEntitlements:AsyncStream<Verification>{stream(current)}
        static func stream(_ list:[Verification])->AsyncStream<Verification> {
            AsyncStream<Verification> { continuation in
                for element in list {continuation.yield(element)}
                continuation.finish()
            }
        }
        static var finished=[UInt64]()
        func finish() async {Self.finished.append(id)}
    }
    struct Product {
        let id:String
        enum ProductType {case nonConsumable}
        let type=ProductType.nonConsumable
        var price:Int {id=="trial" ? 0:3}
        static var outcome:Result = .userCancelled
        static var attempts=[String]()
        static var forSale=true
        static var duringPurchase:(@MainActor () async -> Void)?
        func purchase() async throws -> Result {
            Self.attempts.append(id)
            await Self.duringPurchase?()
            return Self.outcome
        }
        static func products(for ids:[String]) async throws -> [Self] { forSale ? ids.map{Self(id:$0)} : [] }
    }
}
''' + model + '''
@main struct Tests {
    @MainActor static func main() async {
        typealias T=StoreKit.Transaction
        typealias P=StoreKit.Product
        let paid=T(productID:"paid")
        let verified=StoreKit.Verification.verified(paid)
        let free=StoreKit.Verification.verified(T(productID:"trial"))
        @MainActor func prepared() async -> PadAccess {
            T.current=[free];T.changes=[]
            let app=PadAccess()
            await app.refreshEntitlements()
            await app.loadProducts()
            precondition(app.isStore && app.state == .free && app.buyout?.id=="paid" && !app.thankingBuyer)
            return app
        }
        P.forSale=false
        let offline=PadAccess()
        await offline.refreshEntitlements()
        await offline.loadProducts()
        await offline.purchaseBuyout()
        precondition(offline.buyout == nil && offline.state == .free && !offline.busy && offline.message != nil && P.attempts.isEmpty)
        P.forSale=true
        await offline.loadProducts()
        precondition(offline.buyout?.id=="paid" && offline.message == nil && P.attempts.isEmpty)
        for outcome:StoreKit.Result in [.userCancelled,.success(.unverified(paid,1)),.success(free),.success(.verified(T(productID:"paid",revocationDate:Date())))] {
            let app=await prepared()
            P.outcome=outcome
            await app.purchaseBuyout()
            precondition(!app.thankingBuyer && app.state == .free && !app.busy && !app.takeCelebration(for:paid.id))
        }
        for tx:T in [T(productID:"paid",price:0),T(productID:"paid",price:nil),T(productID:"paid",environment:.sandbox),T(productID:"paid",environment:.xcode),T(productID:"paid",ownershipType:.familyShared),T(productID:"paid",id:19),T(productID:"paid",purchaseDate:Date.distantPast),T(productID:"paid",reason:.renewal)] {
            let app=await prepared()
            P.outcome = .success(.verified(tx))
            await app.purchaseBuyout()
            precondition(app.state == .unlocked && !app.thankingBuyer && !app.takeCelebration(for:paid.id))
        }
        let app=await prepared()
        P.outcome = .success(verified)
        await app.purchaseBuyout()
        precondition(app.thankingBuyer && app.state == .unlocked && !app.takeCelebration(for:31))
        precondition(app.takeCelebration(for:paid.id) && !app.takeCelebration(for:paid.id))
        let count=P.attempts.count
        await app.purchaseBuyout()
        precondition(P.attempts.count==count)
        app.dismissSupport()
        let duplicate=await prepared()
        await duplicate.purchaseBuyout()
        precondition(!duplicate.thankingBuyer && duplicate.state == .unlocked)
        let restored=await prepared()
        T.current=[verified]
        StoreKit.AppStore.failure = .userCancelled
        await restored.restore()
        precondition(!restored.thankingBuyer && restored.state == .unlocked && restored.message == nil)
        precondition(StoreKit.AppStore.syncCount == 0)
        StoreKit.AppStore.failure=nil
        for i in 0..<100 {
            precondition(!SupportReminders.shouldOffer(state:restored.state,completed:true,idle:true,now:Date().addingTimeInterval(Double(i)*90000)))
        }
        T.current=[]
        T.changes=[.verified(T(productID:"paid",revocationDate:Date()))]
        await restored.runStore()
        precondition(!restored.thankingBuyer && restored.state == .free)
        T.current=[verified]
        T.changes=[]
        await restored.refreshEntitlements()
        precondition(!restored.thankingBuyer && restored.state == .unlocked)
        // An external purchase between price lookup and a tap precludes a second purchase.
        let otherDevice=await prepared()
        let initialAttempts=P.attempts.count
        T.current=[verified]
        await otherDevice.purchaseBuyout()
        precondition(P.attempts.count==initialAttempts && otherDevice.closeAfterUnlock)
        let unverifiable=await prepared()
        T.current=[.unverified(paid,1)]
        await unverifiable.purchaseBuyout()
        precondition(P.attempts.count==initialAttempts && !unverifiable.canOfferSupport && unverifiable.state == .checking)

        // An update can race the purchase sheet. Only the direct result may
        // finish this order and the support page must remain in place.
        let race=await prepared()
        let raced=StoreKit.Verification.verified(T(productID:"paid",id:39,originalID:39))
        P.outcome = .success(raced)
        P.duringPurchase={
            T.current=[raced];T.changes=[raced]
            await race.runStore()
            await race.refreshEntitlements()
            precondition(!race.closeAfterUnlock && !race.thankingBuyer)
            await race.purchaseBuyout()
        }
        await race.purchaseBuyout()
        P.duringPurchase=nil
        precondition(P.attempts.count==initialAttempts+1 && !race.closeAfterUnlock)
        precondition(T.finished.filter{$0==39}.count==1 && race.takeCelebration(for:39))
        race.dismissSupport()
        precondition(race.closeAfterUnlock && !race.takeCelebration(for:39))

        let late=await prepared()
        P.outcome = .pending
        await late.purchaseBuyout()
        precondition(!late.thankingBuyer && late.state == .free && !late.canOfferSupport)
        let pendingCount=P.attempts.count
        await late.purchaseBuyout()
        precondition(P.attempts.count==pendingCount && late.waitingForApproval)
        T.changes=[.verified(T(productID:"paid",purchaseDate:Date.distantPast))]
        await late.runStore()
        precondition(!late.thankingBuyer)
        await late.recheckPendingOrder()
        precondition(late.retryOffered && late.canRequestPurchase && !late.canOfferSupport)
        precondition(P.attempts.count==pendingCount)
        late.dismissSupport()
        precondition(!late.canRequestPurchase && !late.retryOffered)
        let restarted=await prepared()
        precondition(restarted.waitingForApproval && !restarted.canOfferSupport)
        let granted=StoreKit.Verification.verified(T(productID:"paid",id:42,originalID:42))
        T.current=[granted];T.changes=[granted]
        await restarted.runStore()
        restarted.dismissSupport()
        precondition(restarted.animationPending && restarted.thankingBuyer && restarted.state == .unlocked)
        precondition(restarted.takeCelebration(for:42) && !restarted.takeCelebration(for:42))
        restarted.dismissSupport()
        await restarted.runStore()
        precondition(!restarted.thankingBuyer && !restarted.takeCelebration(for:42))

        let rapid=await prepared()
        let approval=StoreKit.Verification.verified(T(productID:"paid",id:45,originalID:45))
        P.duringPurchase={
            T.current=[approval];T.changes=[approval]
            await rapid.runStore()
        }
        await rapid.purchaseBuyout()
        P.duringPurchase=nil
        precondition(rapid.thankingBuyer && rapid.state == .unlocked && !rapid.waitingForApproval)
        T.current=[]
        T.changes=[.verified(T(productID:"paid",revocationDate:Date(),id:45,originalID:45))]
        await rapid.runStore()
        precondition(rapid.state == .free && !rapid.takeCelebration(for:45) && !rapid.animationPending)

        let sync=await prepared()
        await sync.purchaseBuyout()
        let recovered=StoreKit.Verification.verified(T(productID:"paid",id:46,originalID:46))
        StoreKit.AppStore.duringSync={
            T.current=[recovered];T.changes=[recovered]
            await sync.runStore()
        }
        await sync.restore()
        StoreKit.AppStore.duringSync=nil
        precondition(sync.closeAfterUnlock && !sync.waitingForApproval && !sync.takeCelebration(for:46))
        let declined=await prepared()
        await declined.purchaseBuyout()
        await declined.recheckPendingOrder()
        let beforeRetry=P.attempts.count
        P.outcome = .userCancelled
        await declined.purchaseBuyout()
        precondition(P.attempts.count==beforeRetry+1 && !declined.thankingBuyer)
        FakeDefaults.standard.set(Date().addingTimeInterval(-90000).timeIntervalSince1970,forKey:"pad.pendingBuyoutStarted.v2")
        let expired=await prepared()
        precondition(!expired.waitingForApproval && expired.canRequestPurchase && expired.canOfferSupport)
        T.current=[recovered];T.changes=[recovered]
        await expired.runStore()
        precondition(expired.closeAfterUnlock && !expired.animationPending)
        let attemptsBeforeRestore=P.attempts.count
        let cancelled=await prepared()
        let priorSyncs=StoreKit.AppStore.syncCount
        StoreKit.AppStore.failure = .userCancelled
        await cancelled.restore()
        precondition(StoreKit.AppStore.syncCount == priorSyncs+1)
        precondition(!cancelled.busy && cancelled.state == .free && cancelled.message == nil && !cancelled.thankingBuyer)
        StoreKit.AppStore.failure = .networkFailure
        await cancelled.restore()
        precondition(cancelled.state == .free && cancelled.message != nil && !cancelled.closeAfterUnlock)
        StoreKit.AppStore.duringSync={T.current=[recovered]}
        await cancelled.restore()
        precondition(cancelled.closeAfterUnlock && cancelled.message == nil && !cancelled.thankingBuyer)
        StoreKit.AppStore.duringSync=nil
        StoreKit.AppStore.failure=nil
        let invalid=await prepared()
        T.current=[.verified(T(productID:"paid",revocationDate:Date())),free]
        await invalid.restore()
        precondition(invalid.state == .free && invalid.message != nil && !invalid.thankingBuyer)
        T.current=[.unverified(paid,1)]
        await invalid.restore()
        precondition(invalid.state == .checking && !invalid.closeAfterUnlock && invalid.message != nil)
        precondition(P.attempts.count==attemptsBeforeRestore)
        print("PASS: restore preflight, no unneeded login, cancelled authentication, errors, late entitlement and no grant for revoked/unverified purchases")
        print("PASS: simulated StoreKit results, offline/retry, revoked entitlement, new paid transaction only, no previews, missing/zero price, sandbox, Xcode, family, cancelled, unverified, revoked, unrelated, restore, 100 opens, deferred approval, deduplication")
        print("PASS: entitlement preflight, purchase/update race, pending retry and expiry, relaunch, refund before animation, restore/update race, single consumption")
    }
}
'''
(qa/'mock.swift').write_text(s)
compiler=["xcrun","swiftc","-D","PAD_STORE_DISTRIBUTION"]
subprocess.run(compiler+["-typecheck",str(qa/"real.swift")],check=True)
subprocess.run(compiler+["-parse-as-library",str(qa/"mock.swift"),"-o",str(qa/"mock")],check=True)
subprocess.run([str(qa/"mock")],check=True)
tmp.cleanup()
