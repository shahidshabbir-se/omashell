import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.modules.bar
import qs.modules.bar.widgets.clock
import qs.modules.bar.widgets.weather
import qs.modules.bar.widgets.worldclock
import qs.modules.bar.widgets.bluetooth
import qs.modules.bar.widgets.network
import qs.modules.bar.widgets.audio
import qs.modules.bar.widgets.music
import qs.modules.bar.widgets.power
import qs.modules.clipboard
import qs.modules.display
import qs.modules.launcher
import qs.modules.notifications
import qs.modules.visualizer
import qs.modules.volume
import qs.modules.wallpaper
import qs.config

ShellRoot {
  id: shell

                                                                                 
                                          
  readonly property var panelFor: ({
    clock: calendarPanel,
    weather: weatherPanel,
    worldclock: worldClockPanel,
    bluetooth: bluetoothPanel,
    network: networkPanel,
    audio: audioPanel,
    music: musicPanel,
    power: powerPanel,
    display: displayPanel,
    notifications: notificationsPanel
  })

  // The focused screen's bar, which knows where a click on one of its widgets
  // would land. Variants exposes the live per-screen instances.
  function focusedScreen() {
    var monitor = Hyprland.focusedMonitor
    if (monitor) {
      for (var i = 0; i < Quickshell.screens.length; i++)
        if (Quickshell.screens[i].name === String(monitor.name)) return Quickshell.screens[i]
    }
    return Quickshell.screens.length > 0 ? Quickshell.screens[0] : null
  }

  function barForFocusedScreen() {
    var bars = barVariants.instances || []
    var screen = shell.focusedScreen()
    for (var i = 0; i < bars.length; i++)
      if (bars[i].screen === screen) return bars[i]
    return bars.length > 0 ? bars[0] : null
  }

  // The coordinate a bar click on widgetId would hand its panel, in bar content
  // coordinates, or -1 when the focused screen's bar does not draw that widget.
  function barAnchorXFor(widgetId) {
    var bar = shell.barForFocusedScreen()
    if (!bar || !widgetId) return -1
    return bar.anchorXFor(String(widgetId))
  }

  // The bar id a panel is registered under, or "" for a centered overlay with
  // no bar entry (the wallpaper picker).
  function panelIdFor(panel) {
    for (var id in panelFor)
      if (panelFor[id] === panel) return id
    return ""
  }

  function panelAnchorXFor(panel) {
    var id = shell.panelIdFor(panel)
    return id === "" ? -1 : shell.barAnchorXFor(id)
  }

  // Open or close a shell panel exactly where its bar widget would. A panel
  // without a bar widget keeps its own fallback, and a centered overlay has no
  // anchorX to receive the coordinate.
  function togglePanel(panel) {
    shell.showPanel(panel, shell.panelAnchorXFor(panel))
  }

  function closeOverlays() {
    wifiSharePanel.close()
    speedTestPanel.close()
  }

  function closePanels() {
    closeOverlays()
    launcher.close()
    calendarPanel.close()
    weatherPanel.close()
    worldClockPanel.close()
    bluetoothPanel.close()
    networkPanel.close()
    audioPanel.close()
    musicPanel.close()
    powerPanel.close()
    clipboardMenu.close()
    displayPanel.dismiss()
    wallpaperPanel.close()
    notificationsPanel.close()
  }

  function showPanel(target, x) {
    if (target === powerPanel && !PowerService.present) return
    closeOverlays()
    launcher.close()
    if (target !== calendarPanel) calendarPanel.close()
    if (target !== weatherPanel) weatherPanel.close()
    if (target !== worldClockPanel) worldClockPanel.close()
    if (target !== bluetoothPanel) bluetoothPanel.close()
    if (target !== networkPanel) networkPanel.close()
    if (target !== audioPanel) audioPanel.close()
    if (target !== musicPanel) musicPanel.close()
    if (target !== powerPanel) powerPanel.close()
    clipboardMenu.close()
    if (target !== displayPanel) displayPanel.dismiss()
    if (target !== wallpaperPanel) wallpaperPanel.close()
    if (target !== notificationsPanel) notificationsPanel.close()
    // Centered overlays do not take a bar anchor.
    if (target.anchorX !== undefined) target.anchorX = x
    target.toggle()
  }

                                                    
  function showPanelFor(id, x) {
    var panel = panelFor[id]
    if (panel) showPanel(panel, x)
  }

  function panelAvailable(id) {
    if (id === "power") return PowerService.present
    if (id === "music") return MusicRuntime.hasCurrentPlayback
    return true
  }

  // The launcher catalog's single source of truth. Each command id maps to the
  // exact dispatch entry runLauncherCommand uses: either a panel/overlay
  // object, anchored through panelFor when it has a bar widget, or a direct
  // action. Entries are added only while the backing capability is present, so
  // the launcher never advertises a command that cannot run. Launcher reads
  // this map's keys and dispatches back through runLauncherCommand.
  readonly property var launcherCapabilities: shell.buildLauncherCapabilities()

  property bool omasnapAvailable: false
  property bool xdgOpenAvailable: false
  property bool qrencodeAvailable: false

  property Process omasnapProbe: Process {
    running: true
    command: ["sh", "-c", "command -v omasnap >/dev/null 2>&1"]
    onExited: function(code) { shell.omasnapAvailable = code === 0 }
  }
  property Process xdgOpenProbe: Process {
    running: true
    command: ["sh", "-c", "command -v xdg-open >/dev/null 2>&1"]
    onExited: function(code) { shell.xdgOpenAvailable = code === 0 }
  }
  property Process qrencodeProbe: Process {
    running: true
    command: ["sh", "-c", "command -v qrencode >/dev/null 2>&1"]
    onExited: function(code) { shell.qrencodeAvailable = code === 0 }
  }

  function buildLauncherCapabilities() {
    var commands = {
      "omashell:clipboard": { action: "clipboard" },
      "omashell:wallpaper": { panel: wallpaperPanel },
      "omashell:display": { panel: displayPanel },
      "omashell:notifications": { panel: notificationsPanel },
      "omashell:network": { panel: networkPanel },
      "omashell:audio": { panel: audioPanel },
      "omashell:calendar": { panel: calendarPanel },
      "omashell:weather": { panel: weatherPanel },
      "omashell:world-clock": { panel: worldClockPanel },
      "omashell:dnd": { action: "dnd" }
    }
    if (PowerService.present) commands["omashell:power"] = { panel: powerPanel }
    if (MusicRuntime.hasCurrentPlayback) commands["omashell:music"] = { panel: musicPanel }
    if (bluetoothPanel.adapter) commands["omashell:bluetooth"] = { panel: bluetoothPanel }
    if (networkPanel.canShareWifi && shell.qrencodeAvailable)
      commands["omashell:wifi-share"] = { action: "wifi-share" }
    if (shell.omasnapAvailable) {
      commands["omashell:screenshot"] = { action: "screenshot" }
      commands["omashell:edit-latest-screenshot"] = { action: "edit-latest-screenshot" }
    }
    if (shell.xdgOpenAvailable)
      commands["omashell:open-latest-screenshot"] = { action: "open-latest-screenshot" }
    return commands
  }

  function toggleClipboardMenu() {
    if (!clipboardMenu.opened) shell.closePanels()
    clipboardMenu.toggle()
  }

  function toggleWifiShare() {
    if (wifiSharePanel.opened) wifiSharePanel.close()
    else wifiSharePanel.open("{}")
  }

  property bool launcherDispatchSucceeded: false

  function runLauncherCommand(id) {
    var entry = shell.launcherCapabilities[String(id || "")]
    if (!entry || typeof entry !== "object") return false
    if (entry.panel) {
      if (!shell.panelAvailable(shell.panelIdFor(entry.panel))) return false
      shell.togglePanel(entry.panel)
      return true
    }
    if (entry.action === "clipboard") {
      shell.toggleClipboardMenu()
      return true
    }
    if (entry.action === "dnd") {
      NotificationService.toggleDnd()
      return true
    }
    if (entry.action === "screenshot") {
      shell.runShellTool('omashell-screenshot', [])
      return true
    }
    if (entry.action === "open-latest-screenshot") {
      shell.runShellTool('omashell-open-screenshot', [])
      return true
    }
    if (entry.action === "edit-latest-screenshot") {
      shell.runShellTool('omashell-open-screenshot', ['--edit'])
      return true
    }
    if (entry.action === "wifi-share") {
      shell.toggleWifiShare()
      return true
    }
    return false
  }

  // The IPC entry point. The launcher reports that it accepted a catalog id;
  // for a shell command that is only half the contract, so also require that
  // the dispatch above actually ran. Applications activate themselves.
  function runLauncher(id) {
    var key = String(id === undefined || id === null ? "" : id)
    var isShellCommand = shell.launcherCapabilities[key] !== undefined
    shell.launcherDispatchSucceeded = false
    if (!launcher.run(key)) return false
    return isShellCommand ? shell.launcherDispatchSucceeded : true
  }

  function switchPanelFrom(id, direction) {
    var configured = Config.bar.left.concat(Config.bar.centerBegin, Config.bar.center, Config.bar.centerEnd, Config.bar.right)
    var ids = []
    for (var i = 0; i < configured.length; i++)
      if (panelFor[configured[i]] && panelAvailable(configured[i]) && ids.indexOf(configured[i]) < 0) ids.push(configured[i])
    for (var key in panelFor)
      if (panelAvailable(key) && ids.indexOf(key) < 0) ids.push(key)
    if (ids.length < 2) return
    var index = ids.indexOf(id)
    if (index < 0) return
    var next = (index + (direction < 0 ? -1 : 1) + ids.length) % ids.length
    showPanelFor(ids[next], shell.barAnchorXFor(ids[next]))
  }

                                                                               
                                                              
  readonly property string activeWidgetId: {
    for (var id in panelFor)
      if (panelFor[id].opened) return id
    return ""
  }

  Variants {
    id: barVariants

    model: Quickshell.screens

    delegate: Bar {
      required property var modelData
      screen: modelData
      activeId: shell.activeWidgetId
      panelOpen: shell.activeWidgetId !== ""

      onWidgetActivated: function(id, x) { shell.showPanelFor(id, x) }
      onBarClicked: shell.closePanels()
    }
  }

  CalendarPanel { id: calendarPanel }
  WeatherPanel { id: weatherPanel }
  WorldClockPanel { id: worldClockPanel }
  BluetoothPanel {
    id: bluetoothPanel
    onSwitchPanelRequested: function(direction) { shell.switchPanelFrom("bluetooth", direction) }
  }
  NetworkPanel {
    id: networkPanel
    onSwitchPanelRequested: function(direction) { shell.switchPanelFrom("network", direction) }
    onShareRequested: function(payload) { wifiSharePanel.open(payload) }
    onSpeedTestRequested: function(payload) { speedTestPanel.open(payload) }
  }
  AudioPanel {
    id: audioPanel
    onSwitchPanelRequested: function(direction) { shell.switchPanelFrom("audio", direction) }
  }
  MusicPanel { id: musicPanel }
  PowerPanel {
    id: powerPanel
    onSwitchPanelRequested: function(direction) { shell.switchPanelFrom("power", direction) }
  }
  NotificationsPanel {
    id: notificationsPanel
    onSwitchPanelRequested: function(direction) { shell.switchPanelFrom("notifications", direction) }
  }
  ClipboardMenu {
    id: clipboardMenu
    captureEnabled: Config.clipboardEnabled
    duration: Config.clipboardDuration
    disabledApplications: Config.clipboardDisabledApplications
  }
  Launcher {
    id: launcher
    capabilities: shell.launcherCapabilities
    onOpening: shell.closePanels()
    onCommandRequested: function(id) { shell.launcherDispatchSucceeded = shell.runLauncherCommand(id) }
  }
  DisplayPanel {
    id: displayPanel
    profilePath: Config.displayProfilePath
  }
  WallpaperPanel { id: wallpaperPanel; library: Config.wallpaperLibrary }
  WifiSharePanel { id: wifiSharePanel }
  SpeedTestPanel { id: speedTestPanel }
  Visualizer {}
  Volume {}
  ToastDeck {}

  function runShellTool(name, args) {
    var rootPath = Quickshell.env('OMASHELL_ROOT')
    var executable = rootPath ? rootPath + '/bin/' + name : name
    Quickshell.execDetached([executable].concat(args || []))
  }

  IpcHandler {
    target: "omashell"

    function toggleCalendar(): void { shell.togglePanel(calendarPanel) }
    function toggleWeather(): void { shell.togglePanel(weatherPanel) }
    function toggleWorldClock(): void { shell.togglePanel(worldClockPanel) }
    function toggleBluetooth(): void { shell.togglePanel(bluetoothPanel) }
    function toggleNetwork(): void { shell.togglePanel(networkPanel) }
    function toggleAudio(): void { shell.togglePanel(audioPanel) }
    function toggleMusic(): void { shell.togglePanel(musicPanel) }
    function togglePower(): void { shell.togglePanel(powerPanel) }
    function toggleClipboard(): void { shell.toggleClipboardMenu() }
    function toggleWallpaper(): void { shell.togglePanel(wallpaperPanel) }
    function toggleDisplay(): void { shell.togglePanel(displayPanel) }
    function toggleNotifications(): void { shell.togglePanel(notificationsPanel) }
    function toggleLauncher(): void {
      if (launcher.opened) launcher.close()
      else launcher.open()
    }
    function showLauncher(): void {
      if (!launcher.opened) launcher.open()
    }
    function hideLauncher(): void { launcher.close() }
    function launcherState(): string { return JSON.stringify({ opened: launcher.opened }) }
    function runLauncher(id: string): bool { return shell.runLauncher(id) }
    function toggleNotificationKeyboard(): void {
      if (NotificationService.keyboardMode) NotificationService.stopKeyboard()
      else NotificationService.startKeyboard()
    }
    function captureScreenshot(): void { shell.runShellTool('omashell-screenshot', []) }
    function openLatestScreenshot(): void { shell.runShellTool('omashell-open-screenshot', []) }
    function editLatestScreenshot(): void { shell.runShellTool('omashell-open-screenshot', ['--edit']) }
    function toggleDoNotDisturb(): void { NotificationService.toggleDnd() }
    function clearNotifications(): void { NotificationService.clear() }
    function dismissAllNotifications(): void { NotificationService.dismissAll() }
    function notificationsState(): string {
      return JSON.stringify({ live: NotificationService.live.length, history: NotificationService.history.length, dnd: NotificationService.dnd })
    }
    function toggleBatteryPercentage(): void { PowerService.togglePercentage() }
    function toggleWifiShare(): void { shell.toggleWifiShare() }
    function closeAll(): void { shell.closePanels() }
  }
}
