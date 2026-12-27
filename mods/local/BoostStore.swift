import Foundation

// Arc's BoostsStorageMemoryImpl keeps Boosts in Swift dictionaries and forgets them when Arc quits. These functions fill it from a
// file as it's made, and write it back after a change. The bridges in tools/boosts-bridge.ts call them through mods/local/Boosts.m.
//
// The object, Arc 1.168.0 (made at 0x101161650, 0x38 bytes):
//   +0x10 locallyEnabledBoostIDs: Set<BoostID>
//   +0x18 boosts: [BoostID: (userID: String, data: [String: String])]
// BoostID is a struct with one String and Swift's own Hashable, so it has the same layout and hash as the String in it.
// Swift's dictionary code only reads the layout, and a dictionary that grows is copied into one of Arc's own type.

private typealias Record = (owner: String, data: [String: String])
private typealias Boosts = [String: Record]

private let enabledOffset = 0x10, boostsOffset = 0x18

/// The file: what's in the store, and a version for later changes.
private struct Saved: Codable {
	struct Boost: Codable {
		var owner: String
		var data: [String: String]
	}
	var version = 1
	var enabled: [String]
	var boosts: [String: Boost]
}

private struct Version: Decodable { var version: Int }

private let encoder: JSONEncoder = {
	let encoder = JSONEncoder()
	encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
	return encoder
}()

/// 1 when Boosts were put in, 0 when there's no file, -1 when what's in it is damaged, -2 when it can't be opened or a later ArcMod wrote it.
@_cdecl("ArcModBoostStoreFill")
public func fill(_ store: UnsafeMutableRawPointer, _ path: UnsafePointer<CChar>) -> Int32 {
	let file = URL(fileURLWithPath: String(cString: path))
	guard FileManager.default.fileExists(atPath: file.path) else { return 0 }
	guard let data = try? Data(contentsOf: file) else { return -2 }
	if let version = try? JSONDecoder().decode(Version.self, from: data).version, version > 1 { return -2 }
	guard let saved = try? JSONDecoder().decode(Saved.self, from: data), saved.version == 1 else { return -1 }
	let boosts: Boosts = saved.boosts.mapValues { ($0.owner, $0.data) }
	// Assigning releases the empty ones that Arc put there.
	store.advanced(by: enabledOffset).assumingMemoryBound(to: Set<String>.self).pointee = Set(saved.enabled)
	store.advanced(by: boostsOffset).assumingMemoryBound(to: Boosts.self).pointee = boosts
	return 1
}

/// The store as the file's contents, retained, or nil. Call it where Arc changes the store: on the main thread.
@_cdecl("ArcModBoostStoreCopy")
public func copy(_ store: UnsafeRawPointer) -> UnsafeMutableRawPointer? {
	let enabled = store.advanced(by: enabledOffset).assumingMemoryBound(to: Set<String>.self).pointee
	let boosts = store.advanced(by: boostsOffset).assumingMemoryBound(to: Boosts.self).pointee
	let saved = Saved(enabled: enabled.sorted(), boosts: boosts.mapValues { Saved.Boost(owner: $0.owner, data: $0.data) })
	guard let data = try? encoder.encode(saved) else { return nil }
	return Unmanaged.passRetained(data as NSData).toOpaque()
}
