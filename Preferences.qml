pragma Singleton

import QtCore as Core
import Quickshell
import qs.Commons

Core.Settings {
    location: Util.fileUrl((Quickshell.env("XDG_STATE_HOME") ||
        Quickshell.env("HOME") + "/.local/state") + "/omarchy/omarchy-central-hub.ini")

    // Add new preferences last. When a key is missing from the file, Qt saves
    // every property mid-load, so any declared after it would lose its value.

    // Read the old preference when no position has been chosen yet.
    property bool vertical: true
    property string workspacePosition: ""
    property string omarchyView: "list"
    // Set once the first-launch setup is confirmed.
    property bool setupDone: false
    // "auto" follows the power source. "always", "hovered" and "off" ignore it.
    property string livePreviews: "auto"
    // Backdrop transparency in percent for each top bar background.
    property int opaqueTransparency: 0
    property int glassyTransparency: 65
    property int clearTransparency: 15
    // Tab shown on open: "preview", "apps" or "omarchy".
    property string startTab: "preview"
    // Preview slots: "fixed" are all equal, "dynamic" follow each window.
    property string previewSizes: "dynamic"
    // Show a close button on the hovered window in Preview.
    property bool closeButtons: true
    // Off stops every animation in the hub, whatever Omarchy's own setting.
    property bool animations: true
    // "omarchy" follows the window corners, "rounded" ignores them.
    property string corners: "omarchy"
    // Neither of these takes effect until the first-launch setup is saved.
    // Open the hub with a tap of Super.
    property bool openWithSuper: true
    // Show the hub's top bar button in place of Omarchy's.
    property bool replaceMenuButton: true
}
