# Omarchy Central Hub

Tap **Super** to see every window, workspace and app in one place. A plugin for the [Omarchy](https://omarchy.org/) shell.

![The hub opening over a desktop with several windows](preview.gif)

[Install](#install) · [Shortcuts](#shortcuts)

https://github.com/user-attachments/assets/57d3bc7a-8970-4609-87ac-dc5a9eb9d013

## See every window

Every open window, side by side, from every workspace. Click one to go to it.

![Opening the hub and clicking a window to jump to it](media/windows.gif)

## Rearrange without leaving

Drag a window onto another workspace to move it there. Point at a window and click the **X** to close it.

![Dragging a window to another workspace, then closing one](media/arrange.gif)

## Search everything

Just start typing to find open windows, apps and Omarchy commands. Choosing an app opens it on the workspace you're on, even if it's already open somewhere else. Choosing a window takes you to it. A few apps only allow one window, and those show the one they have.

![Typing a word, then picking an open window to jump to it](media/search.gif)

## Open apps where you want them

Click an app to open it here. Drag it onto a workspace to open it there while you stay where you are.

![Dragging an app from the grid onto a workspace](media/apps.gif)

## Browse Omarchy's menus

Themes, settings, updates and your own menu entries, as a list or a grid.

![Omarchy's menus as a list, then as a grid](media/menus.gif)

## Pick your layout

Put workspaces on the left, right, above or below. Show previews in an even grid, or let each window keep its own shape.

![Workspaces moving to each side of the screen, then the two preview sizes](media/layouts.gif)

## Match your desktop, or don't

The hub follows your theme, top bar and window corners. Prefer rounded corners on a sharp desktop? Switch **Corners** to **Rounded** in Settings.

![The hub changing with the top bar, corners and theme](media/style.gif)

## Shortcuts

Everything works without a mouse.

![Moving through the hub with the keyboard only](media/keyboard.gif)

| Key | What it does |
| --- | --- |
| **Super** | Open or close the hub |
| **Arrow keys** | Move around |
| **Enter** | Open what's selected |
| **Tab** | Switch between workspaces and the main area |
| **Ctrl + Tab** | Next tab: Preview, Applications, Omarchy |
| **Ctrl + ,** | Settings |
| **Esc** | Clear the search, go back, or close |

## Settings

The first launch lets you pick what you prefer. Everything can be changed later from the gear in the bottom right corner.

![Choosing a layout on first launch](media/first-launch.gif)

| Setting | Choices |
| --- | --- |
| **Open with Super** | On or off |
| **Replace the Omarchy button** | On or off. One of these two always stays on. |
| **Open on** | The tab you see first |
| **Preview sizes** | Even grid, or each window's own shape |
| **Close buttons** | Show or hide the X on windows |
| **Animations** | On or off |
| **Corners** | Match Omarchy, or always rounded |
| **Workspaces** | Above, left, right or below |
| **Live previews** | Auto, all windows, only the one you point at, or still pictures. Auto updates less on battery. |
| **Menu view** | List or grid |
| **Background transparency** | One value for each top bar style |

## Install

```sh
omarchy plugin add https://github.com/arammkrt/omarchy-central-hub --enable
```

The setup opens by itself. Two switches there are on by default, and neither does anything until you press **Save**:

- **Open with Super** opens the hub with a tap of Super. If Super already does something else on your computer, the hub leaves it alone.
- **Replace the Omarchy button** puts the hub's button in the top bar in place of Omarchy's.

If you close the setup without saving, it comes back the next time you log in. To open it sooner, run `omarchy-shell shell toggle io.github.arammkrt.central-hub`.

There is nothing else to install: the hub only uses tools that come with Omarchy. Tested with Omarchy 4.6.3.

## Update

```sh
omarchy plugin update io.github.arammkrt.central-hub
```

## Remove

```sh
omarchy plugin remove io.github.arammkrt.central-hub
```

A moment later, Omarchy's own button is back in the top bar and the Super key is free again.

## Good to know

- Previews stay in memory while the hub is open and are never saved to disk.
- An app with unsaved work can still ask before it closes.
- Some apps only ever run one window. Dropping one on a workspace may leave that window where it is.
- A window scrolled fully off screen shows its icon instead of a picture.

Changing the code? See [DEVELOPMENT.md](DEVELOPMENT.md).

## License

[MIT](LICENSE). The top bar button is adapted from [Omarchy](https://github.com/omacom/omarchy), also MIT. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
