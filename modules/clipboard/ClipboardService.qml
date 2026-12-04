import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "vendor/ClipboardHistory.js" as History

// Clipboard history: capture, storage and Wayland transport.
//
// One long-lived `wl-paste --watch` process runs a capture script that prints
// one JSON observation per copy, the same design as omacast's
// services/ClipboardWatcher.qml. Images and long text become content-addressed
// files beside the history; short text travels inline. Password-manager
// selections are skipped before anything is read or written, and copies are
// made and pasted through wl-copy so no clipboard content reaches a command
// line. The history is private (0700 directory, 0600 file under $XDG_STATE_HOME).
Scope {
  id: root

  property bool enabled: false
  property string duration: "P1W"
  property var disabledApplications: []

  // The history is only a view of the model here; sections, dedupe, pin order,
  // retention and action titles come from the vendored omacast model.
  property var entries: []
  property string error: ""
  property bool ready: false

  property bool prepared: false
  property bool prepareFailed: false
  // The selection already on the clipboard when the watcher starts is old news.
  property bool firstObservation: true
  property bool reaping: false
  property bool stopping: false
  property bool dirty: false
  property bool saving: false
  property var pendingRemovals: []
  property var savingRemovals: []
  property string selfHash: ""
  property double selfAt: 0

  readonly property bool listening: root.enabled && root.ready
  readonly property string directory: {
    const stateHome = Quickshell.env("XDG_STATE_HOME") || ""
    const home = Quickshell.env("HOME") || ""
    const base = stateHome.startsWith("/") ? stateHome : home.startsWith("/") ? home + "/.local/state" : ""
    return base ? base.replace(/\/+$/, "") + "/omashell/clipboard" : ""
  }

  readonly property var blockedApplications: ["org.keepassxc.KeePassXC", "keepassxc", "Bitwarden",
    "com.bitwarden.desktop", "1Password", "com.1password.1password", "org.gnome.seahorse.Application",
    "org.gnome.seahorse", "seahorse"]
    .concat(Array.isArray(root.disabledApplications) ? root.disabledApplications : [])

  // Our own write comes back through the watcher; it moves the entry up without
  // counting as a new copy or changing its source.
  signal copied()

  function activeApp() {
    const toplevel = ToplevelManager.activeToplevel
    const appId = toplevel ? String(toplevel.appId || "") : ""
    if (!appId) return null
    const entry = DesktopEntries.heuristicLookup(appId)
    return { appId: appId, name: entry && entry.name ? String(entry.name) : appId }
  }

  function blobName(path) {
    const prefix = root.directory + "/"
    const raw = String(path || "")
    if (!prefix || !raw.startsWith(prefix)) return ""
    const name = raw.slice(prefix.length)
    return /^([0-9a-f]{32}\.(png|jpg|webp|gif|bmp)|text-[0-9a-f]{32}\.txt)$/.test(name) ? name : ""
  }

  function valid(entry) {
    if (!entry || typeof entry.id !== "string" || typeof entry.hash !== "string") return false
    if (!/^[0-9a-f]{32}$/.test(entry.hash)) return false
    if (!Number.isFinite(entry.createdAt) || !Number.isFinite(entry.updatedAt)) return false
    if (entry.type === "image") return !!root.blobName(entry.path) && typeof entry.mime === "string"
    if (entry.type !== "text") return false
    if (typeof entry.text !== "string") return false
    return entry.path === undefined || entry.path === null || !!root.blobName(entry.path)
  }

  // ─── Storage ──────────────────────────────────────────────────────────────

  function load(text) {
    if (root.ready) return
    try {
      const document = JSON.parse(text)
      if (document.version !== 1 || !Array.isArray(document.entries))
        throw new Error("unsupported clipboard history")
      const seen = new Set()
      root.entries = document.entries.filter(function(entry) {
        if (!root.valid(entry) || seen.has(entry.id)) return false
        seen.add(entry.id)
        return true
      })
      root.ready = true
    } catch (_) {
      root.prepareFailed = true
      root.error = "Clipboard history is unreadable; the saved file was left untouched."
    }
  }

  function update(next, removals) {
    if (!root.ready) return false
    const pruned = History.prune(next, Date.now(), root.duration)
    root.pendingRemovals = root.pendingRemovals.concat(
      History.orphanedPaths(root.entries.concat(removals || []), pruned.entries))
    root.entries = pruned.entries
    root.dirty = true
    saveTimer.restart()
    return true
  }

  function prune() {
    if (!root.ready) return
    const before = root.entries
    const result = History.prune(before, Date.now(), root.duration)
    if (result.removed.length) root.update(result.entries, result.removed)
  }

  // Only files this store owns, whatever the document says.
  function dropFiles(paths) {
    const names = []
    for (let i = 0; i < paths.length; i++) {
      const name = root.blobName(paths[i])
      if (name !== "" && names.indexOf(name) < 0) names.push(name)
    }
    if (names.length) Quickshell.execDetached(root.helper.concat(names))
  }

  function flush() {
    if (!root.ready || !root.dirty || root.saving) return
    root.saving = true
    root.dirty = false
    root.savingRemovals = root.pendingRemovals
    root.pendingRemovals = []
    try {
      file.setText(JSON.stringify({ version: 1, entries: root.entries }) + "\n")
    } catch (_) {
      // The shell is going away and the store went with it.
      root.saving = false
    }
  }

  // ─── Capture ──────────────────────────────────────────────────────────────

  function record(line) {
    if (!root.ready) return
    var observation
    try { observation = JSON.parse(line) } catch (_) { return }
    if (!observation || typeof observation.hash !== "string" || !/^[0-9a-f]{32}$/.test(observation.hash)) return

    // The selection that was already there when the watcher started is old news.
    const initial = root.firstObservation
    root.firstObservation = false
    if (initial && root.entries.some(entry => entry.hash === observation.hash)) return
    delete observation.initial

    const source = root.activeApp()
    if (History.isDisabledSource(source, root.blockedApplications)) {
      root.dropFiles([observation.path])
      return
    }
    observation.source = source

    const now = Date.now()
    const self = observation.hash === root.selfHash && now - root.selfAt < 5000
    const id = now.toString(36) + Math.floor(Math.random() * 1e6).toString(36)
    const before = root.entries
    const result = History.add(before, observation, now, id, self)
    if (!root.valid(result.entry)) {
      root.dropFiles([observation.path])
      return
    }
    root.update(result.entries, [observation])
  }

  // ─── Transport ────────────────────────────────────────────────────────────

  // Puts an entry back on the clipboard, and pastes it into the focused app when
  // asked. The host closes its window first; the script waits for the compositor
  // to hand focus back before sending the paste key.
  function write(entry, paste) {
    if (!root.valid(entry)) return false
    // One slot, like omacast's writer: a request that arrives while a copy is
    // still running replaces the queued one instead of being dropped.
    if (writer.running) {
      writer.queued = { entry: entry, paste: paste === true }
      return true
    }
    root.selfHash = entry.hash
    root.selfAt = Date.now()
    const mime = entry.mime === "text/uri-list" || entry.type === "image" ? String(entry.mime || "") : ""
    const file = entry.path ? String(entry.path) : ""
    writer.pendingText = file === "" ? String(entry.text || "") : ""
    writer.stdinEnabled = file === ""
    writer.command = ["bash", "-c", paste === true ? root.pasteScript : root.copyScript,
      "omashell-clipboard", mime, file]
    writer.running = true
    return true
  }

  function setPinned(id, pinned) {
    const entries = History.setPinned(root.entries, String(id), pinned === true)
    return root.update(entries)
  }

  function remove(id) {
    const key = String(id)
    return root.update(root.entries.filter(entry => entry.id !== key))
  }

  function clearUnpinned() {
    return root.update(root.entries.filter(entry => typeof entry.pinned === "number"))
  }

  // ─── Leaves ───────────────────────────────────────────────────────────────

  Component.onCompleted: {
    root.prune()
    root.restartCapture()
  }

  Component.onDestruction: root.flush()

  onDurationChanged: root.prune()

  // Prepare and load regardless of recording: the history stays readable when
  // capture is turned off.
  Process {
    running: root.directory !== "" && !root.prepared && !root.prepareFailed
    command: ["bash", "-c",
      'mkdir -p -m 700 -- "$1" && chmod 700 -- "$1" && [ "$(stat -c %u:%a -- "$1")" = "$(id -u):700" ]',
      "omashell-clipboard", root.directory]
    onExited: function(code) {
      if (code === 0) root.prepared = true
      else {
        root.prepareFailed = true
        root.error = "Could not open a private clipboard directory."
      }
    }
  }

  FileView {
    id: file

    path: root.prepared ? root.directory + "/clipboard.json" : ""
    printErrors: false
    atomicWrites: true
    onLoaded: root.load(text())
    onLoadFailed: function(error) {
      if (error === FileViewError.FileNotFound) root.ready = true
      else {
        root.prepareFailed = true
        root.error = "Could not read clipboard history; the saved file was left untouched."
      }
    }
    onSaved: {
      root.saving = false
      root.error = ""
      root.dropFiles(root.savingRemovals)
      root.savingRemovals = []
      if (root.dirty) saveTimer.restart()
    }
    onSaveFailed: {
      root.saving = false
      root.dirty = true
      root.pendingRemovals = root.pendingRemovals.concat(root.savingRemovals)
      root.savingRemovals = []
      root.error = "Could not save clipboard history."
    }
  }

  Timer { id: saveTimer; interval: 200; onTriggered: root.flush() }
  Timer { interval: 3600000; repeat: true; running: root.ready; onTriggered: root.prune() }

  // $1 is the clipboard directory. The text limit matches
  // ClipboardHistory.INLINE_TEXT_LIMIT; hashes are content hashes, as upstream.
  readonly property var captureScript: [
    'dir=$1',
    'umask 077',
    '[[ ${CLIPBOARD_STATE:-} == data ]] || exit 0',
    'types=$(timeout 1s wl-paste --list-types 2>/dev/null) || exit 0',
    'grep -qx x-kde-passwordManagerHint <<<"$types" && exit 0',
    'tmp=$(mktemp -p "$dir" .capture.XXXXXX) || exit 0',
    'head_file=$tmp.head',
    'trap \'rm -f -- "$tmp" "$head_file"\' EXIT',
    'hash_of() { local h; h=$(md5sum <"$1") && printf %s "${h%% *}"; }',
    'image=$(grep -m1 -xE "image/(png|jpeg|webp|gif|bmp)" <<<"$types")',
    'if [[ $image ]]; then',
    '  timeout 2s wl-paste --type "$image" --no-newline >"$tmp" 2>/dev/null && [[ -s $tmp ]] || exit 0',
    '  hash=$(hash_of "$tmp") || exit 0',
    '  ext=${image#image/}; [[ $ext == jpeg ]] && ext=jpg',
    '  file=$dir/$hash.$ext',
    '  [[ -e $file ]] || mv -- "$tmp" "$file" || exit 0',
    '  jq -cn --arg mime "$image" --arg path "$file" --arg hash "$hash" --argjson bytes "$(stat -c %s -- "$file")" \\',
    '    \'{type:"image", mime:$mime, path:$path, hash:$hash, bytes:$bytes}\'',
    '  exit 0',
    'fi',
    'grep -qE "^(text/|UTF8_STRING$|STRING$|TEXT$)" <<<"$types" || exit 0',
    '# wl-paste --watch hands over the offered data on stdin, byte for byte;',
    '# a fresh wl-paste would append a newline to it.',
    'timeout 2s cat >"$tmp" 2>/dev/null || exit 0',
    '[[ -s $tmp ]] || exit 0',
    'bytes=$(stat -c %s -- "$tmp")',
    'hash=$(hash_of "$tmp") || exit 0',
    'mime=text/plain',
    '# Files copied in a file manager keep their exact URI list, not the paths.',
    'if grep -qx text/uri-list <<<"$types" && head -c 7 -- "$tmp" | grep -qx file://; then mime=text/uri-list; fi',
    'if (( bytes >= 30720 )); then',
    '  file=$dir/text-$hash.txt',
    '  [[ -e $file ]] || cp -- "$tmp" "$file" || exit 0',
    '  head -c 30720 -- "$file" >"$head_file" || exit 0',
    '  jq -cn --rawfile text "$head_file" --arg mime "$mime" --arg path "$file" --arg hash "$hash" --argjson bytes "$bytes" \\',
    '    \'{type:"text", text:$text, mime:$mime, path:$path, hash:$hash, bytes:$bytes}\'',
    'else',
    '  jq -cn --rawfile text "$tmp" --arg mime "$mime" --arg hash "$hash" --argjson bytes "$bytes" \\',
    '    \'{type:"text", text:$text, mime:$mime, hash:$hash, bytes:$bytes}\'',
    'fi'
  ].join("\n")

  readonly property var removeScript: 'dir=$1; shift; for name in "$@"; do rm -f -- "$dir/$name"; done'

  readonly property var helper: ["bash", "-c", root.removeScript, "omashell-clipboard", root.directory]

  // A watcher left by a previous shell must not collect the same copies twice,
  // so it is reaped before ours starts. Both processes are driven by hand: a
  // `running:` binding on the reaper restarts it on every exit, and each of
  // those runs would kill the watcher we just started.
  function restartCapture() {
    if (watch.running) {
      root.stopping = true
      watch.running = false
    }
    restartTimer.stop()
    if (!root.listening) {
      root.reaping = false
      return
    }
    if (root.reaping) return
    root.reaping = true
    reap.running = true
  }

  onListeningChanged: root.restartCapture()

  Process {
    id: reap
    command: ["pkill", "-f", "^wl-paste --watch bash -c .* omashell-clipboard "]
    onExited: {
      root.reaping = false
      if (root.listening) watch.running = true
    }
  }

  Process {
    id: watch
    command: ["setpriv", "--pdeathsig", "TERM", "wl-paste", "--watch",
      "bash", "-c", root.captureScript, "omashell-clipboard", root.directory]
    onStarted: root.firstObservation = true
    stdout: SplitParser { onRead: function(line) { root.record(line) } }
    stderr: SplitParser {}
    onExited: function(code) {
      // An exit we asked for is not a failure, and never a footer error: a
      // restart is expected while the shell is coming up.
      if (root.stopping) {
        root.stopping = false
        return
      }
      if (!root.listening) return
      console.warn("omashell clipboard: capture watcher exited (" + code + "); restarting")
      // 127 is wl-paste missing: retry once a minute instead of every two seconds.
      restartTimer.interval = code === 127 ? 60000 : 2000
      restartTimer.restart()
    }
  }

  Timer {
    id: restartTimer
    interval: 2000
    onTriggered: if (root.listening && !watch.running) watch.running = true
  }

  // Constant scripts: caller text never reaches the command line. $1 is a MIME
  // type and $2 a file of ours to copy instead of stdin.
  readonly property var copyScript: 'if [[ $2 ]]; then exec wl-copy ${1:+--type "$1"} <"$2"; else exec wl-copy ${1:+--type "$1"}; fi'

  // Terminals take Ctrl+Shift+V; everywhere else Shift+Insert. The short wait
  // lets the host's window unmap so the keystroke lands in the target app.
  readonly property var pasteScript: [
    'if [[ $2 ]]; then wl-copy ${1:+--type "$1"} <"$2"; else wl-copy ${1:+--type "$1"}; fi || exit 1',
    'sleep 0.15',
    'class=$(hyprctl activewindow -j 2>/dev/null | jq -r ".class // empty" 2>/dev/null)',
    'case ${class,,} in',
    '  *alacritty*|*kitty*|foot|footclient|*wezterm*|*ghostty*|*konsole*|*gnome-terminal*|*gnome.terminal*|*ptyxis*|*herdr*)',
    '    wtype -M ctrl -M shift -k v -m shift -m ctrl 2>/dev/null || true ;;',
    '  *) wtype -M shift -k Insert -m shift 2>/dev/null || true ;;',
    'esac'
  ].join("\n")

  Process {
    id: writer

    property string pendingText: ""
    property var queued: null

    // The text reaches wl-copy on stdin only; the command line carries a MIME
    // type and, at most, the path of one of our own files.
    onStarted: {
      if (!writer.stdinEnabled) return
      writer.write(writer.pendingText)
      writer.pendingText = ""
      writer.stdinEnabled = false
    }

    onExited: function(code) {
      writer.pendingText = ""
      writer.stdinEnabled = false
      if (code !== 0) root.error = "Could not copy the clipboard entry."
      else {
        root.error = ""
        root.copied()
      }
      var next = writer.queued
      writer.queued = null
      if (next) root.write(next.entry, next.paste)
    }

    onRunningChanged: if (!writer.running) writer.pendingText = ""
  }
}
