import QtQuick

// Two stacked images: the next clip decodes hidden while the current one stays
// up, so arrowing through entries never flashes an empty pane. Kept free of
// Quickshell imports so tests/clipboard/run-preview-render-test.sh can render it
// with the plain Qt `qml` runtime.
Item {
  id: root

  // Absolute path of the blob to preview, or "" when the entry is not an image.
  property string imagePath: ""
  property int fillMode: Image.PreserveAspectFit

  readonly property string wanted: root.imagePath
    ? "file://" + root.imagePath.split("/").map(encodeURIComponent).join("/") : ""
  property int front: 0

  function itemStatus(index) {
    const item = images.itemAt(index)
    return item ? item.status : -1
  }

  onWantedChanged: {
    const back = images.itemAt(1 - root.front)
    if (back) back.source = root.wanted
  }

  Repeater {
    id: images
    model: 2

    Image {
      required property int index
      anchors.fill: parent
      visible: index === root.front && root.wanted !== ""
      fillMode: root.fillMode
      asynchronous: true
      // No frame cache: a 4K screenshot would otherwise stay resident for the
      // life of the shell. Decoding at twice the pane keeps it crisp.
      cache: false
      sourceSize.width: Math.max(1, Math.round(width * 2))
      sourceSize.height: Math.max(1, Math.round(height * 2))
      Component.onCompleted: if (index === 0) source = root.wanted
      // Image.source is a QUrl, so it never compares strictly equal to the
      // string that was requested; compare the string form. Swap only once the
      // requested image is decoded, and only to the item that actually holds
      // it, so a slower earlier decode cannot win the race.
      onStatusChanged: if (status === Image.Ready && index !== root.front
        && String(source) === root.wanted) root.front = index
    }
  }
}
