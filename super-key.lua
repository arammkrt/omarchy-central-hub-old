-- Opens the hub with a tap of Super. Overview.qml loads this while Hyprland is
-- running and finds the bindings again by their description.
for _, key in ipairs({ "Super_L", "Super_R" }) do
  -- Signal the running shell directly instead of starting a process per tap.
  -- The function keeps this a plain release bind, so Super combinations do not fire it.
  local function toggle()
    hl.dispatch(hl.dsp.global("omarchy-central-hub:toggle"))
  end
  -- Lets the keybindings menu run this entry.
  o.bind_commands[toggle] = "omarchy-shell shell toggle io.github.arammkrt.central-hub"
  o.bind("SUPER + " .. key, "Omarchy Central Hub overview", toggle, { release = true, non_consuming = true })
end
