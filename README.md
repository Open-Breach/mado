# Mado

A dock for [Omarchy](https://omarchy.org) that shows live previews of an app's
windows when the pointer rests on its icon. *Mado* is Japanese for window.

It is the Omarchy 4.6.3 dock with these things added, and takes its place while
it is enabled. Everything else works as in the built-in dock.

![Mado with an app's windows previewed](screenshot.png)

The pointer is on the preview of a window that hangs off the right of the screen,
so the window is shown in full and its four arrows stand out.

- Previews come up only where windows float, not where they are tiled or scroll.
  A workspace counts as floating when it is set to, or when at least half of its
  windows float.
- The previews are in the order of the windows on the screen, left to right.
  Those on other workspaces follow, and minimized ones come last.
- Move onto a preview to see that window in full, in its place, above the rest.
  Move off and it is gone: the windows themselves are not touched.
- Click a preview to go to that window. A minimized one comes back, and so does
  one that is off the screen. A tiled one that is under floating windows floats,
  as Hyprland always keeps tiled windows below those.
- Click the four arrows at the top left of a preview to bring that window to the
  middle of the screen. One that does not fit is made smaller, and one under half
  the screen's width or height is made larger, to 60% of the screen; on a wide
  screen, 60% of a 16:10 part of it. The share can be set. The arrows show while the
  pointer is on the preview, and always when the window is partly off the screen
  or larger than it.
- The arrows also free a window that is tiled while the others float, as after a
  click on the tile button in its titlebar.
- Scroll over an app's icon to go through its windows on this workspace, in the
  order of the previews. A tiled one under floating windows is shown in full, and
  floats when you move away.
- Click the ✕, or middle-click the preview, to close the window.
- With many windows open, scroll over the previews to reach the rest.

When windows are partly or wholly off the screen, right-click their app, or the
apps button for all of them, and pick Recenter Windows.

The line under an icon shows that the app has windows open. It is split into one
part per window, up to five.

## Install

```bash
omarchy plugin add https://github.com/Open-Breach/mado.git --enable
```

A plugin runs with all your rights, so look through the code before you enable
one, this one included.

## Settings

They are in `~/.config/omarchy/mado.json`, which the dock writes the first
time it starts. Changes show as soon as the file is saved.

| Setting | As it comes | What it does |
| --- | --- | --- |
| `windowLines` | `true` | The line under the icon of an app with open windows |
| `scrollThroughWindows` | `true` | Goes through an app's windows when you scroll over its icon |
| `fullSizeOnHover` | `true` | Shows a window in full while the pointer is on its preview |
| `previewsWhenTiled` | `false` | Previews where windows are tiled or scroll, too |
| `recenterSize` | `60` | How much of the screen a small window gets when it is recentered, in percent, from 20 to 90 |

Where the dock sits, when it hides and which apps are pinned are still in the
`dock` part of `~/.config/omarchy/shell.json`.

## Update

```bash
omarchy plugin update mado
```

```bash
omarchy restart shell
```

The restart is needed for the shell to load the new code.

## Go back to the built-in dock

```bash
omarchy plugin remove mado
```

Your settings stay in `~/.config/omarchy/mado.json`; delete that file too if you
do not want them.

## Known limits

- Made for Omarchy 4.6.3. Later changes to the built-in dock are not in it.
- Not yet tried with more than one monitor.
- A window that is wholly off the screen has no picture, as Hyprland draws none.

## What was changed

- `WindowPreviews.qml` is new: the previews themselves.
- `WindowPeek.qml` is new: the window shown in full while its preview is under
  the pointer.
- `DockMenuRow.qml` is Omarchy's menu row with a text color of its own,
  for the see-through menus.
- `DockWindow.qml` opens and closes them.
- `Dock.qml` reads the dock's settings and launches apps itself, because
  Omarchy does not hand those to a copy of the dock.

`AppGrid.qml`, `DockModel.js` and `DockMovePreview.qml` are as in Omarchy.

The time the pointer has to rest, 350 ms, is in `hoverApp` in `DockWindow.qml`;
the size of a preview is `fullWidth` in `WindowPreviews.qml`.

## License

MIT, as Omarchy itself. See [LICENSE](LICENSE).
