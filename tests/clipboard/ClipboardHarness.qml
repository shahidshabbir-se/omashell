import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.config
import qs.modules.launcher

// Drives the launcher's clipboard view the way the shell does, and keeps a
// target window around to check that a real paste lands in an app.
ShellRoot {
  Launcher {
    id: launcher
    clipboardEnabled: true
  }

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

  function findItem(item, name) {
    if (item.objectName === name) return item
    for (const child of item.children) {
      const found = findItem(child, name)
      if (found) return found
    }
    return null
  }

  IpcHandler {
    target: "clipboard-test"

    function toggle(): void { launcher.toggleClipboard() }
    function opened(): bool { return launcher.opened && launcher.clipboardView }
    function view(): string { return launcher.viewKind }
    function openLauncher(): void { launcher.open() }
    function ready(): bool { return launcher.clipboardService.ready }
    function showTarget(): void { target.visible = true }
    function targetFocused(): bool { return ToplevelManager.activeToplevel?.title === target.title }
    function pastedText(): string { return pasted.text }
    function historyCount(): int { return launcher.clipboardService.entries.length }
    function detail(): string { return JSON.stringify(launcher.clipboardDetail) }
    function setCapture(enabled: bool): void { launcher.clipboardService.enabled = enabled }

    function flick(velocity: int): void {
      findItem(launcher.view.contentItem, "launcherResults").flick(0, velocity)
    }

    function resultsScroll(): string {
      const list = findItem(launcher.view.contentItem, "launcherResults")
      return JSON.stringify({ active: launcher.view.selected, offset: list.contentY - list.originY, moving: list.moving })
    }

    function selection(): int {
      const view = launcher.view
      const list = findItem(view.contentItem, "launcherResults")
      const delegate = list.itemAtIndex(view.selected)
      if (!delegate || list.moving) return -1
      const top = delegate.y + (delegate.sectionVisible ? view.sectionHeaderHeight : 0)
      if (top < list.contentY - 0.5 || top + view.rowHeight > list.contentY + list.height + 0.5) return -1
      // Assert the row itself paints a selection fill, not just that its index
      // is visible. The previous viewport-space marker could be off-screen.
      const marker = findItem(delegate, "launcherRowSelection")
      const foreground = Colors.foreground
      const expected = Qt.rgba(foreground.r, foreground.g, foreground.b, 0.08)
      return marker && Qt.colorEqual(marker.color, expected) ? view.selected : -1
    }
  }
}
