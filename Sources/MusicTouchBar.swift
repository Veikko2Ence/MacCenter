import AppKit

@MainActor final class MusicTouchBar: NSObject {
  let bar = NSTouchBar()
  private let popover = NSPopoverTouchBarItem(identifier: .init("local.kirill.MacCenter.music"))
  private let music: MusicController
  private let toggle = NSButton()
  private let label = NSTextField(labelWithString: "")
  init(music: MusicController) {
    self.music = music
    super.init()
    let spacer = NSTouchBarItem.Identifier.flexibleSpace
    bar.defaultItemIdentifiers = [spacer, popover.identifier]
    bar.templateItems = [popover]
    popover.collapsedRepresentationImage = NSImage(
      systemSymbolName: "music.note", accessibilityDescription: "Музыка")
    popover.customizationLabel = "Музыка"
    popover.showsCloseButton = true
    let controls = NSCustomTouchBarItem(identifier: .init("local.kirill.MacCenter.transport"))
    let prev = NSButton()
    let next = NSButton()
    for (button, action, symbol, title) in [
      (prev, MusicCommand.previous, "backward.fill", "Предыдущий трек"),
      (toggle, .toggle, "playpause.fill", "Воспроизведение или пауза"),
      (next, .next, "forward.fill", "Следующий трек"),
    ] {
      button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
      button.title = ""
      button.setAccessibilityLabel(title)
      button.target = self
      button.action = #selector(press(_:))
      button.tag = action.rawValue
      button.widthAnchor.constraint(equalToConstant: 55).isActive = true
    }
    label.lineBreakMode = .byTruncatingTail
    label.widthAnchor.constraint(lessThanOrEqualToConstant: 192).isActive = true
    controls.view = NSStackView(views: [prev, toggle, next, label])
    let expanded = NSTouchBar()
    expanded.templateItems = [controls]
    expanded.defaultItemIdentifiers = [spacer, controls.identifier, spacer]
    popover.popoverTouchBar = expanded
    update()
  }
  func update() {
    label.stringValue = music.playback.track?.title ?? "Музыка"
    let symbol =
      music.playback.track == nil
      ? "playpause.fill" : music.playback.pausedAt == nil ? "pause.fill" : "play.fill"
    toggle.image = NSImage(
      systemSymbolName: symbol, accessibilityDescription: "Воспроизведение или пауза")
  }
  @objc private func press(_ button: NSButton) {
    if let command = MusicCommand(rawValue: button.tag) { music.perform(command) }
  }
  func open() { popover.showPopover(nil) }
}
