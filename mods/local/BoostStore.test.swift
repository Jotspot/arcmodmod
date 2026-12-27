// Tests BoostStore.swift with a stand-in for Arc's store, laid out the same way. Run by tools/boosts-bridge.test.ts, with a file to use.
import Foundation
struct BoostID: Hashable { var raw: String }
final class Store { var enabled: Set<BoostID> = []; var boosts: [BoostID:(userID:String,data:[String:String])] = [:]; var snaps: [BoostID:(userID:String,data:[String:String])] = [:]; var listeners:[Int:()->Void]=[:]; var next=0 }
@_silgen_name("ArcModBoostStoreFill") func fill(_: UnsafeMutableRawPointer,_: UnsafePointer<CChar>)->Int32
@_silgen_name("ArcModBoostStoreCopy") func copy(_: UnsafeRawPointer)->UnsafeMutableRawPointer?
let f=CommandLine.arguments[1]
func save(_ s: Store){ let d=Unmanaged<NSData>.fromOpaque(copy(Unmanaged.passUnretained(s).toOpaque())!).takeRetainedValue(); d.write(toFile:f,atomically:true)}
try? FileManager.default.removeItem(atPath:f)
let a=Store(); precondition(fill(Unmanaged.passUnretained(a).toOpaque(),f)==0)
for i in 0..<200 { let id=BoostID(raw: i%2==0 ? "s\(i)" : "a-much-longer-boost-identifier-é-\(i)"); a.boosts[id]=("arcmod-local",["creatorID":"arcmod-local","data":"{\"css\":\"x\(i)\"}","hostPattern":"example.com"]); if i%3==0 {a.enabled.insert(id)} }
save(a)
let b=Store(); precondition(fill(Unmanaged.passUnretained(b).toOpaque(),f)==1)
precondition(b.boosts.count==200 && b.enabled==a.enabled)
for (k,v) in a.boosts { precondition(b.boosts[k]!.data==v.data && b.boosts[k]!.userID==v.userID) }
for i in 200..<2000 { b.boosts[BoostID(raw:"new\(i)")]=("arcmod-local",["data":"\(i)"]); b.enabled.insert(BoostID(raw:"new\(i)")) }   // grows
for (k,v) in a.boosts { precondition(b.boosts[k]!.data==v.data); b.boosts[k]!.data["data"]="changed" }
b.boosts[BoostID(raw:"s0")]=nil; b.enabled.remove(BoostID(raw:"s0"))
let kept=b.boosts.filter{$0.value.userID=="arcmod-local"}; precondition(kept.count==1999)
save(b); let c=Store(); precondition(fill(Unmanaged.passUnretained(c).toOpaque(),f)==1); precondition(c.boosts.count==1999 && c.boosts[BoostID(raw:"s2")]!.data["data"]=="changed" && c.enabled==b.enabled)
try! Data("garbage".utf8).write(to: URL(fileURLWithPath:f)); let e=Store(); precondition(fill(Unmanaged.passUnretained(e).toOpaque(),f) == -1 && e.boosts.isEmpty)
try! Data("{\"version\":2,\"boosts\":[]}".utf8).write(to: URL(fileURLWithPath:f)); precondition(fill(Unmanaged.passUnretained(e).toOpaque(),f) == -2)
try! FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: f); precondition(fill(Unmanaged.passUnretained(e).toOpaque(),f) == -2)
print("store ok")
