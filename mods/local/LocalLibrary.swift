import AppKit
import Combine

// What Arc's own window, sidebar and Library ask about notes and Easels, answered from the files on this Mac. Arc has a "client" for each, which
// reads its makers' servers for an account; tools/documents-bridge.ts sends those questions here. Nobody is signed in, and nothing is sent.
//
// Arc's names for these types can't be written here, so each has a twin with the same fields in the same order, which is all that a Swift
// struct is in memory. An ID of Arc's is a struct around one String.

private let owner = "arcmod-local" // as for Boosts: only words, no account

// BaseModels.SearchableDocument and SearchableEasel, and the Library's item around each.
private struct NoteEntry { let id, title, creatorID: String; let createdAt: Date; let lastModified: Date?; let contents: String? }
private struct EaselEntry { let id, title, creatorID: String; let lastModified: Date }
private struct LibraryItem<Entry> { let id: String; let entry: Entry }
// EaselClient.EaselClient.Action has two cases; the first is didCreateEasel(EaselID).

/// Told whenever a file changes, so the Library's lists follow.
private final class Changes {
	static let shared = Changes()
	private let lock = NSLock()
	private var listeners: [UUID: () -> Void] = [:]
	private var watching: DispatchSourceFileSystemObject?

	func tell() { lock.withLock { Array(listeners.values) }.forEach { $0() } }
	func add(_ listener: @escaping () -> Void) -> UUID {
		let id = UUID()
		lock.withLock { listeners[id] = listener; if watching == nil { watch() } }
		return id
	}
	func remove(_ id: UUID) { lock.withLock { listeners[id] = nil } }
	// Arc writes notes itself. It replaces the file each time, which changes the folder.
	private func watch() {
		let folder = LocalLibrary.notes
		try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		let file = open(folder.path, O_EVTONLY)
		guard file >= 0 else { return }
		let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: file, eventMask: [.write, .delete, .rename], queue: .global(qos: .utility))
		source.setEventHandler { [weak self] in self?.tell() }
		source.setCancelHandler { close(file) }
		source.resume()
		watching = source
	}
}

@objc(ArcModLocalLibrary)
public final class LocalLibrary: NSObject {
	static let data = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
		.appendingPathComponent(Bundle.main.infoDictionary?["CFBundleName"] as? String ?? "ArcMod", isDirectory: true)
	static let notes = data.appendingPathComponent("StorableARCDocuments", isDirectory: true)
	private static var older: URL { data.appendingPathComponent("ArcMod Notes", isDirectory: true) }

	/// An Easel was saved or deleted.
	@objc public static func changed() { Changes.shared.tell() }

	/// Notes written on ArcMod's own page, before Arc's editor worked here, are put with Arc's. Each file stays where it was too, under "Moved".
	@objc public static func adoptNotes() -> Int {
		let files = FileManager.default, moved = older.appendingPathComponent("Moved", isDirectory: true)
		let waiting = ((try? files.contentsOfDirectory(at: older, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil }
		var count = 0
		for file in waiting {
			let place = notes.appendingPathComponent(file.lastPathComponent)
			do {
				try files.createDirectory(at: notes, withIntermediateDirectories: true)
				try files.createDirectory(at: moved, withIntermediateDirectories: true)
				let note = try Data(contentsOf: file)
				if files.fileExists(atPath: place.path) { // written in here after Arc's: Arc's own stays beside it
					try files.copyItem(at: place, to: moved.appendingPathComponent("\(place.deletingPathExtension().lastPathComponent) (Arc).json"))
				}
				try note.write(to: place, options: .atomic)
				try files.moveItem(at: file, to: moved.appendingPathComponent(file.lastPathComponent))
				count += 1
			} catch { continue } // tried again at the next launch
		}
		return count
	}

	fileprivate static func noteEntries() -> [LibraryItem<NoteEntry>] {
		let files = (try? FileManager.default.contentsOfDirectory(at: notes, includingPropertiesForKeys: nil)) ?? []
		return files.compactMap { file in
			guard file.pathExtension == "json", let data = try? Data(contentsOf: file), let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
				let document = saved["arcDocument"] as? [String: Any], let id = document["id"] as? String else { return nil }
			let title = document["title"] as? [String: Any], contents = (document["data"] as? [String: Any])?["contents"] as? [String: Any]
			// Arc writes the blocks as a list of an ID and then its block.
			let blocks = (contents?["blocks"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
			var byID: [String: [String: Any]] = [:]
			for block in blocks { if let name = block["id"] as? String { byID[name] = block } }
			let shown = (contents?["rootBlocks"] as? [String] ?? []).compactMap { byID[$0] }
			let text = shown.compactMap { $0["text"] as? String }.joined(separator: "\n")
			let created = document["createdAt"] as? Double ?? 0
			let changed = (shown.map { $0["lastUpdatedAt"] as? Double ?? 0 } + [title?["lastUpdatedAt"] as? Double ?? 0, created]).max() ?? created
			var name = (title?["value"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
			if name.isEmpty {
				if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil } // made and never written in
				name = "Untitled Note"
			}
			return LibraryItem(id: id, entry: NoteEntry(id: id, title: name, creatorID: owner, createdAt: Date(timeIntervalSinceReferenceDate: created),
				lastModified: Date(timeIntervalSinceReferenceDate: changed), contents: text))
		}.sorted { ($0.entry.lastModified ?? .distantPast) > ($1.entry.lastModified ?? .distantPast) }
	}
	fileprivate static func easelEntries() -> [LibraryItem<EaselEntry>] {
		easels().compactMap { easel in
			guard let id = easel["id"] as? String else { return nil }
			let title = easel["title"] as? String ?? ""
			return LibraryItem(id: id, entry: EaselEntry(id: id, title: title.isEmpty ? "Untitled Easel" : title, creatorID: owner, lastModified: Date(timeIntervalSinceReferenceDate: easel["changed"] as? Double ?? 0)))
		}
	}
	fileprivate static func stream<Item>(_ read: @escaping () -> [Item]) -> AsyncStream<[Item]> {
		AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
			let queue = DispatchQueue(label: "arcmod.library", qos: .userInitiated)
			var waiting = false
			let id = Changes.shared.add {
				queue.async { // a burst of changes is read once
					if waiting { return }
					waiting = true
					queue.asyncAfter(deadline: .now() + 0.2) { waiting = false; continuation.yield(read()) }
				}
			}
			queue.async { continuation.yield(read()) }
			continuation.onTermination = { _ in Changes.shared.remove(id) }
		}
	}
}

@_silgen_name("ArcModEaselList") private func easelList() -> NSArray
private func easels() -> [[String: Any]] { easelList() as? [[String: Any]] ?? [] }

private func done() -> AnyPublisher<Void, Never> { Just(()).eraseToAnyPublisher() }
private func store(_ id: String) -> EaselStore? { EaselStore.named(id) }

// MARK: - The Library

@_silgen_name("ArcModLibraryNotes") public func libraryNotes() -> AsyncStream<[Any]> { unsafeBitCast(LocalLibrary.stream(LocalLibrary.noteEntries), to: AsyncStream<[Any]>.self) }
@_silgen_name("ArcModLibraryEasels") public func libraryEasels() -> AsyncStream<[Any]> { unsafeBitCast(LocalLibrary.stream(LocalLibrary.easelEntries), to: AsyncStream<[Any]>.self) }

// MARK: - EaselClient

/// getEasel: the store behind one, which the caller releases. Arc makes the window's editor with it.
@_silgen_name("ArcModEaselGet") public func easelGet(_ id: String) -> UnsafeMutableRawPointer? {
	guard let store = store(id) else { return nil }
	return UnsafeMutableRawPointer(Unmanaged<AnyObject>.fromOpaque(store.provider.pointerValue!).retain().toOpaque())
}
/// What an Easel tells its tab, which releases it. An empty stream would do for one that's gone.
@_silgen_name("ArcModEaselActions") public func easelActions(_ provider: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer {
	Unmanaged.passRetained(EaselStore.behind(provider)?.listen() ?? unsafeBitCast(Empty<Never, Never>().eraseToAnyPublisher(), to: AnyObject.self)).toOpaque()
}
/// _ensureEaselCreated: there's nothing to make until something is on it.
@_silgen_name("ArcModEaselEnsure") public func easelEnsure(_ id: String) -> AnyPublisher<String?, Never> { Just(id).eraseToAnyPublisher() }
/// createEasel, and contentDidUnsubscribe (a tab let go of one: what's waiting is saved).
@_silgen_name("ArcModEaselCreate") public func easelCreate(_ id: String) -> AnyPublisher<Void, Never> { done() }
@_silgen_name("ArcModEaselLeft") public func easelLeft(_ content: String) -> AnyPublisher<Void, Never> {
	DispatchQueue.main.async { EaselStore.saveAll() }
	return done()
}
/// setEaselShareStatus: there's nowhere to share it, so its state never changes.
@_silgen_name("ArcModEaselShare") public func easelShare(_ id: String) -> AnyPublisher<Never, Never> { Empty().eraseToAnyPublisher() }
@_silgen_name("ArcModEaselDelete") public func easelDelete(_ id: String) -> AnyPublisher<Void, Never> {
	DispatchQueue.main.async { EaselStore.delete(id) }
	return done()
}
/// _addImageAndCreateEaselIfNeeded: a capture for an Easel that may not be open.
@_silgen_name("ArcModEaselAddImage") public func easelAddImage(_ id: String, _ input: UnsafeRawPointer, _ object: String) -> AnyPublisher<EaselAction, Never> {
	store(id)?.place(capture: input, id: object)
	return Just(EaselAction.created(id)).eraseToAnyPublisher()
}
/// A twin of EaselClient.EaselClient.Action: the same cases, in the same order.
public enum EaselAction { case created(String), shared(String, EaselShareTwin) }
/// BaseModels.SidebarEasel.ShareStatus.
public enum EaselShareTwin: UInt8 { case first, second, third }

/// The store's own function for a capture (EaselDataProvider's 13th), which Arc left out of the one in memory. `self` is Arc's store.
@_silgen_name("ArcModEaselCapture") public func easelCapture(_ input: UnsafeRawPointer, _ position: UnsafeRawPointer, _ object: String, _ provider: UnsafeMutableRawPointer) -> AnyPublisher<Void, Never> {
	EaselStore.behind(provider)?.place(capture: input, id: object)
	return done()
}

// MARK: - Gift Arc

/// A twin of ReferralCodeClient.ReferralCodeGenerationState.
public struct GiftCode { let code: String, isNew: Bool, timesUsed: Int, mostUses: Int, used: Bool, daysToNext: Int }
/// ReferralCodeClient's getOrCreateReferralCode, which asks a server. The rest of ArcModShareAddress (GiftArc.m), after "https://github.com/".
@_silgen_name("ArcModGiftCode") public func giftCode() async throws -> GiftCode {
	GiftCode(code: "Jotspot/arcmodmod", isNew: false, timesUsed: 0, mostUses: 1, used: false, daysToNext: 0)
}
