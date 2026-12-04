import QtQuick
import qs.modules.clipboard

// Drives the real clipboard preview component with the plain Qt `qml` runtime.
// run-preview-render-test.sh renders it offscreen, so the crossfade logic that
// decides which image is on screen is covered without a compositor.
Window {
  id: win
  visible: true
  width: 240
  height: 180
  color: "black"

  readonly property string fixture: String(Qt.resolvedUrl("fixtures/preview.png")).replace(/^file:\/\//, "")
  property int failures: 0
  property int exitCode: 1

  ImagePreview {
    id: preview
    anchors.fill: parent
    imagePath: ""
  }

  // Exit codes are the only reliable failure channel: this runtime discards
  // console output, so the test script maps them to messages.
  function fail(stage, reason, code) {
    win.failures++
    win.exitCode = code
    console.error("preview render: " + stage + ": " + reason)
  }

  // The regression this guards: the pane asked for an image but kept showing the
  // empty front item, so the preview stayed blank.
  function expectShown(stage) {
    if (preview.wanted === "") return win.fail(stage, "no image was requested", 2)
    const status = preview.itemStatus(preview.front)
    if (status !== Image.Ready)
      return win.fail(stage, "front image status " + status + " (Ready is " + Image.Ready + ")", 3)
    win.contentItem.grabToImage(function(result) { result.saveToFile(stage + ".png") })
  }

  Timer {
    interval: 300
    running: true
    onTriggered: preview.imagePath = win.fixture
  }
  Timer {
    interval: 1500
    running: true
    onTriggered: win.expectShown("cold")
  }
  // Selecting a text entry clears the preview, then going back to the image is a
  // cache hit, which reaches Ready before the next event loop turn.
  Timer {
    interval: 1700
    running: true
    onTriggered: preview.imagePath = ""
  }
  Timer {
    interval: 1900
    running: true
    onTriggered: preview.imagePath = win.fixture
  }
  Timer {
    interval: 3100
    running: true
    onTriggered: win.expectShown("cached")
  }
  Timer {
    interval: 3800
    running: true
    onTriggered: Qt.exit(win.failures === 0 ? 0 : win.exitCode)
  }
}
