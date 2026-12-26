# Development

The plugin files sit at the top of the repository, where `omarchy plugin add` and the marketplace expect them. `Overview.qml` is the hub, `BarWidget.qml` the top bar button, `Preferences.qml` the saved settings and `i18n/en.json` the text.

## Check and install a change

```sh
./check.sh &&
  rsync -a --delete --exclude=.git --exclude=media --exclude='preview.*' ./ ~/.config/omarchy/plugins/io.github.arammkrt.central-hub/ &&
  omarchy restart shell
```

`check.sh` validates the plugin and parses its QML, Lua and JSON. It needs Omarchy, `qmlformat` from Qt 6, `luac` and Python 3. Set `QMLFORMAT` if `qmlformat` is somewhere else.

Open the hub without the Super key with `omarchy-shell shell toggle io.github.arammkrt.central-hub`.

## Settings file

Settings are saved in `~/.local/state/omarchy/omarchy-central-hub.ini`, or under `$XDG_STATE_HOME` when that is set. To see the first-launch setup again, close the hub, set `setupDone=false` there and restart the shell.

Add new properties to `Preferences.qml` last. When a key is missing from the file, Qt saves every property while it is still loading, and any property declared after the missing one loses its value.

## How it works

- **Opening:** a tap of Super sends the global shortcut `omarchy-central-hub:toggle` to the running shell, so no process starts.
- **Super key:** the hub loads `super-key.lua` into the running Hyprland with `hyprctl eval`, and again after each config reload. It edits no files. It first reads the current bindings, so it never adds a second one or replaces someone else's.
- **Top bar button:** saving the setup swaps `omarchy.menu` for the hub on the bar, and switching it off puts it back. The hub's widget stays in the bar's layout even while hidden, because Omarchy turns a plugin off when its widget leaves the bar.
- **First launch:** the setup opens by itself until it is saved. The two switches above do nothing before that.
- **Removal:** Omarchy has no removal hook, but it unloads a plugin before deleting it. `Component.onDestruction` in `Overview.qml` then starts a short script that waits a second, puts `omarchy.menu` back and unbinds Super. Restarts and updates also unload the plugin, so the script stops if the plugin's folder and its `shell.json` entry are both still there. When testing a change to this code, restart the shell first, or it may still run the old version.
- **Previews:** Quickshell captures each window and Hyprland supplies its position and size. **Auto** updates about 10 times a second when plugged in, updates only the window you point at about 5 times a second on battery, and keeps still pictures in Power Saver. A failed capture is retried up to three times.
- **Omarchy menus:** the hub loads Omarchy's own menu component, including personal entries, and hands actions to `omarchy-menu summon`. This relies on that component's internal methods, so check it after Omarchy updates.
- **Dropping an app on a workspace:** the hub asks for a new window there and watches for it for up to eight seconds. If it opens elsewhere, the hub moves it.
- **No Hyprland fade:** Hyprland fades layers in and out by default, which would play on top of the hub's own animation. The hub turns that off for itself with `hyprctl eval` when it starts and after each Hyprland config reload.
- **Glassy background:** the hub asks Hyprland to blur what is behind it with `BackgroundEffect.blurRegion`, so nobody has to add a Hyprland rule. It asks only while the top bar is glassy.

## Check by hand after an Omarchy update

Last tested with Omarchy 4.6.3, Quickshell 0.3.2 and Hyprland 0.57.2.

1. Open the hub on each monitor, and scroll past the first five workspaces.
2. Search for a window, an app and an Omarchy command, and run the command.
3. Move a window to another workspace, and drop an app on one.
4. Open it with Omarchy's reduced motion on.

## Release

1. Raise `version` in `manifest.json`, then commit and push.
2. If the demo video changed, drag `media/demo.mp4` into the README in GitHub's editor and use the link it makes in place of the old one. GitHub hosts and plays it from there. Git ignores the local file, so installs stay small.
3. Ask the marketplace to list the new commit with its [verification form](https://github.com/omacom/omarchy-plugin-marketplace/issues/new?template=verify-plugin.yml).

The plugin ID is permanent once the plugin is listed.
