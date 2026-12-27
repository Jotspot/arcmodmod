import AppKit
import SwiftUI

// What the reader's icon in the address bar opens: Yab's themes and what can be changed in them, in the Mac's own controls.

final class ReaderStyle: ObservableObject {
	static let shared = ReaderStyle()
	var changed: (() -> Void)?
	@Published var prefs = ReaderPrefs.load(from: .standard) {
		didSet {
			guard prefs != oldValue else { return }
			prefs.save(to: .standard)
			changed?()
		}
	}
}

struct ReaderPanel: View {
	@ObservedObject var style: ReaderStyle
	let leave: () -> Void
	@Environment(\.colorScheme) private var scheme
	@State private var customizing: Bool

	init(style: ReaderStyle, customizing: Bool = false, leave: @escaping () -> Void) {
		self.style = style
		self.leave = leave
		_customizing = State(initialValue: customizing)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 14) {
			HStack(spacing: 8) {
				ControlGroup {
					Button { style.prefs.step(-1) } label: { Image(systemName: "textformat.size.smaller") }
						.disabled(style.prefs.look.size <= 0).accessibilityLabel("Smaller text")
					Button { style.prefs.step(1) } label: { Image(systemName: "textformat.size.larger") }
						.disabled(style.prefs.look.size >= ReaderLook.sizes.count - 1).accessibilityLabel("Larger text")
				}
				.fixedSize()
				Spacer(minLength: 0)
				Picker("Appearance", selection: $style.prefs.mode) {
					ForEach(ReaderMode.allCases, id: \.self) { Text($0.title).tag($0) }
				}
				.pickerStyle(.segmented).labelsHidden().fixedSize()
			}
			LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 10) {
				ForEach(ReaderThemeSpec.ordered, id: \.id, content: tile)
			}
			Divider()
			if customizing { controls }
			HStack {
				Button(customizing ? "Less" : "Customize…") { customizing.toggle() }
				if customizing && style.prefs.edited(style.prefs.theme) {
					Button("Reset \(style.prefs.spec.name)") { style.prefs.reset() }
				}
				Spacer()
				Button("Leave Reader", action: leave)
			}
			.controlSize(.regular)
		}
		.padding(16)
		.frame(width: 288)
		.fixedSize(horizontal: false, vertical: true)
	}

	private func tile(_ spec: ReaderThemeSpec) -> some View {
		let colors = style.prefs.colors(spec.id, dark: style.prefs.isDark(system: scheme == .dark)), look = style.prefs.look(spec.id)
		let picked = style.prefs.theme == spec.id
		return Button { style.prefs.theme = spec.id } label: {
			VStack(spacing: 4) {
				Text("Aa")
					.font(look.font.font(size: 21, weight: look.bold ? .bold : spec.fontWeight))
					.foregroundColor(color(colors.text))
					.frame(maxWidth: .infinity).frame(height: 46)
					.background(color(colors.background))
					.clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
					.overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(picked ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: picked ? 2 : 1))
				Text(spec.name).font(.system(size: 11)).foregroundColor(picked ? .primary : .secondary)
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityAddTraits(picked ? .isSelected : [])
	}

	private var controls: some View {
		Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
			GridRow {
				Text("Font")
				Picker("Font", selection: look(\.font)) {
					ForEach(ReaderFont.allCases, id: \.self) { Text($0 == .site ? "The site’s" : $0.title).tag($0) }
				}
				.labelsHidden()
			}
			GridRow { Text("Lines"); Slider(value: look(\.line), in: ReaderLook.lines).accessibilityLabel("Line spacing") }
			GridRow { Text("Letters"); Slider(value: whole(\.letter), in: ReaderLook.letters).accessibilityLabel("Letter spacing") }
			GridRow { Text("Words"); Slider(value: whole(\.word), in: ReaderLook.words).accessibilityLabel("Word spacing") }
			GridRow { Text("Margins"); Slider(value: whole(\.margins), in: ReaderLook.marginRange).accessibilityLabel("Margins") }
			GridRow {
				Text("")
				VStack(alignment: .leading, spacing: 6) {
					Toggle("Bold text", isOn: look(\.bold))
					Toggle("Justify text", isOn: look(\.justify))
					Toggle("Wide page", isOn: $style.prefs.wide)
				}
			}
		}
		.controlSize(.small)
		.font(.system(size: 12))
	}

	private func look<Value>(_ path: WritableKeyPath<ReaderLook, Value>) -> Binding<Value> {
		Binding { style.prefs.look[keyPath: path] } set: { value in style.prefs.change { $0[keyPath: path] = value } }
	}
	private func whole(_ path: WritableKeyPath<ReaderLook, Int>) -> Binding<Double> {
		Binding { Double(style.prefs.look[keyPath: path]) } set: { value in style.prefs.change { $0[keyPath: path] = Int(value.rounded()) } }
	}
	private func color(_ hex: String) -> Color {
		let rgb = UInt32(hex.dropFirst(), radix: 16) ?? 0
		return Color(.sRGB, red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
	}
}

/// What Reader.m needs from the Swift above.
@objc(ArcModReaderKit)
public final class ArcModReaderKit: NSObject {
	@objc public static var script: String { Reader.script }
	@objc public static var enter: String { Reader.enter(ReaderStyle.shared.prefs) }
	@objc public static var leave: String { Reader.leave }
	@objc public static var showing: String { Reader.showing }
	@objc public static var look: String { Reader.configure(ReaderStyle.shared.prefs) }
	@objc public static func panel(customizing: Bool, changed: @escaping () -> Void, leave: @escaping () -> Void) -> NSViewController {
		ReaderStyle.shared.changed = changed
		let controller = NSHostingController(rootView: ReaderPanel(style: .shared, customizing: customizing, leave: leave))
		controller.sizingOptions = .preferredContentSize
		return controller
	}
}
