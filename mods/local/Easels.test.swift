// The parts of Easels.test.m that need Swift.
import AppKit
import Combine

private func child(_ value: Any, _ name: String) -> Any? { Mirror(reflecting: value).children.first { $0.label == name }?.value }

@_cdecl("ArcModTestTools") public func tools(_ editor: NSViewController) -> UnsafeMutableRawPointer? {
	guard let first = editor.children.first, let held = child(first, "$__lazy_storage_$_pickerState"), let state = child(held, "some") else { return nil }
	return Unmanaged.passUnretained(state as AnyObject).toOpaque()
}
@_cdecl("ArcModTestLink") public func link(_ url: NSURL, _ then: @convention(block) (UnsafeRawPointer) -> Void) { withUnsafePointer(to: url as URL) { then($0) } }

// MARK: - Arc's patched code, asked the way Arc asks it

private func type(_ pointer: UnsafeRawPointer) -> Any.Type { unsafeBitCast(pointer, to: Any.Type.self) }
private func wait(_ done: () -> Bool) { let end = Date() + 4; while !done() && Date() < end { RunLoop.main.run(until: Date() + 0.02) } }
private var kept: [AnyCancellable] = []
private func first<T>(_ publisher: UnsafeMutableRawPointer, _: T.Type) -> T? {
	var got: T?
	unsafeBitCast(publisher, to: AnyPublisher<T, Never>.self).first().sink { got = $0 }.store(in: &kept)
	wait { got != nil }
	return got
}

/// A note of Arc's own type, from its own file format.
@_cdecl("ArcModTestNote") public func note(_ kind: UnsafeRawPointer, _ json: NSString, _ then: @convention(block) (UnsafeRawPointer) -> Void) -> Bool {
	func read<T: Decodable>(_: T.Type) -> Bool {
		guard let value = try? JSONDecoder().decode(T.self, from: (json as String).data(using: .utf8)!) else { return false }
		withUnsafePointer(to: value) { then($0) }
		return true
	}
	guard let known = type(kind) as? any Decodable.Type else { return false }
	return read(known)
}
/// Whether something came of saving one: 0 is on this Mac.
@_cdecl("ArcModTestSaved") public func saved(_ publisher: UnsafeMutableRawPointer) -> Int { first(publisher, UInt8.self).map(Int.init) ?? -1 }
/// Whether it's done, without a value that can be read.
@_cdecl("ArcModTestDone") public func finished(_ publisher: UnsafeMutableRawPointer) -> Bool { first(publisher, Void.self) != nil }
/// Whether it ended well, for one that can fail and may give nothing.
@_cdecl("ArcModTestEnded") public func ended(_ publisher: UnsafeMutableRawPointer) -> Bool {
	var well: Bool?
	unsafeBitCast(publisher, to: AnyPublisher<Void, Error>.self).sink { if case .finished = $0 { well = true } else { well = false } } receiveValue: { _ in }.store(in: &kept)
	wait { well != nil }
	return well ?? false
}
/// The title of the note that comes.
@_cdecl("ArcModTestLoaded") public func loaded(_ publisher: UnsafeMutableRawPointer, _ kind: UnsafeRawPointer) -> NSString? {
	func title<T>(_: T.Type) -> NSString? { first(publisher, T.self).flatMap { child($0, "title") }.flatMap { child($0, "value") as? NSString } }
	return _openExistential(type(kind), do: title)
}

private struct Listed<T> { let id: String; let entry: T }
private final class Box: @unchecked Sendable { // written once, from another thread
	private let lock = NSLock()
	private var all: [[String: Any]]?
	var got: [[String: Any]]? { lock.withLock { all } }
	func put(_ value: [[String: Any]]) { lock.withLock { all = value } }
}
// One of the Library's lists, read as Arc's own type of entry.
private func list<T>(_ kind: T.Type, _ stream: AsyncStream<[Any]>) -> [[String: Any]] {
	let typed = unsafeBitCast(stream, to: AsyncStream<[Listed<T>]>.self), box = Box()
	Task.detached {
		var turns = typed.makeAsyncIterator()
		let all = await turns.next()?.map { item in Dictionary(uniqueKeysWithValues: Mirror(reflecting: item.entry).children.map { ($0.label ?? "", $0.value) }) } ?? []
		box.put(all)
	}
	wait { box.got != nil }
	return box.got ?? []
}
@_silgen_name("ArcModTestStream") private func stream(_ which: Int32) -> AsyncStream<[Any]>
@_cdecl("ArcModTestLibrary") public func library(_ which: Int32, _ kind: UnsafeRawPointer) -> NSArray {
	func read<T>(_ kind: T.Type) -> [[String: Any]] { list(kind, stream(which)) }
	return _openExistential(type(kind), do: read) as NSArray
}

/// EaselClient.EaselCaptureInput, as Arc makes one from a right-clicked picture. The field offsets are Arc's.
@_cdecl("ArcModTestCapture") public func capture(_ kind: UnsafeRawPointer, _ participant: @convention(block) (UnsafeMutableRawPointer) -> Void, _ image: NSImage, _ then: @convention(block) (UnsafeRawPointer) -> Void) {
	func make<T>(_: T.Type) {
		let place = UnsafeMutableRawPointer.allocate(byteCount: MemoryLayout<T>.size + 16, alignment: 16)
		let offset = { Int(kind.load(fromByteOffset: 0x10 + $0 * 4, as: Int32.self)) }
		memset(place, 0, MemoryLayout<T>.size + 16)
		(place + offset(0)).initializeMemory(as: NSImage.self, to: image)
		participant(place + offset(1))
		(place + offset(2)).initializeMemory(as: String.self, to: "A page with a picture")
		(place + offset(3)).initializeMemory(as: NSImage?.self, to: nil)
		(place + offset(4)).initializeMemory(as: URL.self, to: URL(string: "https://example.com/page")!)
		(place + offset(5)).initializeMemory(as: String?.self, to: nil)
		(place + offset(6) + 64).storeBytes(of: 1, as: UInt8.self) // no layout: eight numbers, and whether they're there
		(place + offset(7)).storeBytes(of: 2, as: UInt8.self) // no kind, of two
		then(place)
	}
	_openExistential(type(kind), do: make)
}
@_cdecl("ArcModTestPalette") public func palette(_ easel: NSString) -> NSString {
	guard let store = EaselStore.named(easel as String), let document = child(store, "document").flatMap({ child($0, "some") }), let palette = child(document, "palette") else { return "?" }
	return "\(palette)" as NSString
}
private var texts: [String] = [] // kept, as only their words are passed on
@_cdecl("ArcModTestWordsOf") public func words(_ text: NSString, _ to: UnsafeMutablePointer<UInt>) { var own = text as String; own.makeContiguousUTF8(); texts.append(own); let both = unsafeBitCast(own, to: (UInt, UInt).self); to[0] = both.0; to[1] = both.1 }
@_cdecl("ArcModTestAdopt") public func adopt() -> Int { LocalLibrary.adoptNotes() }

/// What an Easel tells its tab, listened to as the tab does: EaselClient.EaselAction's first case has the title.
@_silgen_name("ArcModEaselActionType") private func actionKind() -> UnsafeRawPointer
@_cdecl("ArcModTestTitle") public func title(_ publisher: UnsafeMutableRawPointer) -> NSString? {
	let box = Box()
	func listen<T>(_: T.Type) -> AnyCancellable {
		unsafeBitCast(Unmanaged<AnyObject>.fromOpaque(publisher).takeRetainedValue(), to: AnyPublisher<T, Never>.self).sink { action in
			let told = Mirror(reflecting: action).children.first
			box.put([[told?.label ?? "": told.flatMap { Mirror(reflecting: $0.value).children.first?.value } ?? "none"]])
		}
	}
	let listening = _openExistential(type(actionKind()), do: listen)
	wait { box.got != nil }
	listening.cancel()
	return box.got?.first?["onUpdateTitle"] as? NSString
}

/// What Arc's own getOrCreateReferralCode gives, called as Swift calls it: a function pointer of an async function, and no context.
@_cdecl("ArcModTestGift") public func gift(_ function: UnsafeRawPointer) -> NSString? {
	struct Closure { let function: UnsafeRawPointer; let context: UnsafeRawPointer? }
	let box = Box()
	let pair = Closure(function: function, context: nil)
	let ask = withUnsafePointer(to: pair) { UnsafeRawPointer($0).load(as: (@Sendable () async throws -> GiftCode).self) }
	Task.detached { box.put([["code": (try? await ask())?.code ?? "?"]]) }
	wait { box.got != nil }
	return box.got?.first?["code"] as? NSString
}
@_cdecl("ArcModTestText") public func text(_ low: UInt, _ high: UInt) -> NSString { unsafeBitCast((low, high), to: String.self) as NSString }
