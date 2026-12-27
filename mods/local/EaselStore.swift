import AppKit
import Combine

// One Easel: Arc's own in-memory store for its Easel editor (EaselUI.InMemoryEaselDataProvider, which Arc uses for pictures without an account),
// filled from a file and written back after every change. Easels.m makes the store and the editor; this reads and writes what's in it.
//
// The types are Arc's. Their metadata comes from the app, and what's used of them is their own Codable, so the file has Arc's format:
//   { version, created, changed, title, objects: [EaselObject] }
// A picture is a file beside it, as Arc can't write one that's in memory. Its address there is "arcmod-easel:<file>".

@_silgen_name("ArcModEaselObjectType") private func objectType() -> UnsafeRawPointer
@_silgen_name("ArcModEaselDocumentType") private func documentType() -> UnsafeRawPointer
@_silgen_name("ArcModEaselAdd") private func add(_ store: UnsafeMutableRawPointer, _ object: UnsafeRawPointer)
@_silgen_name("ArcModEaselRemove") private func remove(_ store: UnsafeMutableRawPointer, _ first: UInt64, _ second: UInt64)
@_silgen_name("ArcModEaselActionType") private func actionType() -> UnsafeRawPointer
@_silgen_name("ArcModEaselCaptureType") private func captureType() -> UnsafeRawPointer
@_silgen_name("ArcModEaselMake") private func makeStore(_ id: NSString) -> Unmanaged<EaselStore>?
@_silgen_name("ArcModEaselSave") private func saveStore(_ store: EaselStore)
@_silgen_name("ArcModEaselTrash") private func deleteFolder(_ id: NSString)
@_silgen_name("ArcModEaselLog") private func logText(_ text: NSString)
private func logLine(_ text: String) { logText(text as NSString) }
@_silgen_name("ArcModEaselChanges") private func changes(_ store: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer

private let scheme = "arcmod-easel:"

private func child(_ value: Any, _ name: String) -> Any? { Mirror(reflecting: value).children.first { $0.label == name }?.value }
private func unwrapped(_ value: Any) -> Any? {
	let mirror = Mirror(reflecting: value)
	return mirror.displayStyle == .optional ? mirror.children.first.flatMap { unwrapped($0.value) } : value
}
private func encoded<T: Encodable>(_ value: T) -> Any? {
	guard let data = try? JSONEncoder().encode([value]) else { return nil }
	return (try? JSONSerialization.jsonObject(with: data) as? [Any])?.first
}

@objc(ArcModEaselStore)
public final class EaselStore: NSObject {
	private let store: UnsafeMutableRawPointer
	private let folder: URL
	private var document: Any?
	private var watching: AnyCancellable?
	private var created = Date().timeIntervalSinceReferenceDate
	private var filling = true
	private var dirty = false
	/// Set when the file can't be read. Nothing may be saved over it then.
	@objc public private(set) var unreadable = false
	/// After each change someone makes, on the main thread.
	@objc public var changed: (() -> Void)?

	/// Takes over the retained store. Its starting picture goes, and the saved objects come.
	@objc public init(store: UnsafeMutableRawPointer, folder: String) {
		self.store = store
		self.folder = URL(fileURLWithPath: folder, isDirectory: true)
		super.init()
		func watch<T>(_ type: T.Type) {
			watching = unsafeBitCast(changes(store), to: AnyPublisher<T, Never>.self).sink { [weak self] value in
				guard let self else { return }
				self.document = value
				self.tellTitle()
				if self.filling { return }
				self.dirty = true
				self.changed?()
			}
		}
		_openExistential(unsafeBitCast(documentType(), to: Any.Type.self), do: watch)
		for object in objects {
			guard let id = child(object, "id").flatMap({ child($0, "value") }) as? String else { continue }
			let words = unsafeBitCast(id, to: (UInt64, UInt64).self)
			withExtendedLifetime(id) { remove(store, words.0, words.1) }
		}
		load()
		// Published values arrive before they're set, and some only on the next turn.
		DispatchQueue.main.async { [weak self] in self?.filling = false }
	}
	deinit {
		watching = nil
		Unmanaged<AnyObject>.fromOpaque(store).release()
	}

	/// Arc's store, for its editor.
	@objc public var provider: NSValue { NSValue(pointer: store) }

	private var file: URL { folder.appendingPathComponent("Easel.json") }
	private var objects: [Any] {
		guard let document, let all = child(document, "objects") else { return [] }
		return Mirror(reflecting: all).children.compactMap { child($0.value, "value") }
	}
	@objc public var count: Int { objects.count }

	private func load() {
		guard FileManager.default.fileExists(atPath: file.path) else { return }
		guard let data = try? Data(contentsOf: file), let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any], saved["version"] as? Int == 1,
			let list = saved["objects"] as? [Any], let type = unsafeBitCast(objectType(), to: Any.Type.self) as? any Decodable.Type else { unreadable = true; return }
		created = saved["created"] as? Double ?? created
		func decode<T: Decodable>(_ type: T.Type) -> [T]? {
			guard let data = try? JSONSerialization.data(withJSONObject: opened(list)) else { return nil }
			return try? JSONDecoder().decode([T].self, from: data)
		}
		func fill<T: Decodable>(_ type: T.Type) {
			guard let all = decode(type) else { unreadable = true; return }
			for object in all { withUnsafePointer(to: object) { add(store, $0) } }
		}
		fill(type)
	}

	// Every address of a picture in the file, as one on this Mac, and back.
	private func opened(_ value: Any) -> Any { mapped(value) { text in
		text.hasPrefix(scheme) ? self.folder.appendingPathComponent((String(text.dropFirst(scheme.count)) as NSString).lastPathComponent).absoluteString : text
	} }
	private func closed(_ value: Any) -> Any { mapped(value) { text in
		// One pasted from another Easel is copied here, so that each can be deleted by itself.
		guard text.hasPrefix("file://"), let from = URL(string: text), from.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL.path == self.folder.deletingLastPathComponent().standardizedFileURL.path else { return text }
		let here = self.folder.appendingPathComponent(from.lastPathComponent)
		if !FileManager.default.fileExists(atPath: here.path) { try? FileManager.default.copyItem(at: from, to: here) }
		return scheme + from.lastPathComponent
	} }
	private func mapped(_ value: Any, _ change: (String) -> String) -> Any {
		if let text = value as? String { return change(text) }
		if let list = value as? [Any] { return list.map { mapped($0, change) } }
		if let fields = value as? [String: Any] { return fields.mapValues { mapped($0, change) } }
		return value
	}

	/// As Arc writes it. A part that has a picture in memory can't be written by Arc: it's taken apart, and the picture becomes a file.
	private func plain(_ value: Any) throws -> Any? {
		guard let value = unwrapped(value) else { return nil }
		if let known = value as? any Encodable, let done = encoded(known) { return done }
		let mirror = Mirror(reflecting: value)
		if String(describing: type(of: value)) == "EaselImage", let content = child(value, "content"), let id = child(value, "id").flatMap({ child($0, "value") }) as? String,
			let image = picture(in: content) {
			var fields: [String: Any] = [:]
			for part in mirror.children { if let name = part.label, name != "content", let written = try plain(part.value) { fields[name] = written } }
			fields["content"] = ["url": scheme + (try keep(image, id))]
			return fields
		}
		guard mirror.displayStyle == .struct || mirror.displayStyle == .enum, !mirror.children.isEmpty else { throw CocoaError(.coderInvalidValue) }
		var fields: [String: Any] = [:]
		for part in mirror.children { if let name = part.label, let written = try plain(part.value) { fields[name] = written } }
		return fields
	}
	private func picture(in content: Any) -> NSImage? {
		guard let loaded = child(content, "loaded") else { return nil }
		return loaded as? NSImage ?? Mirror(reflecting: loaded).children.lazy.compactMap { $0.value as? NSImage }.first
	}
	private func keep(_ image: NSImage, _ id: String) throws -> String {
		let name = id.filter { $0.isLetter || $0.isNumber || $0 == "-" } + ".png", place = folder.appendingPathComponent(name)
		if FileManager.default.fileExists(atPath: place.path) { return name }
		guard let data = image.tiffRepresentation, let largest = NSBitmapImageRep.imageReps(with: data).compactMap({ $0 as? NSBitmapImageRep }).max(by: { $0.pixelsWide < $1.pixelsWide }),
			let png = largest.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
		try png.write(to: place, options: .atomic)
		return name
	}

	/// The words highest on it.
	@objc public var title: String {
		var best = "", highest = Double.infinity
		for object in objects {
			guard let content = child(object, "content"), let text = child(content, "text"), let words = child(text, "string") as? String,
				let frame = child(object, "position").flatMap({ child($0, "frame") }) as? CGRect else { continue }
			let line = words.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
			if !line.isEmpty && frame.minY < highest { best = line; highest = frame.minY }
		}
		return String(best.prefix(80))
	}

	// Its tab is named after it: Arc's server told the tab each new title through a stream of EaselClient.EaselAction, and here the store does.
	private var actions: AnyObject?
	private var sendTitle: ((String?) -> Void)?
	private var toldTitle: String?
	/// The stream: an AnyPublisher of Arc's own type, which in memory is one object. The tab listens as soon as it has it, and then hears the title there is.
	func listen() -> AnyObject? {
		func make<T>(_ type: T.Type) {
			guard MemoryLayout<T>.size == 33 else { return logLine("Arc's Easel actions aren't the expected ones; its tab keeps its name") }
			let subject = PassthroughSubject<T, Never>()
			actions = unsafeBitCast(subject.eraseToAnyPublisher(), to: AnyObject.self)
			sendTitle = { title in // onUpdateTitle(String?), the first case: the text, and a last byte of 0
				let made = UnsafeMutableRawPointer.allocate(byteCount: MemoryLayout<T>.stride, alignment: MemoryLayout<T>.alignment)
				defer { made.deallocate() }
				made.initializeMemory(as: UInt8.self, repeating: 0, count: MemoryLayout<T>.stride)
				made.bindMemory(to: String?.self, capacity: 1).initialize(to: title)
				subject.send(made.assumingMemoryBound(to: T.self).move())
			}
		}
		if actions == nil { _openExistential(unsafeBitCast(actionType(), to: Any.Type.self), do: make) }
		toldTitle = nil
		tellTitle()
		return actions
	}
	private var telling = false
	private func tellTitle() { // once for all the changes of one turn, as moving something is many
		if sendTitle == nil || telling { return }
		telling = true
		DispatchQueue.main.async { [weak self] in
			guard let self else { return }
			self.telling = false
			let title = self.title
			if title == self.toldTitle || title.isEmpty && self.toldTitle == nil { return }
			self.toldTitle = title
			self.sendTitle?(title.isEmpty ? nil : title)
		}
	}

	/// Writes it if it changed. A file comes once something is on it, and stays when all of it is taken off again.
	@objc public func save() throws {
		guard dirty, !unreadable, !gone else { return }
		let objects = self.objects, files = FileManager.default
		if objects.isEmpty && !files.fileExists(atPath: file.path) { dirty = false; return }
		try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
		let list = closed(try objects.compactMap { try plain($0) })
		let data = try JSONSerialization.data(withJSONObject: ["version": 1, "created": created, "changed": Date().timeIntervalSinceReferenceDate, "title": title, "objects": list], options: [.sortedKeys, .withoutEscapingSlashes])
		try data.write(to: file, options: .atomic)
		dirty = false
	}

	// Every Easel that has been opened, so that a tab, the Library and a capture all have the same one. They're small, and few.
	private static var open: [String: EaselStore] = [:]
	static func named(_ id: String) -> EaselStore? {
		if !Thread.isMainThread { return DispatchQueue.main.sync { named(id) } }
		if let store = open[id.uppercased()] { return store.unreadable ? nil : store }
		guard let made = makeStore(id as NSString)?.takeRetainedValue() else { return nil }
		open[id.uppercased()] = made
		return made.unreadable ? nil : made
	}
	/// For ArcMod's own view of one, which says so when its file can't be read.
	@objc public static func whole(_ id: String) -> EaselStore? { _ = named(id); return open[id.uppercased()] }
	static func behind(_ provider: UnsafeMutableRawPointer) -> EaselStore? { open.values.first { $0.store == provider } }
	@objc public static func saveAll() { for store in open.values { store.saveNow() } }
	static func delete(_ id: String) {
		open[id.uppercased()]?.saveNow()
		open[id.uppercased()]?.gone = true // a tab may still show it; it's not written again
		open[id.uppercased()] = nil
		deleteFolder(id as NSString)
	}
	private var gone = false
	private func saveNow() { if !gone { saveStore(self) } }

	// A picture of a page, with where it's from: Arc's own "web card", under what's there already. An Easel is one unit wide.
	func place(capture input: UnsafeRawPointer, id: String) {
		func read<T>(_ type: T.Type) -> [String: Any] {
			Dictionary(Mirror(reflecting: input.assumingMemoryBound(to: type).pointee).children.compactMap { part in part.label.map { ($0, part.value) } }, uniquingKeysWith: { first, _ in first })
		}
		let parts = _openExistential(unsafeBitCast(captureType(), to: Any.Type.self), do: read)
		guard let image = parts["image"] as? NSImage, let url = parts["url"] as? URL, image.size.width > 0, image.size.height > 0 else { return }
		func picture(_ image: NSImage) -> [String: Any]? {
			let name = UUID().uuidString
			try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
			guard let file = try? keep(image, name) else { return nil }
			return ["id": ["value": name], "content": ["url": scheme + file], "size": [image.size.width, image.size.height]]
		}
		guard let shown = picture(image) else { return }
		var card: [String: Any] = ["image": shown, "url": url.absoluteString, "dateCaptured": Date().timeIntervalSinceReferenceDate]
		if let title = unwrapped(parts["documentTitleOverride"] as Any) as? String ?? parts["webCaptureTitle"] as? String, !title.isEmpty { card["text"] = title }
		if let icon = unwrapped(parts["favicon"] as Any) as? NSImage, let small = picture(icon) { card["favicon"] = small }
		if let kind = unwrapped(parts["captureType"] as Any) as? any Encodable, let written = encoded(kind) { card["captureType"] = written }
		// The part of the page it shows, which is what makes the card open there.
		if let layout = unwrapped(parts["captureLayoutInfo"] as Any) {
			func inner<T>(_ name: String, _ type: T.Type) -> T? { child(layout, name).flatMap { Mirror(reflecting: $0).children.first?.value as? T } }
			if let size = inner("_webContentSize", CGSize.self), let offset = inner("_webContentOffset", CGPoint.self), let frame = inner("_frameRelativeToViewport", CGRect.self) {
				card["captureLayoutInfo"] = ["webContentSize": [size.width, size.height], "webContentOffset": [offset.x, offset.y],
					"frameRelativeToViewport": ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height]]
			}
		}
		let frames = objects.compactMap { child($0, "position").flatMap { child($0, "frame") } as? CGRect }
		let width = min(0.6, max(0.2, image.size.width / 1000)), top = frames.map(\.maxY).max().map { $0 + 0.04 } ?? 0.12
		let object: [String: Any] = ["id": ["value": id], "editable": true, "content": ["webCard": card], "position": [
			"frame": [[(1 - width) / 2, top], [width, width * image.size.height / image.size.width]], "zIndex": Double(frames.count + 1), "movedToFrontAtTime": Date().timeIntervalSinceReferenceDate]]
		func put<T: Decodable>(_ type: T.Type) -> Bool {
			guard let data = try? JSONSerialization.data(withJSONObject: opened([object])), let made = try? JSONDecoder().decode([T].self, from: data).first else { return false }
			withUnsafePointer(to: made) { add(store, $0) }
			return true
		}
		guard let type = unsafeBitCast(objectType(), to: Any.Type.self) as? any Decodable.Type, put(type) else { return logLine("a capture couldn't be put in one") }
		dirty = true
		changed?()
	}
	/// The address behind a URL of Swift's.
	@objc public static func address(_ url: UnsafeRawPointer) -> URL { url.assumingMemoryBound(to: URL.self).pointee }
}
