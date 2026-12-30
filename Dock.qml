import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.services
import "DockModel.js" as DockModel

// An app dock: pinned apps, running apps, and a grid of every app. A floating
// workspace has no tiles to hand the apps out, so the dock is a place to find
// them there. Tiled workspaces get it too, unless turned off. It stays out
// on an empty workspace and hides once there is a window, and it is where
// minimized windows wait.
Item {
  id: root

  property var shell: null
  property var manifest: null

  // The shell hands the built-in dock its app library and settings, but not a
  // copy of it, which would come up without pins and launch nothing. So this
  // one has a library of its own, and reads the dock's settings itself.
  readonly property var appLibrary: ownLibrary
  property var userConfig: null
  property var defaultsConfig: null
  readonly property var dockConfig: (userConfig || defaultsConfig || {}).dock || ({})
  readonly property var defaultDockConfig: (defaultsConfig || {}).dock || ({})

  AppLibrary { id: ownLibrary }

  // The dock's part of a shell.json, or null when it cannot be used, as the
  // shell itself decides it.
  function parseConfig(text) {
    try {
      var parsed = JSON.parse(text)
      return Util.isPlainObject(parsed) && parsed.version === 1 ? { dock: parsed.dock } : null
    } catch (e) {
      return null
    }
  }

  // Most changes to shell.json are not the dock's, and a new object would have
  // it work everything out again.
  function sameConfig(a, b) {
    return JSON.stringify(a) === JSON.stringify(b)
  }

  FileView {
    path: Quickshell.env("OMARCHY_PATH") + "/config/omarchy/shell.json"
    blockLoading: true
    watchChanges: true
    printErrors: false
    onLoaded: {
      var next = root.parseConfig(text())
      if (!root.sameConfig(next, root.defaultsConfig)) root.defaultsConfig = next
    }
    onFileChanged: reload()
  }

  FileView {
    path: Quickshell.env("HOME") + "/.config/omarchy/shell.json"
    blockLoading: true
    watchChanges: true
    printErrors: false
    onLoaded: {
      var next = root.parseConfig(text())
      if (!root.sameConfig(next, root.userConfig)) root.userConfig = next
      // Pins saved as they already were bring no change, and nothing else
      // would let go of the ones shown ahead of the save.
      else root.pendingPins = null
    }
    onLoadFailed: root.userConfig = null
    onFileChanged: reload()
  }

  // What this dock adds to the built-in one has settings of its own, in a file
  // of its own, so nothing that writes shell.json has to know about them.
  readonly property var defaultOptions: ({
    windowLines: true,
    scrollThroughWindows: true,
    fullSizeOnHover: true,
    previewsWhenTiled: false,
    recenterSize: 60
  })
  property var userOptions: ({})
  readonly property bool windowLines: option("windowLines")
  readonly property bool scrollThroughWindows: option("scrollThroughWindows")
  readonly property bool fullSizeOnHover: option("fullSizeOnHover")
  readonly property bool previewsWhenTiled: option("previewsWhenTiled")
  // The share of the screen a small window is given, from 20% to 90%.
  readonly property real recenterShare: Math.max(20, Math.min(90, option("recenterSize"))) / 100

  // One that is missing, or not of the kind it should be, is as it comes.
  function option(name) {
    var value = userOptions[name]
    return typeof value === typeof defaultOptions[name] ? value : defaultOptions[name]
  }

  FileView {
    id: optionsFile
    path: Quickshell.env("HOME") + "/.config/omarchy/mado.json"
    blockLoading: true
    watchChanges: true
    printErrors: false
    onLoaded: {
      // A file with a mistake in it changes nothing until it is put right.
      try {
        var parsed = JSON.parse(text())
        if (!Util.isPlainObject(parsed)) throw new Error("not an object")
        root.userOptions = parsed
      } catch (e) {
        console.warn("mado: mado.json cannot be read, keeping the settings as they were: " + e)
      }
    }
    // Written out the first time, so there is something to edit.
    onLoadFailed: function(error) {
      root.userOptions = {}
      if (error === FileViewError.FileNotFound) setText(JSON.stringify(root.defaultOptions, null, 2) + "\n")
    }
    onFileChanged: reload()
  }

  readonly property string position: DockModel.normalizePosition(dockConfig.position)
  readonly property bool vertical: DockModel.isVertical(position)
  readonly property string visibility: DockModel.normalizeVisibility(dockConfig.visibility, dockConfig.autohide)
  // Auto unless set to glassy or none, or turned on or off as the
  // backdrop it used to be.
  readonly property string background: dockConfig.background || (dockConfig.backdrop === false ? "none" : dockConfig.backdrop === true ? "glassy" : "auto")
  // Hyprland blurs behind the dock only while its toggle follows a dock that is
  // turned on and may show its shelf, so whatever wrote shell.json, the shell
  // brings it along, from its first start onwards.
  readonly property bool blurred: background !== "none" && visibility !== "off"
  onBlurredChanged: Util.execDetached("omarchy-dock sync-glass")

  // A dock being dragged by its apps button: the screen it is on, the edge it
  // would land on, and its size, for the outline that previews the move.
  property var moveScreen: null
  property string moveEdge: ""
  property real moveLength: 0
  property real moveThickness: 0

  // The dock's order for the session, as desktop ids, set when the user moves
  // an app: a drag moves it, and keeping it in the dock puts it at the end. An
  // app the order does not know yet goes at the end. Pins are saved in this
  // order.
  property var order: []

  // A reorder shows at once rather than when the saved config comes back.
  // Pins saved from outside the dock in another order, such as a reset to the
  // defaults, take over from the session's order.
  property var pendingPins: null
  onDockConfigChanged: {
    if (!pendingPins && !DockModel.orderKeepsPins(order, DockModel.pinnedIds(dockConfig, defaultDockConfig))) order = []
    pendingPins = null
  }

  // Entries that can claim a terminal app's window: those run in a terminal,
  // and those that hand the terminal an app id of their own.
  readonly property var terminalEntries: {
    var values = DesktopEntries.applications.values
    var out = []
    for (var i = 0; i < values.length; i++) {
      var entry = values[i]
      if (entry.runInTerminal || String(entry.execString || "").indexOf("--app-id=") >= 0)
        out.push({ id: entry.id, execString: entry.execString, command: entry.command, runInTerminal: entry.runInTerminal })
    }
    return out
  }

  // Entries that name a web app's window, which can claim that app's other
  // windows.
  readonly property var webAppEntries: {
    var values = DesktopEntries.applications.values
    var out = []
    for (var i = 0; i < values.length; i++) {
      var entry = values[i]
      if (String(entry.startupClass || "").indexOf("chrome-") === 0)
        out.push({ id: entry.id, startupClass: entry.startupClass })
    }
    return out
  }

  function entryForAppId(appId) {
    var entry = DesktopEntries.heuristicLookup(appId)
    if (entry) return entry
    var id = DockModel.claimingEntryId(appId, root.terminalEntries) || DockModel.webAppEntryId(appId, root.webAppEntries)
    return id ? DesktopEntries.byId(id) : null
  }

  // A pinned app that is not installed has nothing to launch, so it is left
  // out until it is. Windows are matched to the desktop entry that claims them.
  readonly property var items: {
    var appsRevision = DesktopEntries.applications.values.length
    var pinned = (root.pendingPins || DockModel.pinnedIds(dockConfig, defaultDockConfig)).filter(function(id) {
      return !!DesktopEntries.byId(id)
    })

    var windows = []
    var toplevels = Hyprland.toplevels.values
    for (var i = 0; i < toplevels.length; i++) {
      var toplevel = toplevels[i].wayland
      if (!toplevel || !toplevel.appId) continue
      var workspace = toplevels[i].workspace
      var minimized = !!workspace && DockModel.isMinimizedWorkspace(workspace.name)
      // A dialog belongs to its parent's window and has no place of its own,
      // unless it is minimized: the dock is then the only way back to it.
      if (toplevel.parent && !minimized) continue
      var entry = root.entryForAppId(toplevel.appId)
      windows.push({
        key: entry ? DockModel.standInKey(entry.id, entry.categories, pinned) : toplevel.appId,
        hasEntry: !!entry && !entry.noDisplay,
        workspaceId: workspace ? workspace.id : -1,
        minimized: minimized,
        address: toplevels[i].address,
        toplevel: toplevel,
        handle: toplevels[i]
      })
    }

    return DockModel.orderItems(DockModel.buildItems(pinned, windows), root.order)
  }

  readonly property var itemsByKey: {
    var byKey = {}
    for (var i = 0; i < root.items.length; i++) byKey[root.items[i].key] = root.items[i]
    return byKey
  }

  // The window being peeked at, by address, so one that closes is let go.
  property string peekAddress: ""
  readonly property var peekWindow: {
    if (!peekAddress) return null
    for (var i = 0; i < root.items.length; i++) {
      var windows = root.items[i].windows
      for (var j = 0; j < windows.length; j++)
        if (windows[j].address === peekAddress) return windows[j]
    }
    return null
  }

  // Coming to the first window waits a moment, so crossing the previews does
  // not flash one up; going from one to the next does not. Leaving waits too,
  // for the gap between two previews, and so that a window just picked is in
  // front before its picture goes.
  property string peekNext: ""

  function peekAt(address) {
    if (!root.fullSizeOnHover) return
    peekHideTimer.stop()
    root.peekNext = address
    if (root.peekAddress) {
      root.peekAddress = address
      return
    }
    // Hyprland's list does not follow a window that is moved or resized.
    Hyprland.refreshToplevels()
    peekShowTimer.restart()
  }

  function endPeek(address) {
    if (address && root.peekNext !== address) return
    root.peekNext = ""
    peekShowTimer.stop()
    peekHideTimer.restart()
  }

  Timer {
    id: peekShowTimer
    interval: 120
    onTriggered: root.peekAddress = root.peekNext
  }

  Timer {
    id: peekHideTimer
    interval: 120
    onTriggered: root.peekAddress = ""
  }

  WindowPeek { dock: root }

  function itemFor(key) {
    return root.itemsByKey[key] || null
  }

  // The dock's slots follow this model rather than the items list itself, so
  // a slot survives a window opening or closing instead of being rebuilt
  // under the pointer, and a reorder moves slots rather than replacing them.
  property alias itemModel: itemModel

  ListModel { id: itemModel }

  onItemsChanged: syncItemModel()

  function shownKeys() {
    return root.items.map(function(item) { return item.key })
  }

  function syncItemModel() {
    var keys = root.items.map(function(item) { return item.key })
    for (var i = 0; i < keys.length; i++) {
      if (i < itemModel.count && itemModel.get(i).key === keys[i]) continue
      var found = -1
      for (var j = i + 1; j < itemModel.count; j++) {
        if (itemModel.get(j).key === keys[i]) { found = j; break }
      }
      if (found >= 0) itemModel.move(found, i, 1)
      else itemModel.insert(i, { key: keys[i] })
    }
    if (itemModel.count > keys.length) itemModel.remove(keys.length, itemModel.count - keys.length)
    root.settleLaunches()
  }

  // An app launched from the dock pulses its dot until a new window of it
  // shows up, a bar panel opens, or ten seconds pass.
  property var launches: ({})
  readonly property int launchTimeout: 10000

  function isLaunching(key) {
    return root.launches[key] !== undefined
  }

  function settleLaunches() {
    var next = {}
    var changed = false
    var now = Date.now()
    for (var key in root.launches) {
      var launch = root.launches[key]
      var item = root.itemsByKey[key]
      var windows = item ? item.windows.length : 0
      if (windows > launch.windows || now - launch.at > root.launchTimeout) changed = true
      else next[key] = launch
    }
    if (changed) root.launches = next
  }

  Timer {
    interval: 1000
    repeat: true
    running: Object.keys(root.launches).length > 0
    onTriggered: root.settleLaunches()
  }

  Connections {
    target: root.shell ? root.shell.bar : null
    ignoreUnknownSignals: true
    function onActivePopoutChanged() {
      if (root.shell.bar.activePopout && Object.keys(root.launches).length > 0) root.launches = ({})
    }
  }

  function entryFor(item) {
    return item ? DesktopEntries.byId(item.key) : null
  }

  function iconFor(item) {
    var entry = entryFor(item)
    var candidates = DockModel.iconCandidates(entry ? entry.icon : "", item ? item.key : "")
    if (root.appLibrary) return root.appLibrary.iconSource(candidates)
    for (var i = 0; i < candidates.length; i++) {
      var themed = Quickshell.iconPath(candidates[i], true)
      if (themed.length > 0) return themed
    }
    return Quickshell.iconPath("application-x-executable", true)
  }

  function launch(item) {
    var entry = entryFor(item)
    if (!entry) return
    var next = Object.assign({}, root.launches)
    next[item.key] = { at: Date.now(), windows: item.windows.length }
    root.launches = next
    root.launchEntry(entry)
  }

  function launchEntry(entry) {
    if (entry && root.appLibrary) root.appLibrary.launch(entry.id, entry.name)
  }

  function activate(item) {
    if (!item) return
    var monitor = Hyprland.focusedMonitor
    var workspaceId = monitor && monitor.activeWorkspace ? monitor.activeWorkspace.id : -1
    var mode = root.appLibrary ? root.appLibrary.dockClickMode(item.key) : ""
    var index = DockModel.pickClickWindow(mode, item.windows.map(function(window) {
      return { workspaceId: window.workspaceId, minimized: window.minimized, activated: window.toplevel.activated }
    }), workspaceId)
    if (index < 0) {
      root.launch(item)
      return
    }
    root.bringForward(item.windows[index])
  }

  property var pendingNoAnimUnsets: []

  function scheduleNoAnimUnset(address) {
    if (pendingNoAnimUnsets.indexOf(address) < 0)
      pendingNoAnimUnsets = pendingNoAnimUnsets.concat([address])
    noAnimUnsetTimer.restart()
  }

  function flushNoAnimUnsets() {
    noAnimUnsetTimer.stop()
    var addresses = pendingNoAnimUnsets
    pendingNoAnimUnsets = []
    for (var i = 0; i < addresses.length; i++)
      Hyprland.dispatch("hl.dsp.window.set_prop({ prop = \"no_anim\", value = \"unset\", window = \"address:" + addresses[i] + "\" })")
  }

  // If the dock is disabled or reloaded within 400ms of restoring a minimized
  // window, flush pending resets immediately so no_anim isn't left stuck on.
  Component.onDestruction: flushNoAnimUnsets()

  Timer {
    id: noAnimUnsetTimer
    interval: 400
    repeat: false
    onTriggered: root.flushNoAnimUnsets()
  }

  // A minimized window first comes back to the workspace in front of the user.
  function floats(window) {
    var placed = window && window.handle ? window.handle.lastIpcObject : null
    return !!placed && !!placed.floating && !placed.fullscreen && !!placed.at && !!placed.size
  }

  // How much of a window the screens show: its share, and whether any screen
  // shows enough of it to take hold of.
  function sight(window) {
    var placed = window.handle.lastIpcObject
    var screens = Quickshell.screens
    var shown = 0
    var held = screens.length === 0
    for (var i = 0; i < screens.length; i++) {
      var across = Math.min(placed.at[0] + placed.size[0], screens[i].x + screens[i].width) - Math.max(placed.at[0], screens[i].x)
      var down = Math.min(placed.at[1] + placed.size[1], screens[i].y + screens[i].height) - Math.max(placed.at[1], screens[i].y)
      if (across <= 0 || down <= 0) continue
      shown += across * down
      if (across >= Math.min(100, placed.size[0]) && down >= Math.min(60, placed.size[1])) held = true
    }
    return { share: shown / Math.max(1, placed.size[0] * placed.size[1]), held: held }
  }

  // A floating window can end up where there is no screen, as when a monitor
  // is unplugged. Tiled windows are always somewhere the layout can reach.
  function outOfSight(window) {
    return root.floats(window) && !root.sight(window).held
  }

  // One that is partly off the screen, or larger than it.
  function misplaced(window) {
    return root.floats(window) && Quickshell.screens.length > 0 && root.sight(window).share < 0.95
  }

  // An app's windows that are not wholly in view, or every app's.
  function misplacedWindows(item) {
    var found = []
    var items = item ? [item] : root.items
    for (var i = 0; i < items.length; i++)
      found = found.concat(items[i].windows.filter(function(window) { return !window.minimized && root.misplaced(window) }))
    return found
  }

  // How many more of a workspace's windows float than are tiled, or null where
  // there are none.
  function floatingLead(workspaceId) {
    var floating = 0
    var tiled = 0
    for (var i = 0; i < root.items.length; i++) {
      root.items[i].windows.forEach(function(window) {
        if (window.minimized || window.workspaceId !== workspaceId) return
        var placed = window.handle ? window.handle.lastIpcObject : null
        if (placed && placed.floating) floating++
        else tiled++
      })
    }
    return floating + tiled > 0 ? floating - tiled : null
  }

  // Whether windows float on a workspace, which is when they cover each other
  // and previews are of use. The layout it is said to have and the windows
  // themselves can differ, so either will do.
  function windowsFloat(workspaceId) {
    if (root.isFloating(workspaceId)) return true
    var lead = root.floatingLead(workspaceId)
    return lead !== null && lead >= 0
  }

  // A window tiled by itself where the others float, as by its titlebar's tile
  // button. It has no titlebar then, and so nothing to click to float again.
  function tiledAmongFloating(window) {
    var placed = window && window.handle ? window.handle.lastIpcObject : null
    if (!placed || placed.floating || placed.fullscreen || !placed.at || !placed.size) return false
    return window.workspaceId >= 1 && (root.isFloating(window.workspaceId) || root.floatingLead(window.workspaceId) > 0)
  }

  // Hyprland draws every floating window over the tiled ones, so one of those
  // under a floating window cannot be raised as long as it is tiled.
  function buriedByFloating(window) {
    if (!root.tiledAmongFloating(window)) return false
    var under = window.handle.lastIpcObject
    return root.items.some(function(item) {
      return item.windows.some(function(other) {
        if (other.minimized || other.workspaceId !== window.workspaceId || !root.floats(other)) return false
        var over = other.handle.lastIpcObject
        return over.at[0] < under.at[0] + under.size[0] && under.at[0] < over.at[0] + over.size[0]
          && over.at[1] < under.at[1] + under.size[1] && under.at[1] < over.at[1] + over.size[1]
      })
    })
  }

  // Goes to a window with the pointer left where it is, on the dock, which it
  // is taken off whenever Hyprland moves it to the window that gets the focus.
  function step(window) {
    var address = String(window.address || "")
    if (address.indexOf("0x") !== 0) address = "0x" + address
    if (!/^0x[0-9a-f]+$/i.test(address)) return
    Hyprland.dispatch(`function()
      local window = hl.get_window("address:${address}")
      if not window then return end
      local still = hl.get_config("cursor.no_warps")
      hl.config({ cursor = { no_warps = true } })
      pcall(hl.dispatch, hl.dsp.focus({ window = window }))
      hl.config({ cursor = { no_warps = still or false } })
      if window.floating then
        hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = window }))
      end
    end`)
    // One that cannot come to the front is shown there instead.
    if (root.buriedByFloating(window)) root.peekAt(window.address)
    else root.endPeek("")
  }

  // A window scrolled to that has the focus is not left under floating ones.
  function settle(address) {
    root.items.forEach(function(item) {
      item.windows.forEach(function(window) {
        if (window.address === address && window.toplevel.activated && root.buriedByFloating(window))
          root.recover([window], true)
      })
    })
  }

  function recenter(window) {
    root.bringForward(window)
    if (!root.buriedByFloating(window)) root.recover([window], true)
  }

  // Puts windows in the middle of their screens, each a step from the last so
  // none covers another exactly. One that does not fit is made smaller. With
  // resize, a tiled one floats, and one is given the size set for it where
  // tiling left it under half the screen's width or height, or over nearly all
  // of both. A wide screen counts as 16:10 for all but where its middle is, so
  // that a window keeps a usual shape on it.
  function recover(windows, resize) {
    var least = Math.min(0.5, root.recenterShare)
    for (var i = 0; i < windows.length; i++) {
      var address = String(windows[i].address || "")
      if (address.indexOf("0x") !== 0) address = "0x" + address
      if (!/^0x[0-9a-f]+$/i.test(address)) continue
      Hyprland.dispatch(`function()
        local window = hl.get_window("address:${address}")
        local monitor = window and window.monitor
        if not monitor or not monitor.width then return end
        local scale = monitor.scale or 1
        local width, height = monitor.width / scale, monitor.height / scale
        if (monitor.transform or 0) % 2 == 1 then width, height = height, width end
        local usual = math.min(width, height * 1.6)
        local resize, fills = ${resize ? "true" : "false"}, false
        if resize and not window.floating then
          hl.dispatch(hl.dsp.window.float({ action = "on", window = window }))
          window = hl.get_window("address:${address}")
          fills = window.size.x > width * 0.8 and window.size.y > height * 0.8
        end
        local x, y = window.size.x, window.size.y
        if resize and (fills or x < usual * ${least} or y < height * ${least}) then
          x, y = usual * ${root.recenterShare}, height * ${root.recenterShare}
        else
          if x > width * 0.95 then x = math.min(width * 0.9, height * 0.8 * 1.6) end
          if y > height * 0.95 then y = height * 0.8 end
        end
        hl.dispatch(hl.dsp.window.resize({ x = math.floor(x), y = math.floor(y), relative = false, window = window }))
        hl.dispatch(hl.dsp.window.center({ window = window }))
        hl.dispatch(hl.dsp.window.move({ x = ${(i % 5) * 36}, y = ${(i % 5) * 36}, relative = true, window = window }))
        hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = window }))
      end`)
    }
    recoveredTimer.restart()
  }

  // Hyprland's list does not follow a window that is moved.
  Timer {
    id: recoveredTimer
    interval: 300
    onTriggered: Hyprland.refreshToplevels()
  }

  function bringForward(window) {
    var address = String(window.address || "").trim()
    if (address && address.indexOf("0x") !== 0) address = "0x" + address
    if (!/^0x[0-9a-f]+$/i.test(address)) {
      window.toplevel.activate()
      return
    }
    var target = "window = \"address:" + address + "\""
    if (window.minimized) {
      var monitor = Hyprland.focusedMonitor
      var workspace = monitor && monitor.activeWorkspace ? monitor.activeWorkspace.id : -1
      if (!(workspace >= 1)) return
      // A restored window is simply there again, without animating in.
      Hyprland.dispatch("hl.dsp.window.set_prop({ prop = \"no_anim\", value = \"1\", " + target + " })")
      Hyprland.dispatch("hl.dsp.window.move({ workspace = \"" + workspace + "\", " + target + " })")
      scheduleNoAnimUnset(address)
    }
    if (root.outOfSight(window)) root.recover([window])
    else if (root.buriedByFloating(window)) root.recover([window], true)
    Hyprland.dispatch("hl.dsp.focus({ " + target + " })")
    // Raising a tiled window also changes the order cycle_next walks.
    Hyprland.dispatch(`function()
      local window = hl.get_window("address:${address}")
      if window and window.floating then
        hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = window }))
      end
    end`)
  }

  function quit(item) {
    if (!item) return
    var windows = item.windows.slice()
    for (var i = 0; i < windows.length; i++) windows[i].toplevel.close()
  }

  function openApps() {
    if (root.shell) root.shell.hide("omarchy.menu")
    appGrid.open()
  }

  function closeApps() {
    if (appGrid.opened) appGrid.close()
  }

  readonly property var pinnedKeys: root.pendingPins || DockModel.pinnedIds(root.dockConfig, root.defaultDockConfig)

  function isPinned(key) {
    return root.pinnedKeys.indexOf(key) >= 0
  }

  // Moves an app to a slot in the dock's order, pinning it there; the pins are
  // saved in the new order. The index counts the slots once the app has left
  // its own.
  function placeAt(key, index) {
    if (!key) return
    root.order = DockModel.orderWithKeyAt(root.shownKeys(), key, index)
    var pinned = {}
    root.pinnedKeys.forEach(function(other) { pinned[other] = true })
    pinned[key] = true
    root.savePins(DockModel.pinsInOrder(root.order, pinned, root.pinnedKeys))
  }

  // A reorder shows at once; the saved config catches up after.
  function savePins(pins) {
    root.pendingPins = pins
    Util.execDetached("omarchy-dock pinned " + pins.map(function(id) { return Util.shellQuote(id) }).join(" "))
  }

  function moveItem(fromIndex, toIndex) {
    if (fromIndex !== toIndex) root.placeAt(root.shownKeys()[fromIndex], toIndex)
  }

  // An app dropped before the slot at index, counted as the slots stand.
  function pinAt(key, index) {
    var from = root.shownKeys().indexOf(key)
    root.placeAt(key, from >= 0 && from < index ? index - 1 : index)
  }

  // Keeping an app in the dock puts it at the end; taking one out leaves it in
  // its slot while it still runs.
  function setPinned(key, pinned) {
    if (!key) return
    if (pinned) {
      root.placeAt(key, root.shownKeys().length)
    } else {
      root.pendingPins = root.pinnedKeys.filter(function(other) { return other !== key })
      Util.execDetached("omarchy-dock unpin " + Util.shellQuote(key))
    }
  }

  // Each workspace's layout is read once and cached. It only changes through
  // the layout commands, which ask the dock to refresh, or a config reload.
  // A refresh reads every layout again but keeps the old ones until the new
  // ones arrive: a theme switch reloads the config, and clearing them would
  // hide the dock in the middle of the switch.
  property var modes: ({})
  property var readModes: ({})
  property var pendingModes: []
  property int modeGeneration: 0
  property int modeProcWorkspace: -1
  property int modeProcGeneration: 0

  function isFloating(workspaceId) {
    return root.modes[workspaceId] === "floating"
  }

  function readMode(workspaceId) {
    if (!(workspaceId >= 1) || root.readModes[workspaceId]) return
    root.readModes[workspaceId] = true
    root.pendingModes.push(workspaceId)
    root.readNextMode()
  }

  function readNextMode() {
    if (modeProc.running || root.pendingModes.length === 0) return
    root.modeProcWorkspace = root.pendingModes.shift()
    root.modeProcGeneration = root.modeGeneration
    modeProc.command = ["omarchy-hyprland-workspace-layout-current", String(root.modeProcWorkspace)]
    modeProc.running = true
  }

  function refresh() {
    root.readModes = ({})
    root.pendingModes = []
    root.modeGeneration++
    var monitors = Hyprland.monitors.values
    for (var i = 0; i < monitors.length; i++) {
      if (monitors[i].activeWorkspace) root.readMode(monitors[i].activeWorkspace.id)
    }
    // Read the rest ahead of time, so the dock shows or hides the moment the
    // user switches to one.
    var workspaces = Hyprland.workspaces.values
    for (var j = 0; j < workspaces.length; j++) root.readMode(workspaces[j].id)
  }

  Component.onCompleted: {
    refresh()
    syncItemModel()
    Util.execDetached("omarchy-dock sync-glass")
  }

  Process {
    id: modeProc
    stdout: StdioCollector {
      onStreamFinished: {
        var mode = text.trim()
        // A read that started before a refresh may predate the change.
        if (root.modeProcGeneration !== root.modeGeneration) return
        // A failed read is tried again the next time it is asked for.
        if (!mode) {
          delete root.readModes[root.modeProcWorkspace]
          return
        }
        var next = Object.assign({}, root.modes)
        next[root.modeProcWorkspace] = mode
        root.modes = next
      }
    }
    // Deferred: the process still reports running while it signals exit.
    onExited: Qt.callLater(root.readNextMode)
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = event ? String(event.name) : ""
      if (name === "configreloaded") root.refresh()
      // Hyprland's window and workspace lists do not follow these on their own.
      else if (name === "changefloatingmode") Hyprland.refreshToplevels()
      else if (name === "fullscreen") {
        Hyprland.refreshWorkspaces()
        Hyprland.refreshToplevels()
      }
    }
  }

  ShellIpc {
    target: "omarchy.dock"

    // The layout commands call this after changing a workspace's mode.
    function refresh(): void { root.refresh() }
    function apps(): void { appGrid.opened ? appGrid.close() : root.openApps() }
  }

  // An app dragged out of the app grid: the grid holds the pointer and
  // reports where it is, and the dock on that screen shows where it would land.
  function dockOn(screen) {
    var windows = docks.instances
    for (var i = 0; i < windows.length; i++) {
      if (windows[i].screen === screen) return windows[i]
    }
    return null
  }

  function moveExternalDrag(screen, x, y) {
    var windows = docks.instances
    for (var i = 0; i < windows.length; i++) {
      if (windows[i].screen === screen) windows[i].moveExternalDrag(x, y)
      else windows[i].endExternalDrag()
    }
  }

  function dropExternalDrag(screen, x, y, key) {
    var target = root.dockOn(screen)
    if (target) target.dropExternalDrag(x, y, key)
    root.endExternalDrag()
  }

  function endExternalDrag() {
    var windows = docks.instances
    for (var i = 0; i < windows.length; i++) windows[i].endExternalDrag()
  }

  Variants {
    id: docks
    model: Quickshell.screens

    delegate: Component {
      DockWindow {
        required property var modelData

        screen: modelData
        dock: root
      }
    }
  }

  Variants {
    model: Quickshell.screens

    delegate: Component {
      DockMovePreview {
        required property var modelData

        screen: modelData
        showOn: modelData
        dock: root
      }
    }
  }

  AppGrid {
    id: appGrid
    appLibrary: root.appLibrary
    dock: root
  }
}
