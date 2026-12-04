import QtQuick
import Quickshell

// Offscreen harness for the alias editor and action feedback leaves. The
// runner copies this file to a temporary Quickshell root that symlinks this
// checkout's modules and config, so the Loader paths stay relative and no
// module registration or live desktop is involved.
ShellRoot {
  id: harness

  property bool finished: false
  property int failures: 0

  property int savedCount: 0
  property string savedValue: ""
  property int canceledCount: 0
  property int undoCount: 0
  property int dismissCount: 0

  property bool editorReady: false
  property bool feedbackReady: false

  function finish(code) {
    if (harness.finished) return
    harness.finished = true
    globalTimeout.stop()
    Qt.exit(code)
  }

  function fail(message) {
    if (harness.finished) return
    console.log("TEST FAIL: " + message)
    harness.finish(1)
  }

  function check(condition, message) {
    if (!condition) {
      harness.failures++
      console.log("FAIL: " + message)
    }
  }

  function pass() {
    if (harness.failures > 0) {
      console.log("TEST FAIL: " + harness.failures + " check(s)")
      harness.finish(1)
      return
    }
    console.log("TEST PASS")
    harness.finish(0)
  }

  function descendants(item, out) {
    var children = item.children || []
    for (var i = 0; i < children.length; i++) {
      out.push(children[i])
      if (children[i] && children[i].children) harness.descendants(children[i], out)
    }
    return out
  }

  function named(item, name) {
    var all = harness.descendants(item, [])
    for (var i = 0; i < all.length; i++) {
      if (all[i].objectName === name) return all[i]
    }
    return null
  }

  function textNamed(item, text) {
    var all = harness.descendants(item, [])
    for (var i = 0; i < all.length; i++) {
      if (all[i].text === text) return all[i]
    }
    return null
  }

  Loader {
    id: editorLoader

    source: "modules/launcher/LauncherAliasEditor.qml"

    onLoaded: {
      item.saved.connect(function(value) {
        harness.savedCount++
        harness.savedValue = value
      })
      item.canceled.connect(function() { harness.canceledCount++ })
      harness.editorReady = true
    }
  }

  Loader {
    id: feedbackLoader

    source: "modules/launcher/LauncherActionFeedback.qml"

    onLoaded: {
      item.undoRequested.connect(function() { harness.undoCount++ })
      item.dismissed.connect(function() { harness.dismissCount++ })
      harness.feedbackReady = true
    }
  }

  Timer {
    id: globalTimeout

    interval: 10000
    running: true
    onTriggered: harness.fail("timeout")
  }

  Timer {
    interval: 50
    running: true
    onTriggered: harness.start()
  }

  function start() {
    if (!harness.editorReady || !harness.feedbackReady) return
    var editor = editorLoader.item
    editor.width = 360
    editor.title = "Firefox"
    editor.initialValue = "ff"
    editor.opened = true
    Qt.callLater(function() { harness.checkEditor(editor) })
  }

  function checkEditor(editor) {
    var input = harness.named(editor, "aliasInput")

    harness.check(input !== null, "editor exposes a TextInput")
    if (!input) return harness.pass()

    harness.check(editor.heading === "Alias for Firefox", "heading is 'Alias for <title>'")
    harness.check(editor.value === "ff", "opening samples initialValue")
    harness.check(input.text === "ff", "input is seeded")
    harness.check(input.selectedText === "ff", "opening selects the value for replacement")
    // ShellRoot has no active window offscreen, so `focus` is the stable
    // assertion; a real window resolves it to activeFocus.
    harness.check(input.focus === true, "opening focuses the input")
    harness.check(harness.textNamed(editor, "Alias for") !== null, "Alias for prefix renders")
    harness.check(harness.textNamed(editor, "Firefox") !== null, "item title renders")
    harness.check(editor.submitLabel === "Save", "non-empty value offers Save")

    input.text = "firefox"
    editor.submit()
    harness.check(harness.savedCount === 1, "submit emits saved once")
    harness.check(harness.savedValue === "firefox", "saved carries the edited value")

    editor.cancel()
    harness.check(harness.canceledCount === 1, "cancel emits canceled")
    harness.check(input.text === "firefox", "cancel leaves host state untouched")

    editor.opened = false
    harness.check(input.focus === false, "closing releases the input focus")
    editor.initialValue = "ff2"
    editor.opened = true
    Qt.callLater(function() { harness.checkReopen(editor, input) })
  }

  function checkReopen(editor, input) {
    harness.check(editor.value === "ff2", "reopening reseeds initialValue")
    harness.check(input.selectedText === "ff2", "reopening selects the new value")
    harness.check(input.focus === true, "reopening refocuses the input")

    input.text = "   "
    harness.check(editor.submitLabel === "Clear", "empty value offers Clear")
    editor.submit()
    harness.check(harness.savedCount === 2 && harness.savedValue === "",
      "empty submit explicitly clears the alias")

    input.text = "a\nb"
    editor.submit()
    harness.check(harness.savedValue === "a b", "line breaks flatten to spaces")

    editor.width = 240
    harness.check(editor.compact === true, "editor is compact at 240px")
    editor.width = 190
    harness.check(editor.tiny === true, "editor is tiny at 190px")
    editor.height = 56
    harness.check(editor.short === true, "editor is short at 56px")
    editor.width = 360
    editor.height = 0
    editor.title = ""
    harness.check(editor.heading === "Alias", "empty title falls back to Alias")

    var feedback = feedbackLoader.item
    feedback.width = 380
    feedback.message = "Alias saved"
    feedback.undoAvailable = true
    feedback.dismissible = true
    feedback.undoLabel = "Undo"
    feedback.shortcut = "Ctrl Z"
    Qt.callLater(function() { harness.checkFeedback(feedback) })
  }

  function checkFeedback(feedback) {
    var undo = harness.named(feedback, "undoButton")
    var dismiss = harness.named(feedback, "dismissButton")

    harness.check(feedback.implicitHeight >= 34, "feedback keeps a comfortable height")
    harness.check(harness.textNamed(feedback, "Alias saved") !== null, "message renders")
    harness.check(harness.textNamed(feedback, "Undo") !== null, "undo label renders")
    harness.check(undo !== null && undo.visible, "undo button is visible")
    harness.check(dismiss !== null && dismiss.visible, "dismiss button is visible")
    harness.check(feedback.showShortcut === true, "host shortcut is shown")
    harness.check(harness.textNamed(feedback, "Ctrl") !== null
      && harness.textNamed(feedback, "Z") !== null, "shortcut renders as keycaps")

    feedback.requestUndo()
    harness.check(harness.undoCount === 1, "undo request emits once")
    feedback.dismiss()
    harness.check(harness.dismissCount === 1, "dismiss emits once")

    feedback.undoAvailable = false
    harness.check(feedback.showUndo === false, "undo hides without undoAvailable")
    harness.check(feedback.showShortcut === false, "shortcut hides without undo")
    feedback.undoAvailable = true

    feedback.width = 240
    harness.check(feedback.compact === true, "feedback is compact at 240px")
    harness.check(feedback.showShortcut === false, "compact feedback drops keycaps")
    feedback.width = 380
    feedback.shortcut = ""
    harness.check(feedback.showShortcut === false, "no host shortcut means no hint")

    feedback.dismissible = false
    harness.check(feedback.showDismiss === false, "dismiss hides unless host opts in")
    feedback.height = 24
    harness.check(feedback.buttonHeight >= 19, "short feedback keeps a usable button")
    feedback.width = 190
    harness.check(feedback.tiny === true, "feedback is tiny at 190px")

    harness.pass()
  }
}
