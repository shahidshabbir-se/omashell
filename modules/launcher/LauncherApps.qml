import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "LauncherApps.js" as Apps

// Application source for the launcher.
//
// Public API:
//   readonly property var entries   sorted descriptors:
//                                   { id, name, title, description, subtitle,
//                                     genericName, comment, icon, keywords,
//                                     categories, startupClass, runInTerminal,
//                                     exec }
//                                   Empty until the first visibility probe
//                                   has completed or timed out.
//   readonly property bool ready    the first visibility probe completed
//                                   or timed out
//   readonly property bool terminalAvailable
//   readonly property string lastError
//   function activate(id, forceNew) bool
//   function refresh()
//
// `id` is the exact Quickshell DesktopEntries id (for example
// "org.telegram.desktop" for org.telegram.desktop.desktop). Do not add or
// strip a .desktop suffix.
//
// activate() focuses an existing window unless forceNew is true (Shift+Enter
// in the UI), and returns false with lastError set when nothing was launched.
// Descriptors deliberately omit the argv command because LauncherModel treats
// an application's `command`/`action` field as a launcher command string.
Scope {
  id: root

  readonly property var entries: {
    if (!root.probed) return []
    root.revision
    return Apps.entriesFrom(DesktopEntries.applications.values, root.hiddenIds)
  }
  readonly property bool ready: root.probed
  readonly property bool terminalAvailable: Array.isArray(root.terminal) && root.terminal.length > 0
  readonly property string lastError: root.error
  readonly property string helperPath: decodeURIComponent(
    String(Qt.resolvedUrl("launcher_apps.py")).replace(/^file:\/\//, ""))

  property int revision: 0
  property bool probed: false
  property bool refreshPending: false
  property string error: ""
  property var hiddenIds: ({})
  property var terminal: []

  signal activationFailed(string message)

  function startProbe() {
    if (probe.running) {
      root.refreshPending = true
      return
    }
    root.refreshPending = false
    probe.running = true
  }

  function refresh() {
    root.revision++
    root.startProbe()
    // Window classes are only in lastIpcObject after a clients refresh.
    try { Hyprland.refreshToplevels() } catch (error) {}
  }

  function applyProbe(code, output, errorOutput) {
    var parsed = Apps.parseProbe(output)
    if (code !== 0) {
      var detail = Apps.stringList(errorOutput).join(" ").trim()
      root.error = "Application helper failed" + (detail ? ": " + detail : "")
      if (!root.probed) {
        root.hiddenIds = ({})
        root.terminal = []
      }
    } else if (parsed.error) {
      root.error = "Application helper failed: " + parsed.error
      if (!root.probed) {
        root.hiddenIds = ({})
        root.terminal = []
      }
    } else {
      root.hiddenIds = parsed.hidden
      root.terminal = parsed.terminal || []
      root.error = ""
    }
    root.probed = true
    if (root.refreshPending) {
      root.refreshPending = false
      Qt.callLater(function() { root.startProbe() })
    }
  }

  function fail(message) {
    root.error = String(message || "Could not launch application")
    root.activationFailed(root.error)
    return false
  }

  function desktopEntryFor(id) {
    var key = Apps.desktopId(id)
    if (!key) return null
    // byId is an exact lookup first, then a case-insensitive one. The exact
    // id keeps org.telegram.desktop distinct from org.telegram.
    return DesktopEntries.byId(key) || null
  }

  function windowSnapshot() {
    var out = []
    var values = []
    try { values = Hyprland.toplevels.values || [] } catch (error) { return out }
    for (var i = 0; i < values.length; i++) {
      var toplevel = values[i]
      var ipc = toplevel && toplevel.lastIpcObject ? toplevel.lastIpcObject : ({})
      var appId = ""
      try {
        if (toplevel && toplevel.wayland) appId = String(toplevel.wayland.appId || "")
      } catch (error) {}
      out.push({
        address: String((toplevel && toplevel.address) || ipc.address || ""),
        className: String(ipc.class || ""),
        initialClass: String(ipc.initialClass || ""),
        appId: appId,
        title: String((toplevel && toplevel.title) || ipc.title || ""),
        focusHistoryID: Number(ipc.focusHistoryID)
      })
    }
    return out
  }

  function focusExisting(entry) {
    var window = Apps.focusableWindow(root.windowSnapshot(), entry)
    if (!window) return false
    var request = Apps.focusDispatch(window.address, Hyprland.usingLua === true)
    if (!request) return false
    try {
      Hyprland.dispatch(request)
      return true
    } catch (error) {
      return false
    }
  }

  function detach(context) {
    try {
      Quickshell.execDetached(context)
      return true
    } catch (error) {
      return root.fail("Could not start " + String(context.command[0] || "application") + ": " + error)
    }
  }

  function launchEntry(entry) {
    var desktop = root.desktopEntryFor(entry.id)
    if (!desktop) return root.fail("Application is no longer available: " + entry.id)

    var command = Apps.argvList(desktop.command)
    if (!command.length) return root.fail("Application has no executable command: " + entry.id)

    var context = { command: command }
    if (desktop.workingDirectory) context.workingDirectory = String(desktop.workingDirectory)

    if (desktop.runInTerminal || entry.runInTerminal) {
      var argv = Apps.terminalCommand(root.terminal, command)
      if (!argv) {
        return root.fail("No terminal emulator found. Set TERMINAL or install one to run "
          + entry.name + ".")
      }
      context.command = argv
      return root.detach(context)
    }

    // DesktopEntry.execute() is Quickshell's own detached launch path. It
    // ignores Terminal=true, which the branch above handles.
    try {
      desktop.execute()
      return true
    } catch (error) {
      return root.detach(context)
    }
  }

  function activate(id, forceNew) {
    root.error = ""
    var entry = Apps.findEntry(root.entries, id)
    if (!entry) return root.fail("Application is not in the launcher: " + String(id))
    if (forceNew !== true && root.focusExisting(entry)) return true
    return root.launchEntry(entry)
  }

  Process {
    id: probe
    command: ["python3", root.helperPath, "probe"]
    stdout: StdioCollector { id: probeOutput }
    stderr: StdioCollector { id: probeError }
    onExited: function(code) {
      root.applyProbe(code, probeOutput.text, probeError.text)
    }
  }

  // Do not let a broken helper hold the launcher open. The unfiltered
  // DesktopEntries list remains usable if this fires.
  Timer {
    interval: 3000
    running: !root.probed
    onTriggered: {
      if (root.probed) return
      root.error = "Application visibility helper did not respond"
      root.probed = true
    }
  }

  // DesktopEntries updates entry objects in place on a rescan, so force the
  // entries binding to rebuild immediately, then re-read OnlyShowIn/NotShowIn
  // because a desktop file may have appeared, disappeared, or changed.
  // Quickshell 0.3.2's scanner only watches application directories, so an
  // in-place content edit that does not touch the directory is not signaled.
  Connections {
    target: DesktopEntries
    function onApplicationsChanged() {
      root.revision++
      root.startProbe()
    }
  }

  Component.onCompleted: root.refresh()
}
