# Keyboard shortcuts for Serpantinum

[Русский](README.ru.md) · [Serpantinum plugin guide](https://serpantinum.dev/plugins/using)

Find a shortcut by name, key combination or command. Click a row to change it, or record a new combination and check whether it is already taken. The editor reads the active compositor’s shortcut file and keeps unrelated bindings in place.

![Keyboard shortcuts on Hyprland with sample bindings](preview.png)

Click **Open folder** at the bottom left to open the directory containing the active shortcut file in your file manager via `xdg-open`.

The editor opens as a shell overlay by default. Enable **Classic window** in the plugin settings and reopen the editor to use your window manager’s shortcuts for closing, moving or sending the focused window to another workspace. Your window manager determines which actions are available.

## Get started

Use Serpantinum 2.8 or later with SDK 1 and a supported shortcut file. The native file adapters require Python 3.11 or later and use libxkbcommon for extra key-name validation when it is available. The Hyprland JSON adapter uses Quickshell directly.

For a local checkout, run this in the folder containing the manifest.

```sh
serpantinum plugin validate .
serpantinum plugin link .
serpantinum plugin ipc blueberry.keybinds toggleEditor
```

You can also open **Keyboard shortcuts** from the Serpantinum menu. Select **Bind Super + K** once for each configuration. This option appears when the shortcut is free in the current file and the editor has no binding there. If the combination is taken, use **Add** with a different combination and the last command above. When migrating from the legacy mod, replace its old toggle command in the existing binding.

## Using the editor

- **Ctrl + F** searches all groups. Try typing `super+k`.
- Click a category to filter the list or a section heading to collapse it. **Add** uses the selected category.
- Click a row to edit it. If the compositor intercepts a key, enter its name manually. Built-in actions retain their original commands.
- Click **Delete** and confirm to remove a shortcut.
- **Esc** cancels capture, cancels editing, clears search or closes the panel. Drag the title to move it.

The UI follows the shell language. English, Russian, Ukrainian, German, French and Spanish are included. User-defined names stay in their original language.

In **Plugins**, choose a window, popup or public IPC method from a loaded plugin and select **Assign shortcut**. The editor lists windows intended to be opened on demand and skips windows that start with the shell, such as status overlays. The editor fills in the command. Add any arguments an IPC method needs in **Command**, then record or type a combination and save. Use **Hide** to remove an action from the list and **Hidden** to restore it. Hiding an action keeps its assigned shortcut.

## Supported files

Paths are relative to `$XDG_CONFIG_HOME`, normally `~/.config`. The main compositor configuration must include the file. The editor targets the split, single-line bindings shipped with Serpantinum. It cannot discover conflicts in other files or parse arbitrary scripts, custom macros or multiline bindings.

| Compositor | Shortcut file | How changes take effect |
| --- | --- | --- |
| Hyprland | `hypr/keybinds.json` with its existing Lua loader, otherwise `hypr/config/keybinds.lua` | `hyprctl reload` |
| Niri | `niri/config/keybinds.kdl` | Automatic. A failed `niri validate` restores the previous version if the file is unchanged. |
| Sway | `sway/config/keybinds` or `sway/configDir/keybinds` | `swaymsg reload` |
| Mango | `mango/config/keybinds.conf` | `mmsg dispatch reload_config` |
| Umbriel | `umbriel/config/keybinds.toml` | Automatic |

For Sway, check that the include path matches the directory on disk. Put commands with commas or semicolons in a script before binding them in Sway. Niri uses `spawn` for simple argument lists and `spawn-sh` for shell syntax such as pipes and substitutions. Edit the target directly if the native binding file is a symlink.

Recorded modifiers are saved literally. Existing aliases such as `$mod` and `Mod` keep their spelling and are included in conflict checks when their values can be determined from the compositor settings. For layout-dependent keys, capture looks up the base symbol in the current XKB keymap. If capture cannot identify it, you can enter its XKB name manually.

## Permissions and recovery

**compositor** identifies the session and selects keyboard focus behavior. **exec** runs the bundled Python adapter and the reload or validation commands listed above. Recording only handles key presses in the focused editor while capture is active. The plugin does not test-run the commands you enter. Reloading a compositor may trigger its own startup rules.

The plugin does not use the network or collect analytics. Command text may appear in local process arguments and configuration backups. Keep secrets out of bindings.

Before the first edit, back up your configuration. For native files, the previous version is kept alongside the file with a `.blueberry.bak` suffix. The JSON adapter writes atomically without creating a backup. If the file changes externally, reopen the editor before retrying. To undo a native change, close the editor, restore the backup and reload the compositor.

Remove the editor shortcut before uninstalling. To disconnect a local checkout, run `serpantinum plugin unlink blueberry.keybinds`.

## Regression checks

```sh
python3 -B -m unittest discover -s tests -v
bash tests/run_editor_smoke.sh /path/to/serpantinum/src/quickshell
```

The Python tests use temporary configs for all five native formats. The Quickshell smoke test uses the supplied Serpantinum SDK offscreen and checks shortcut capture, display names and delete confirmation.

## License

[GNU AGPL version 3 or later](LICENSE) · BlueBerry2100
