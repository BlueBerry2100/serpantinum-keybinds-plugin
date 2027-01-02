import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import bindings
from keymap import key_name


SHORTCUT = dict(name="Run test", keys="SUPER + SHIFT + 1", group=0, type="exec", cmd="echo test")
CASES = {
    "niri": (
        'binds {\n    Mod+Return { spawn "kitty"; }\n',
        '    Mod+M {\n        spawn "echo" "}";\n    }\n'
        '    /* a comment with a nested /* } */ comment\n    Mod+X { close-window; }\n    */\n',
        '    Mod+Q { close-window; }\n} // binds\nother {\n    Mod+X { close-window; }\n}\n',
    ),
    "sway": (
        'bindsym $mod+Return exec kitty\r\n',
        'bindcode $mod+42 exec keep-me\r\n',
        'bindsym $mod+Q kill\r\n',
    ),
    "mango": (
        'bind=SUPER,Return,spawn,kitty\n',
        'axisbind=SUPER,UP,viewtoleft,0\n',
        'bind=SUPER,Q,killclient\n',
    ),
    "hyprland": (
        'hl.bind(mainMod .. " + Return", hl.dsp.exec_cmd("kitty"), { locked = true }) -- keep\n',
        'hl.bind(customMod .. " + A", customAction)\n',
        'hl.bind(mainMod .. " + Q", hl.dsp.window.close())\n',
    ),
    "umbriel": (
        '[keybinds]\n"Mod+Return" = "spawn kitty"\n',
        '"Mod+K" = { unsupported = "object" }\n',
        '"Mod+Q" = "window-close"\n[other]\nx = 1\n',
    ),
}


class BindingTests(unittest.TestCase):
    def setUp(self):
        temp = self.enterContext(tempfile.TemporaryDirectory())
        self.root = Path(temp)
        self.env = dict(os.environ, XDG_CONFIG_HOME=temp, NIRI_CONFIG="", SWAYSOCK="", UMBRIEL_SOCKET="")
        self.enterContext(patch.dict(os.environ, self.env))

    def config_file(self, wm, text):
        path = self.root / bindings.FILES[wm]
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(text.encode())
        return path

    def cli(self, wm, request=None):
        adapter = Path(bindings.__file__).resolve()
        result = subprocess.check_output(
            [sys.executable, "-B", str(adapter), wm, json.dumps(request)],
            env=self.env,
            text=True,
        )
        return json.loads(result)

    def test_sway_fallback_folder(self):
        path = self.config_file("sway", CASES["sway"][0])
        fallback = self.root / "sway/configDir"
        fallback.mkdir()
        path.rename(fallback / "keybinds")
        self.assertEqual(self.cli("sway")["folder"], str(fallback))

    def test_round_trip_on_five_formats(self):
        for wm, (first, unsupported, last) in CASES.items():
            with self.subTest(wm=wm):
                path = self.config_file(wm, first + unsupported + last)
                original = path.read_bytes()
                path.chmod(0o644)
                current = bindings.main(wm, None)
                self.assertEqual(current["folder"], str(path.parent))
                self.assertEqual(len(current["binds"]), 2)
                self.assertEqual(current["binds"][1]["label"], "closeWindow")
                with patch.object(bindings.subprocess, "run", return_value=subprocess.CompletedProcess([], 0)):
                    current = bindings.main(wm, dict(version=current["version"], index=0, item=SHORTCUT))
                    self.assertEqual(current["binds"][0]["keys"], SHORTCUT["keys"])
                    self.assertEqual(path.with_name(path.name + ".blueberry.bak").read_bytes(), original)
                    self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o644)
                    if wm == "hyprland":
                        self.assertIn(b'{ locked = true }) -- keep', path.read_bytes())
                    current = bindings.main(wm, dict(
                        version=current["version"], index=-2, item=dict(SHORTCUT, keys="SUPER + F12")
                    ))
                    self.assertEqual(len(current["binds"]), 3)
                    current = bindings.main(wm, dict(version=current["version"], index=0, item=None))
                self.assertEqual(len(current["binds"]), 2)
                self.assertIn(unsupported.encode(), path.read_bytes())
                self.assertIn(last.splitlines()[0].encode(), path.read_bytes())

    def test_keysym_check_can_fall_back(self):
        cfg = bindings.Config("sway", CASES["sway"][0])
        with patch.object(bindings.ctypes, "CDLL", side_effect=OSError):
            self.assertEqual(cfg.change(-2, SHORTCUT).items[1]["keys"], SHORTCUT["keys"])
            with self.assertRaisesRegex(ValueError, "^invalid$"):
                bindings.render_key("sway", "SUPER + ;")
        with patch.object(bindings.ctypes, "CDLL") as library:
            library.return_value.xkb_keysym_from_name.return_value = 0
            with self.assertRaisesRegex(ValueError, "^invalid$"):
                bindings.render_key("sway", "SUPER + Unknown")

    def test_niri_preserves_shell_and_literal_arguments(self):
        cfg = bindings.Config("niri", 'binds {\n    Mod+T { spawn "kitty"; }\n}\n')
        for cmd in ('printf foo | cat', 'cat ~/file', 'echo "$(date)"',
                    "echo \"'$HOME'\"", 'echo *.txt', 'NAME=test printenv NAME'):
            with self.subTest(cmd=cmd):
                item = dict(SHORTCUT, cmd=cmd)
                self.assertIn('spawn-sh "', cfg.change(-2, item).text)
                edited = cfg.change(0, item)
                self.assertEqual(edited.items[0]["cmd"], cmd)
                self.assertIn('spawn-sh "echo simple"', edited.change(
                    0, dict(edited.items[0], cmd="echo simple")
                ).text)
        for cmd in ("printf '%s' 'a|b' '~' '$HOME'", r"echo \$HOME", r'echo "\$HOME"'):
            with self.subTest(cmd=cmd):
                self.assertTrue(bindings.command_text("niri", cmd).startswith('spawn "'))

    def test_sway_explains_separators_without_writing(self):
        path = self.config_file("sway", CASES["sway"][0])
        before = path.read_bytes()
        for cmd in ("echo a; echo b", "echo a,b"):
            with self.subTest(cmd=cmd):
                request = dict(version=self.cli("sway")["version"], index=-2, item=dict(SHORTCUT, cmd=cmd))
                self.assertEqual(self.cli("sway", request), {"error": "swaySeparator"})
        self.assertEqual(path.read_bytes(), before)

    def test_symlinks_are_distinguished_from_missing_files(self):
        self.assertEqual(self.cli("sway"), {"error": "missing"})
        path = self.config_file("sway", CASES["sway"][0])
        target = self.root / "actual-bindings"
        path.rename(target)
        path.symlink_to(target)
        self.assertEqual(self.cli("sway"), {"error": "linked"})
        target.unlink()
        self.assertEqual(self.cli("sway"), {"error": "linked"})

    def test_failed_niri_validation_restores_contents_and_mode(self):
        path = self.config_file("niri", "".join(CASES["niri"]))
        before = path.read_bytes()
        path.chmod(0o640)
        current = bindings.main("niri", None)
        with patch.object(bindings.subprocess, "run", return_value=subprocess.CompletedProcess([], 1)):
            with self.assertRaisesRegex(ValueError, "^invalid$"):
                bindings.main("niri", dict(version=current["version"], index=-2, item=SHORTCUT))
        self.assertEqual(path.read_bytes(), before)
        self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o640)

    def test_stale_version_refuses_write(self):
        path = self.config_file("hyprland", CASES["hyprland"][0])
        current = self.cli("hyprland")
        path.write_bytes(path.read_bytes() + b"-- external edit\n")
        before = path.read_bytes()
        self.assertEqual(self.cli("hyprland", dict(
            version=current["version"], index=0, item=SHORTCUT
        )), {"error": "changed"})
        self.assertEqual(path.read_bytes(), before)

    def test_duplicate_shortcuts_are_rejected_including_workspace_digits(self):
        sway = bindings.Config("sway", CASES["sway"][0], {"$mod": "SUPER"})
        hyprland = bindings.Config(
            "hyprland",
            'hl.bind(mainMod .. " + SHIFT + " .. key, hl.dsp.exec_cmd("workspace " .. ws .. " move"))\n',
            {"MAINMOD": "SUPER"},
        )
        for cfg, keys in ((sway, "SUPER + RETURN"), (hyprland, SHORTCUT["keys"])):
            with self.subTest(wm=cfg.wm, keys=keys):
                with self.assertRaisesRegex(ValueError, "^conflict$"):
                    cfg.change(-2, dict(SHORTCUT, keys=keys))

    def test_niri_multiline_shortcut_is_reserved(self):
        path = self.config_file("niri", "".join(CASES["niri"]))
        original = path.read_bytes()
        current = self.cli("niri")
        self.assertEqual(current["reserved"], ["Mod + M"])
        self.assertEqual(self.cli("niri", dict(
            version=current["version"], index=-2, item=dict(SHORTCUT, keys="Mod + M")
        )), {"error": "conflict"})
        self.assertEqual(path.read_bytes(), original)

    def test_sway_custom_modifier_does_not_replace_physical_super(self):
        config = self.config_file("sway", "set $leader Mod1\n" + CASES["sway"][0].replace("$mod", "$leader"))
        current = self.cli("sway")
        self.assertEqual(current["modifiers"], {"$leader": "ALT"})
        self.assertEqual(current["binds"][0]["keys"], "$leader + Return")
        self.assertEqual(self.cli("sway", dict(
            version=current["version"], index=-2, item=dict(SHORTCUT, keys="ALT + Return")
        )), {"error": "conflict"})
        with patch.object(bindings.subprocess, "run", return_value=subprocess.CompletedProcess([], 0)):
            bindings.main("sway", dict(
                version=current["version"], index=-2, item=dict(SHORTCUT, keys="SUPER + Return"),
            ))
        self.assertIn("bindsym Mod4+Return exec echo test", config.read_text())
        self.assertIn("bindsym $leader+Return exec kitty", config.read_text())

    def test_hyprland_workspace_modifier_can_be_changed_to_a_literal(self):
        cfg = bindings.Config(
            "hyprland",
            '  hl.bind(mainMod .. " + SHIFT + " .. key, hl.dsp.exec_cmd("workspace " .. ws .. " move"))\n',
        )
        updated = cfg.change(0, dict(cfg.items[0], keys="ALT + SHIFT"))
        self.assertIn('hl.bind("SHIFT + ALT + " .. key,', updated.text)
        self.assertNotIn("mainMod", updated.text)

    def test_sway_reads_mod_from_nested_includes(self):
        main = self.root / "sway/configDir"
        main.mkdir(parents=True)
        (main / "keybinds").write_text("bindsym $mod+Return exec kitty\n")
        (self.root / "sway/config").write_text("include configDir/variables\ninclude configDir/keybinds\n")
        (main / "variables").write_text('include "defaults/*.conf"\n')
        (main / "defaults").mkdir()
        (main / "defaults/mod.conf").write_text("set $mod Mod4\ninclude ../variables\n")
        current = self.cli("sway")
        self.assertEqual(current["modifiers"], {"$mod": "SUPER"})
        self.assertEqual(self.cli("sway", dict(
            version=current["version"], index=-2, item=dict(SHORTCUT, keys="SUPER + Return"),
        )), {"error": "conflict"})
        self.assertEqual((main / "keybinds").read_text(), "bindsym $mod+Return exec kitty\n")

    def test_umbriel_uses_native_default_or_custom_modifier(self):
        path = self.config_file("umbriel", '[keybinds]\n"Mod+Return" = "spawn kitty"\n')
        root = self.root / "umbriel/config.toml"
        for contents, modifier in (('[include]\nfiles = ["config/keybinds.toml"]\n', "SUPER"),
                                    ('[general]\nmod_key = "Alt"\n', "ALT"),
                                    ('[general]\nmod_key = "Logo"\n', "SUPER")):
            with self.subTest(modifier=modifier):
                root.write_text(contents)
                current = self.cli("umbriel")
                self.assertEqual(current["modifiers"], {"MOD": modifier})
                self.assertEqual(self.cli("umbriel", dict(
                    version=current["version"], index=-2, item=dict(SHORTCUT, keys=modifier + " + Return"),
                )), {"error": "conflict"})
        self.assertEqual(path.read_text(), '[keybinds]\n"Mod+Return" = "spawn kitty"\n')

    def test_umbriel_uses_alt_for_nested_outputs(self):
        path = self.config_file("umbriel", '[keybinds]\n"Mod+Return" = "spawn kitty"\n')
        with patch.dict(os.environ, UMBRIEL_SOCKET="/fixture.sock"), patch.object(
            bindings.subprocess, "check_output", return_value=b'[{"name":"X11-1"},{"name":"HEADLESS-1"}]'
        ):
            current = bindings.main("umbriel", None)
            self.assertEqual(current["modifiers"], {"MOD": "ALT"})
            with self.assertRaisesRegex(ValueError, "^conflict$"):
                bindings.main("umbriel", dict(
                    version=current["version"], index=-2, item=dict(SHORTCUT, keys="ALT + Return"),
                ))
        self.assertEqual(path.read_text(), '[keybinds]\n"Mod+Return" = "spawn kitty"\n')

    def test_key_name_uses_the_layout_instead_of_qwerty_positions(self):
        try:
            bindings.ctypes.CDLL("libxkbcommon.so.0")
        except OSError:
            self.skipTest("libxkbcommon is not available")
        for layout, code, char, expected in (
            ("us", 10, "!", "1"),
            ("fr", 10, "1", "ampersand"),
            ("us,ru", 24, "Й", "q"),
            ("ru,us", 24, "Й", "q"),
            ("ru,fr", 24, "Й", "a"),
            ("ru", 24, "Й", "Cyrillic_shorti"),
        ):
            with self.subTest(layout=layout):
                self.assertEqual(key_name(code, char, {"layout": layout}), expected)

    def test_niri_inserts_after_comment_before_closing_brace(self):
        for ending in ("    /* comment\n    */ ", "    /* comment */ "):
            with self.subTest(ending=ending):
                text = 'binds {\n    Super+Q { close-window; }\n' + ending + '} // binds\n'
                cfg = bindings.Config("niri", text)
                updated = cfg.change(-2, SHORTCUT)
                self.assertEqual(len(updated.items), 2)
                self.assertIn(ending.rstrip() + " \n// blueberry.keybinds ", updated.text)
                self.assertTrue(updated.text.endswith("} // binds\n"))

    def test_localized_builtin_label_does_not_replace_stored_name(self):
        line = 'hl.bind(mainMod .. " + Return", hl.dsp.exec_cmd(terminal))\n'
        cfg = bindings.Config("hyprland", line)
        self.assertEqual(cfg.items[0]["label"], "terminal")
        edited = cfg.change(0, dict(cfg.items[0], keys="SUPER + T"))
        self.assertIn("hl.dsp.exec_cmd(terminal)", edited.text)
        self.assertNotIn(bindings.MARK, edited.text)
        renamed = edited.change(0, dict(edited.items[0], name="My terminal"))
        self.assertEqual(renamed.items[0]["name"], "My terminal")
        self.assertNotIn("label", renamed.items[0])
