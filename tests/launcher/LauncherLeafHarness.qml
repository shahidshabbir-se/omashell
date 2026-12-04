import QtQuick
import Quickshell
import qs.config
import qs.modules.launcher

// Offscreen checks for launcher row, footer, and Actions menu geometry.
// No shell startup or desktop access.
// The runner provides a disposable HOME/XDG_STATE_HOME and picks the phase
// through OMASHELL_LAUNCHER_LEAF_PHASE.
ShellRoot {
  id: harness

  readonly property string phase: String(Quickshell.env("OMASHELL_LAUNCHER_LEAF_PHASE") || "row")

  property bool finished: false

  function finish(code) {
    if (harness.finished) return
    harness.finished = true
    globalTimeout.stop()
    Qt.exit(code)
  }

  function fail(message) {
    if (harness.finished) return
    console.log("TEST FAIL: " + message)
    finish(1)
  }

  function check(condition, message) {
    if (!condition) harness.fail(message)
  }

  function pass() {
    console.log("TEST PASS")
    finish(0)
  }

  // Depth-first collection of items that expose a string `text` property.
  function textItems(item, out) {
    var children = item.children || []
    for (var i = 0; i < children.length; i++) {
      var child = children[i]
      if (child && typeof child.text === "string") out.push(child)
      if (child && child.children) harness.textItems(child, out)
    }
    return out
  }

  function textNamed(item, name) {
    var texts = harness.textItems(item, [])
    for (var i = 0; i < texts.length; i++) {
      if (texts[i].text === name) return texts[i]
    }
    return null
  }

  function colorSum(color) {
    return color.r + color.g + color.b
  }

  function sameColor(a, b) {
    return Math.abs(a.r - b.r) < 0.001
      && Math.abs(a.g - b.g) < 0.001
      && Math.abs(a.b - b.b) < 0.001
      && Math.abs(a.a - b.a) < 0.001
  }

  // Depth-first search for the first item matching a predicate.
  function itemWhere(item, predicate) {
    var children = item.children || []
    for (var i = 0; i < children.length; i++) {
      var child = children[i]
      if (!child) continue
      if (predicate(child)) return child
      var found = harness.itemWhere(child, predicate)
      if (found) return found
    }
    return null
  }

  property var entryData: ({
    title: "Ghostty",
    subtitle: "Setup \u203A Defaults \u203A Terminal",
    type: "Application",
    glyph: "\u25A3",
    icon: ""
  })

  // A real file-backed image keeps the app-icon assertions honest: the row must
  // pass it through untouched instead of tinting it with the glyph color.
  property var iconEntryData: ({
    title: "Music",
    subtitle: "Assets \u203A Fallback",
    type: "Application",
    glyph: "",
    icon: Qt.resolvedUrl("modules/bar/widgets/music/assets/artwork/music-fallback.svg")
  })

  property LauncherResultRow row: LauncherResultRow {
    width: 700
    entry: harness.entryData
  }

  property LauncherResultRow selectedRow: LauncherResultRow {
    width: 700
    selected: true
    entry: harness.entryData
  }

  property LauncherResultRow iconRow: LauncherResultRow {
    width: 700
    entry: harness.iconEntryData
  }

  property LauncherResultRow selectedIconRow: LauncherResultRow {
    width: 700
    selected: true
    outputScale: 1.3333334
    entry: harness.iconEntryData
  }

  property LauncherFooter footer: LauncherFooter {
    width: 700
    currentRow: ({ type: "Application", title: "Ghostty" })
    activationAvailable: true
    actionsAvailable: true
    actionShortcut: "Ctrl K"
    onActionRequested: harness.footerActionCount++
  }

  property int footerActionCount: 0

  property LauncherResultRow narrowRow: LauncherResultRow {
    width: 240
    entry: harness.entryData
  }

  property LauncherResultRow tinyRow: LauncherResultRow {
    width: 180
    entry: harness.entryData
  }

  property LauncherFooter narrowFooter: LauncherFooter {
    width: 300
    currentRow: ({ type: "Application", title: "Ghostty" })
    activationAvailable: true
    actionsAvailable: true
    actionShortcut: "Ctrl K"
  }

  property LauncherActionMenu actionsMenu: LauncherActionMenu {
    opened: harness.phase === "actions"
    width: 320
    height: implicitHeight
    currentIndex: 1
    actions: [
      { id: "open", label: "Open Application", glyph: "\uf35d", shortcut: "Enter", section: "open" },
      { id: "copy", label: "Copy Desktop ID", glyph: "\uf0c5", shortcut: "Ctrl Shift C", section: "copy" }
    ]
  }

  Timer {
    id: globalTimeout

    interval: 10000
    running: true
    onTriggered: harness.fail("timeout in phase " + harness.phase)
  }

  Timer {
    interval: 250
    running: true
    onTriggered: {
      if (harness.phase === "row") harness.checkRow()
      else if (harness.phase === "footer") harness.checkFooter()
      else if (harness.phase === "actions") harness.checkActions()
      else harness.fail("unknown phase " + harness.phase)
    }
  }

  function checkRow() {
    var row = harness.row
    var title = harness.textNamed(row, harness.entryData.title)
    var subtitle = harness.textNamed(row, harness.entryData.subtitle)
    var type = harness.textNamed(row, harness.entryData.type)

    harness.check(title !== null, "row title text missing")
    harness.check(subtitle !== null, "row subtitle text missing")
    harness.check(type !== null, "row type text missing")

    harness.check(subtitle.font.pixelSize < title.font.pixelSize,
      "breadcrumb font " + subtitle.font.pixelSize + " is not smaller than title font " + title.font.pixelSize)
    harness.check(type.font.pixelSize === subtitle.font.pixelSize,
      "type font " + type.font.pixelSize + " does not match breadcrumb font " + subtitle.font.pixelSize)
    harness.check(subtitle.color !== title.color, "breadcrumb color matches title color")
    harness.check(title.width <= Math.ceil(title.implicitWidth), "title is wider than its content")
    harness.check(type.anchors.right === row.right, "type is not right-aligned")
    harness.check(row.implicitHeight >= 30, "row collapsed to " + row.implicitHeight)

    // Inactive, hover, and selected states form one ladder: the quiet tier in
    // every state, opacity lifting with the row, and the glyph hue reserved for
    // selection, everything below the selected emphasis.
    var selectedTitle = harness.textNamed(harness.selectedRow, harness.entryData.title)
    var selectedSubtitle = harness.textNamed(harness.selectedRow, harness.entryData.subtitle)
    var selectedType = harness.textNamed(harness.selectedRow, harness.entryData.type)
    harness.check(selectedTitle !== null && selectedSubtitle !== null && selectedType !== null,
      "selected row text missing")
    // omacast keeps the right-hand type caption on the plain foreground at
    // 0.45 opacity; the breadcrumb keeps its own quiet tier.
    harness.check(harness.sameColor(type.color, Colors.foreground),
      "type caption does not use the theme foreground")
    harness.check(Math.abs(type.opacity - 0.45) < 0.001,
      "type caption is not at omacast’s 0.45 opacity")
    harness.check(harness.colorSum(subtitle.color) < harness.colorSum(selectedSubtitle.color),
      "breadcrumb does not lift when selected")
    harness.check(harness.colorSum(selectedSubtitle.color) < harness.colorSum(selectedTitle.color),
      "selected breadcrumb is as loud as the title")
    harness.check(harness.colorSum(title.color) < harness.colorSum(selectedTitle.color),
      "inactive title is not quieter than the selected title")

    var glyph = harness.textNamed(row, harness.entryData.glyph)
    var selectedGlyph = harness.textNamed(harness.selectedRow, harness.entryData.glyph)
    harness.check(glyph !== null && selectedGlyph !== null, "row glyph missing")
    harness.check(glyph.opacity < selectedGlyph.opacity, "glyph does not lift when selected")

    // Icon colors follow the Omarchy menu reference: the theme foreground at
    // rest, the theme accent only while keyboard-selected. Hover cannot reach
    // the accent because glyphColorFor only reads the selected flag.
    harness.check(harness.sameColor(glyph.color, Colors.foreground),
      "idle glyph is not the theme foreground")
    harness.check(harness.sameColor(selectedGlyph.color, Colors.accent),
      "selected glyph is not the theme accent")
    harness.check(harness.sameColor(row.glyphColorFor(false), Colors.foreground),
      "hover/idle glyph color is not the theme foreground")
    harness.check(!harness.sameColor(row.glyphColorFor(false), Colors.accent),
      "idle or hover glyph turns on the accent")
    harness.check(!harness.sameColor(glyph.color, Colors.blue)
      && !harness.sameColor(glyph.color, Colors.brightBlue),
      "glyph still uses a hard-coded blue tier")
    // Token equality above means a light palette would flow through unchanged;
    // omashell itself ships a single dark palette today.
    harness.check(row.highlighted === false, "inactive row reports highlighted")

    // App images keep their original pixels: same source in every state and no
    // tint property on the Image item.
    var iconImage = harness.itemWhere(harness.iconRow, function(item) {
      return item.source !== undefined
    })
    var selectedIconImage = harness.itemWhere(harness.selectedIconRow, function(item) {
      return item.source !== undefined
    })
    harness.check(iconImage !== null && selectedIconImage !== null, "app icon image missing")
    harness.check(harness.iconRow.iconSource !== "", "app icon fixture did not resolve")
    harness.check(String(iconImage.source) === String(selectedIconImage.source),
      "app icon source changes with selection")
    harness.check(String(iconImage.source) === String(harness.iconRow.iconSource),
      "app icon does not use its original source")
    harness.check(iconImage.opacity === 1 && selectedIconImage.opacity === 1,
      "app icon artwork has been dimmed")
    harness.check(iconImage.width === 24 && iconImage.height === 24,
      "app icon does not use the full 24px slot at default scale")
    harness.check(selectedIconImage.sourceSize.width === 32 && selectedIconImage.sourceSize.height === 32,
      "app icon does not request 32 device pixels at 133% scale")
    harness.check(iconImage.sourceSize.width === iconImage.width
      && iconImage.sourceSize.height === iconImage.height,
      "app icon is not decoded at the offscreen output scale")
    harness.check(harness.iconRow.hasIcon && harness.selectedIconRow.hasIcon,
      "app icon did not load from its original file")
    harness.check(typeof iconImage.color === "undefined",
      "app icon is tinted with a color override")

    // Narrow rows must keep the type hidden and the title elided, not overflow.
    harness.check(harness.narrowRow.implicitHeight >= 30, "narrow row collapsed")
    harness.check(harness.tinyRow.implicitHeight >= 30, "tiny row collapsed")
    var narrowTitle = harness.textNamed(harness.narrowRow, harness.entryData.title)
    var narrowSubtitle = harness.textNamed(harness.narrowRow, harness.entryData.subtitle)
    harness.check(narrowTitle !== null && narrowSubtitle !== null, "narrow row text missing")
    harness.check(narrowTitle.width <= harness.narrowRow.width, "narrow title overflows")
    harness.check(narrowSubtitle.width >= 0, "narrow subtitle has negative width")

    harness.pass()
  }

  function checkActions() {
    var menu = harness.actionsMenu
    var regular = harness.textNamed(menu, "Open Application")
    var grouped = harness.textNamed(menu, "Copy Desktop ID")
    var glyph = harness.textNamed(menu, "\uf0c5")
    var key = harness.textNamed(menu, "Ctrl")
    if (!regular || !grouped || !glyph || !key) return harness.fail("Action rows did not render")

    function centerY(item) { return item.mapToItem(menu, 0, item.height / 2).y }
    var rowDistance = menu.rowHeight + menu.groupGap
    harness.check(Math.abs(centerY(grouped) - centerY(regular) - rowDistance) <= 0.5,
      "Group divider shifts its action label away from the row center")
    harness.check(Math.abs(centerY(grouped) - centerY(glyph)) <= 0.5,
      "Action glyph and label use different row centers")
    harness.check(Math.abs(centerY(grouped) - centerY(key.parent)) <= 0.5,
      "Action keycaps and label use different row centers")
    if (!harness.finished) harness.pass()
  }

  function checkFooter() {
    var footer = harness.footer
    harness.check(footer.implicitHeight >= 34, "footer height " + footer.implicitHeight + " is cramped")
    harness.check(footer.keycapHeight >= 18, "keycaps are " + footer.keycapHeight + "px tall")
    harness.check(footer.keycapRadius >= 4, "keycap radius " + footer.keycapRadius + " is not soft")
    harness.check(footer.labelGap > footer.itemGap, "label/keycap gap is not wider than keycap gap")
    harness.check(footer.actionsHitSlop > 0, "actions hit slop is disabled")

    var keycaps = []
    var texts = harness.textItems(footer, [])
    for (var i = 0; i < texts.length; i++) {
      if (texts[i].text === "\u21B5" || texts[i].text === "Ctrl" || texts[i].text === "K") {
        var parent = texts[i].parent
        if (parent && typeof parent.radius === "number") keycaps.push(parent)
      }
    }
    harness.check(keycaps.length === 3, "expected 3 keycaps, found " + keycaps.length)
    for (var k = 0; k < keycaps.length; k++) {
      harness.check(keycaps[k].border.width === 0 || keycaps[k].border.color.a === 0,
        "keycap " + k + " still draws an outline")
      harness.check(keycaps[k].radius >= 4, "keycap " + k + " is not rounded")
      harness.check(keycaps[k].height === footer.keycapHeight, "keycap " + k + " height drifted")
      harness.check(keycaps[k].width > keycaps[k].height - 1, "keycap " + k + " is narrower than its height")
      harness.check(Math.abs(keycaps[k].color.a - footer.keycapFillOpacity) < 0.001,
        "keycap " + k + " fill alpha drifted")
    }

    // Narrow footer keeps the label but drops the shortcut keys and never
    // crowds the identity mark.
    harness.check(harness.narrowFooter.showActionKeys === false, "narrow footer kept shortcut keycaps")
    harness.check(harness.narrowFooter.showPrimaryKeycap === false, "narrow footer kept the activation keycap")
    harness.check(harness.narrowFooter.implicitHeight >= 32, "narrow footer collapsed")

    harness.footer.actionRequested()
    harness.check(harness.footerActionCount === 1, "action signal did not fire")

    harness.pass()
  }
}
