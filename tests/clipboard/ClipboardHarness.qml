import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.modules.clipboard

ShellRoot {
  ClipboardMenu { id: clipboard; captureEnabled: true }
  FloatingWindow {
    id: target
    title: "Clipboard fixture target"
    visible: false
    implicitWidth: 320
    implicitHeight: 120
    TextEdit {
      id: pasted
      textFormat: TextEdit.PlainText
      anchors.fill: parent
      focus: true
      Keys.priority: Keys.BeforeItem
      Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Insert && event.modifiers === Qt.ShiftModifier) {
          event.accepted = true
          pasted.paste()
        }
      }
    }
  }
  IpcHandler {
    target: "clipboard-test"
    function toggle(): void { clipboard.toggle() }
    function opened(): bool { return clipboard.opened }
    function showTarget(): void { target.visible = true }
    function targetFocused(): bool { return ToplevelManager.activeToplevel?.title === target.title }
    function pastedText(): string { return pasted.text }
    function historyCount(): int { return clipboard.ownEntries }
    function setCapture(enabled: bool): void { clipboard.captureEnabled = enabled }
  }
}
