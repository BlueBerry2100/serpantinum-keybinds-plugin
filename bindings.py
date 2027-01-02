"""Line-preserving editor for Serpantinum's split compositor configurations."""
import ctypes
import glob
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import stat
import subprocess
import sys
import tempfile
import tomllib

FILES = {"niri": "niri/config/keybinds.kdl", "sway": "sway/config/keybinds",
         "mango": "mango/config/keybinds.conf", "umbriel": "umbriel/config/keybinds.toml",
         "hyprland": "hypr/config/keybinds.lua"}
RELOAD = {"sway": ["swaymsg", "reload"], "mango": ["mmsg", "dispatch", "reload_config"],
          "hyprland": ["hyprctl", "reload"]}
MODS = {"SUPER": "Super", "SHIFT": "Shift", "CTRL": "Ctrl", "ALT": "Alt"}
ALIASES = {"MOD4": "SUPER", "WIN": "SUPER", "META": "SUPER", "CONTROL": "CTRL", "MOD1": "ALT"}
SYMBOLIC_MOD = {"sway": "$mod", "niri": "Mod", "umbriel": "Mod", "hyprland": "mainMod"}
SWAY_VAR = re.compile(r'\$[a-zA-Z_][a-zA-Z0-9_]*')
SYMS = "Return Tab BackSpace Delete Home End Left Right Down Up Insert Print Prior Next Escape Menu".split()
SYMS += "space minus equal comma period slash semicolon apostrophe backslash bracketleft bracketright grave".split()
SYMS += "XF86MonBrightnessDown XF86MonBrightnessUp XF86AudioPlay XF86AudioPause XF86AudioNext XF86AudioPrev XF86AudioMute XF86AudioMicMute XF86AudioLowerVolume XF86AudioRaiseVolume XF86PowerOff".split()
MARK = "blueberry.keybinds "
Q = r'"(?:[^"\\]|\\.)*"'
KDL_TOKEN = re.compile(
    r'(?P<raw_v1>r(?P<v1_hashes>\#*)".*?"(?P=v1_hashes))'
    r'|(?P<raw_v2>(?P<v2_hashes>\#+)(?P<raw_quote>"""|").*?(?P=raw_quote)(?P=v2_hashes))'
    r'|(?P<string>""".*?"""|"(?:[^"\\]|\\.)*")'
    r'|(?P<line_comment>//[^\r\n]*)|(?P<block_comment>/\*)',
    re.DOTALL,
)
KDL_BLOCK_COMMENT = re.compile(r'/\*|\*/')
SHELL_TOKEN = re.compile(r"""'[^']*'|"(?:[^"\\]|\\.)*"|\\.|[^'"\\]""")
BUILTIN_LABELS = {
    action: label
    for label, actions in {
        "closeWindow": ("hl.dsp.window.close", "close-window", "kill", "killclient", "window-close"),
        "floating": ("hl.dsp.window.float", "toggle-window-floating", "floating",
                     "togglefloating", "window-toggle-floating"),
        "maximize": ("maximize-window-to-edges",),
        "focusWindow": ("hl.dsp.focus", "focus-column", "focus-window", "focus", "focusdir", "window-focus"),
        "moveWindow": ("hl.dsp.window.move", "move-column", "move", "exchange_client", "column-move"),
        "resizeWindow": ("hl.dsp.window.resize", "set-column-width", "set-window-height",
                         "resize", "resizewin", "setmfact", "window-modify"),
        "switchWorkspace": ("focus-workspace", "workspace", "view", "viewtoleft", "viewtoright", "workspace-switch"),
        "moveToWorkspace": ("move-column-to-workspace", "tag", "tagtoleft", "tagtoright", "window-move-to-workspace"),
        "scratchpad": ("toggle_scratchpad", "scratchpad", "scratchpad-toggle"),
        "overview": ("toggle-overview",),
    }.items()
    for action in actions
}

def check(ok, error="format"):
    if not ok:
        raise ValueError(error)

def quote(s):
    return json.dumps(s, ensure_ascii=False)

def combo(s, wm=None):
    parts = [x.strip() for x in s.split("+")]
    symbolic = SYMBOLIC_MOD.get(wm)
    names = {**ALIASES, **({symbolic.upper(): symbolic} if symbolic else {})}
    modifiers = parts[:-1]
    sway_names = sorted({x for x in modifiers if wm == "sway" and SWAY_VAR.fullmatch(x)})
    mods = [x if x in sway_names else names.get(x.upper(), x.upper()) for x in modifiers]
    key = parts[-1]
    order = sway_names + (["MOD2", "MOD3", "MOD5"] if wm == "sway" else [symbolic] if symbolic else []) + list(MODS)
    check(all(x in order for x in mods) and len(set(mods)) == len(mods)
          and re.fullmatch(r'[a-zA-Z0-9_]+', key) and key.upper() not in MODS, "invalid")
    return " + ".join([m for m in order if m in mods] + [key])

def hypr_key(parts):
    if parts[0] == "mainMod":
        return "mainMod .. " + quote(" + " + " + ".join(parts[1:]))
    return quote(" + ".join(parts))

def render_key(wm, keys):
    parts = combo(keys, wm).split(" + ")
    key = parts.pop()
    try:
        xkb = ctypes.CDLL("libxkbcommon.so.0")
    except OSError:
        # Some environments (including NixOS) do not expose it to Python.
        pass
    else:
        check(xkb.xkb_keysym_from_name(key.encode(), 1) != 0, "invalid")
    key = next((k for k in SYMS if k.lower() == key.lower()), key)
    if wm == "mango":
        return ("+".join(parts) or "NONE") + "," + key
    if wm == "hyprland":
        return hypr_key(parts + [key])
    names = dict(MODS, SUPER="Mod4") if wm == "sway" else MODS
    return "+".join([names.get(m, m) for m in parts] + [key])

def group(action):
    if "workspace" in action: return 3
    if "screenshot" in action: return 6
    if "playerctl" in action or " volume " in action or "brightness" in action: return 5
    if " lock" in action or " reload" in action: return 4
    if "serpantinum" in action: return 1
    return 0

def builtin_label(action):
    if action == "hl.dsp.exec_cmd(terminal)":
        return "terminal"
    if action.startswith("hl.dsp.window.fullscreen("):
        return "maximize" if re.search(r'\bmode\s*=\s*["\']maximized["\']', action) else "fullscreen"
    if action.startswith("move container to workspace "):
        return "moveToWorkspace"
    name = re.split(r'[\s,(]', action, maxsplit=1)[0]
    while name:
        if name in BUILTIN_LABELS:
            return BUILTIN_LABELS[name]
        name, _, _ = name.rpartition("-")
    return None

def parse_line(wm, line):
    """Return key/action spans so unrelated flags, whitespace and comments survive."""
    command = None
    if wm == "niri":
        m = re.fullmatch(r'\s*(\S+)(?:\s+[^{}]*)?\{\s*(.+?)\s*;?\s*\}\s*(?://.*)?', line)
        check(m)
        action = m[2]
        if re.fullmatch(r'spawn(?:\s+'+Q+r')+', action):
            command = shlex.join(json.loads(x) for x in re.findall(Q, action))
        elif re.fullmatch(r'spawn-sh\s+'+Q, action):
            command = json.loads(action.split(None, 1)[1])
    elif wm == "sway":
        m = re.fullmatch(r'\s*bindsym\s+(?:--\S+\s+)*(\S+)\s+(.+?)\s*', line)
        check(m)
        action = m[2]
        if action.startswith("exec ") and not action.startswith("exec --"):
            command = action[5:]
    elif wm == "mango":
        m = re.fullmatch(r'\s*bind[a-z]*\s*=\s*([^,]+,[^,]+),(.+?)\s*', line)
        check(m)
        action = m[2]
        if action.startswith("spawn,"): command = action[6:]
    elif wm == "umbriel":
        m = re.fullmatch(r'\s*"([^"]+)"\s*=\s*(?:\{\s*action\s*=\s*)?('+Q+r').*', line)
        check(m)
        action = json.loads(m[2])
        if action.startswith("spawn "): command = action[6:]
    else:
        m = re.fullmatch(r'\s*hl\.bind\(((?:mainMod\s*\.\.\s*)?'+Q+r'),\s*(hl\.dsp\.[\w.]+\(.*?\))(?:,\s*\{.*\})?\)\s*(?:--.*)?', line)
        check(m)
        action = m[2]
        if re.fullmatch(r'hl\.dsp\.exec_cmd\('+Q+r'\)', action):
            command = json.loads(action[action.index("(")+1:-1])
    key = m[1]
    if wm == "mango": key = re.sub("^NONE,", "", key).replace(",", "+")
    if wm == "hyprland": key = re.sub(r'^mainMod\s*\.\.\s*', "mainMod", key).replace('"', '')
    name = command or action
    item = dict(name=name, keys=combo(key, wm), group=group(command) if command else 2,
                type="exec" if command else "dispatch", cmd=command or "")
    if not command and (label := builtin_label(action)):
        item["label"] = label
    return item, m

def kdl_structure(text):
    """Hide strings and comments before tracking braces, keeping line boundaries."""
    parts = []
    start = 0
    while match := KDL_TOKEN.search(text, start):
        parts.append(text[start:match.start()])
        end = match.end()
        replacement = " "
        if match["block_comment"]:
            depth = 1
            for delimiter in KDL_BLOCK_COMMENT.finditer(text, end):
                depth += 1 if delimiter[0] == "/*" else -1
                if depth == 0:
                    end = delimiter.end()
                    break
            check(depth == 0)
        elif not match["line_comment"]:
            replacement = "_"
        parts.append(re.sub(r'[^\r\n\v\f\x1c-\x1e\x85\u2028\u2029]', replacement, text[match.start():end]))
        start = end
    parts.append(text[start:])
    return "".join(parts).splitlines()

def needs_shell(cmd):
    if re.match(r'\s*[a-zA-Z_][a-zA-Z_0-9]*=', cmd):
        return True
    for token in SHELL_TOKEN.findall(cmd):
        if token[0] == '"':
            if any(match[1] for match in re.finditer(r'\\.|([$`])', token[1:-1])):
                return True
        elif len(token) == 1 and token in "|&;<>()$`~*?[]#{}":
            return True
    return False

def command_text(wm, cmd, shell=False):
    check(cmd.strip() and not re.search(r'[\x00-\x1f]', cmd), "invalid")
    if wm == "niri":
        if shell or needs_shell(cmd):
            return "spawn-sh " + quote(cmd)
        try: args = shlex.split(cmd)
        except ValueError: raise ValueError("invalid")
        check(args and args[0], "invalid")
        return "spawn " + " ".join(map(quote, args))
    if wm == "sway":
        check(not re.search(r'[;,]', cmd), "swaySeparator")
        check(not cmd.endswith("\\"), "invalid")
        return "exec " + cmd
    if wm == "mango": return "spawn," + cmd
    if wm == "umbriel": return quote("spawn " + cmd)
    return "hl.dsp.exec_cmd(" + quote(cmd) + ")"

def new_line(wm, item):
    k, a = render_key(wm, item["keys"]), command_text(wm, item["cmd"])
    return {"niri": f"    {k} {{ {a}; }}", "sway": f"bindsym {k} {a}",
            "mango": f"bind={k},{a}", "hyprland": f"hl.bind({k}, {a})",
            "umbriel": f'"{k}" = {{ action = {a}, repeat = false }}'}[wm]

class Config:
    def __init__(self, wm, text, modifiers=None):
        self.wm, self.text = wm, text
        self.modifiers = modifiers or {}
        self.version = hashlib.sha256(text.encode()).hexdigest()
        self.nl = "\r\n" if "\r\n" in text else "\n"
        self.lines = text.splitlines(keepends=True)
        self.prefix = {"niri":"//", "hyprland":"--"}.get(wm,"#") + " " + MARK
        self.items, self.spans = [], []
        self.reserved = []
        self.end = len(self.lines)
        if wm == "umbriel":
            check(isinstance(tomllib.loads(text).get("keybinds"),dict))
        if wm == "niri":
            structure = kdl_structure(text)
            depth = 0
        active = wm not in ("niri","umbriel")
        for i, raw in enumerate(self.lines):
            line = raw.rstrip("\r\n")
            s = line.strip()
            if wm == "niri":
                node = structure[i].strip()
                parent_depth = depth
                depth += node.count("{") - node.count("}")
                check(depth >= 0)
                if parent_depth == 0 and re.fullmatch(r'binds\s*\{', node):
                    check(self.end == len(self.lines))
                    active = True
                    continue
                if active and depth == 0:
                    check(node == "}")
                    active = False
                    self.end = i
                    self.close_offset = structure[i].index("}")
                    continue
                if active and parent_depth == 1 and depth > 1:
                    self.reserve_niri_key(line)
                if not active or parent_depth != 1 or depth != 1 or "{" not in node:
                    continue
            if not s or s.startswith(("#","//","--")): continue
            if wm == "umbriel" and s.startswith("["):
                if active: self.end = i
                active = s == "[keybinds]"
                continue
            if not active: continue
            if wm == "hyprland" and (not s.startswith("hl.bind(") or "mouse:" in s):
                continue
            try:
                if wm == "hyprland" and (match := re.match(
                    r'\s*hl\.bind\(((?:mainMod\s*\.\.\s*)?'+Q+r')\s*\.\.\s*key,', line
                )):
                    kind = "workspace_move" if " move" in s else "workspace_goto"
                    label = "moveToWorkspace" if kind == "workspace_move" else "switchWorkspace"
                    keys = re.sub(r'^mainMod\s*\.\.\s*', "mainMod", match[1]).replace('"', '').rstrip(" +")
                    item = dict(group=3, keys=keys, name=kind, type=kind, label=label)
                else:
                    item, _ = parse_line(wm, line)
            except ValueError:
                # Leave unsupported bindings and directives in the file verbatim.
                if wm == "niri":
                    self.reserve_niri_key(line)
                continue
            start = i
            if i and self.lines[i-1].strip().startswith(self.prefix):
                meta = json.loads(self.lines[i-1].strip()[len(self.prefix):])
                if meta["name"] != item["name"]:
                    item.pop("label", None)
                item.update(name=meta["name"],group=meta["group"])
                start -= 1
            if wm=="mango" and s.startswith("bindc=") and self.items and self.items[-1]["keys"]==item["keys"] and self.spans[-1][1]+1==i:
                self.spans[-1].append(i)
                continue
            self.items.append(item)
            self.spans.append([start,i])
        if wm=="niri": check(depth == 0 and not active and self.end<len(self.lines))
        if wm=="umbriel": check("[keybinds]" in text)

    def reserve_niri_key(self, line):
        header = re.match(r'\s*("[a-zA-Z0-9_+ \t]+"|[a-zA-Z0-9_+]+)(?=\s|\{)', line)
        if header:
            try:
                key = combo(header[1].strip('"'), self.wm)
            except ValueError:
                return
            self.reserved.append(key)

    def change(self, idx, item):
        wm = self.wm
        lines = self.lines.copy()
        old = None
        if idx == -2:
            start = stop = self.end
            check(item and item["type"]=="exec")
        else:
            check(0 <= idx < len(self.items))
            old = self.items[idx]
            start, first, *extra = self.spans[idx]
            stop = (extra or [first])[-1]+1
        new = []
        if item:
            check(item["name"].strip() and item["group"] in range(8), "invalid")
            workspace = item["type"].startswith("workspace_")
            key = combo(item["keys"]+(" + 1" if workspace else ""), wm)
            def physical(keys):
                *mods, symbol = (part.strip() for part in keys.split("+"))
                return frozenset(self.modifiers.get(mod, self.modifiers.get(mod.upper(), mod)) for mod in mods), symbol.upper()
            wanted = {physical(key[:-1] + str(n)) for n in range(10)} if workspace else {physical(key)}
            check(wanted.isdisjoint(map(physical, self.reserved)), "conflict")
            for j,b in enumerate(self.items):
                if j == idx: continue
                occupied = [b["keys"]]
                if b["type"].startswith("workspace_"): occupied = [b["keys"]+" + "+str(n) for n in range(10)]
                check(wanted.isdisjoint(map(physical, occupied)), "conflict")
            if not old or start != first or any(old[k]!=item[k] for k in ("name","group")):
                new.append(self.prefix + quote(dict(name=item["name"],group=item["group"])) + self.nl)
            if not old: new.append(new_line(wm,item)+self.nl)
            else:
                check(item["type"]==old["type"])
                for pos in range(first,stop):
                    line = lines[pos].rstrip("\r\n")
                    if workspace:
                        if old["keys"] != item["keys"]:
                            prefix = hypr_key(key.split(" + ")[:-1] + [""])
                            line = re.sub(r'(?<=hl.bind\().+?(?=\s*\.\.\s*key,)', lambda _: prefix, line, count=1)
                    else:
                        _, m = parse_line(wm,line)
                        if old.get("cmd") != item.get("cmd") and old["type"]=="exec":
                            shell = wm == "niri" and m[2].split(None, 1)[0] == "spawn-sh"
                            action = command_text(wm, item["cmd"], shell=shell)
                            line = line[:m.start(2)]+action+line[m.end(2):]
                        if old["keys"]!=item["keys"]:
                            line = line[:m.start(1)]+render_key(wm,key)+line[m.end(1):]
                    new.append(line + lines[pos][len(lines[pos].rstrip("\r\n")):])
        if idx == -2 and wm == "niri":
            closing_line = lines[start]
            before_brace = closing_line[:self.close_offset]
            if before_brace.strip():
                new = [before_brace + self.nl, *new, closing_line[self.close_offset:]]
                stop += 1
        if new and start and not lines[start-1].endswith("\n"): new.insert(0,self.nl)
        lines[start:stop] = new
        result = Config(wm, "".join(lines), self.modifiers)
        check(len(result.items)==len(self.items)+(idx==-2)-(item is None))
        return result

def write(path, data, mode=None):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        temporary = Path(f.name)
        try:
            f.write(data.encode())
            f.flush()
            if mode is not None:
                os.fchmod(f.fileno(), mode)
            os.fsync(f.fileno())
            os.replace(temporary, path)
        finally:
            temporary.unlink(missing_ok=True)

def read_optional(path):
    try:
        return path.read_text()
    except (OSError, UnicodeError):
        return ""

def sway_modifiers(root, path, text):
    config = root / "sway/config"
    if os.getenv("SWAYSOCK"):
        try:
            running = json.loads(subprocess.check_output(
                ["swaymsg", "-rt", "get_version"], stderr=subprocess.DEVNULL, timeout=0.6
            ))
            location = running.get("loaded_config_file_name") if isinstance(running, dict) else None
            if isinstance(location, str) and Path(location).is_absolute():
                config = Path(location)
        except (OSError, ValueError, subprocess.SubprocessError):
            pass

    visited = set()
    current = {}
    values = {}

    def visit(file):
        if not file.is_file():
            return
        file = file.resolve()
        if file in visited:
            return
        visited.add(file)
        source = text if file == path else read_optional(file)
        for line in source.splitlines():
            line = line.strip()
            if not re.match(r'^(?:include|set)\s', line):
                continue
            try:
                cmd, *args = shlex.split(line, comments=True)
            except ValueError:
                continue
            if cmd == "set" and len(args) >= 2 and SWAY_VAR.fullmatch(args[0]):
                name, *parts = args
                value = " ".join(parts)
                value = current.get(value, value)
                current[name] = value
                values.setdefault(name, set()).add(ALIASES.get(value.upper(), value.upper()))
            elif cmd == "include":
                for pattern in args:
                    expanded = SWAY_VAR.sub(lambda match: current.get(match[0], match[0]), pattern)
                    expanded = os.path.expanduser(os.path.expandvars(expanded))
                    for target in sorted(glob.glob(str(file.parent / expanded))):
                        visit(Path(target))

    path = path.resolve()
    visit(config)
    visit(path)
    modifiers = MODS.keys() | {"MOD2", "MOD3", "MOD5"}
    return {name: next(iter(seen)) for name, seen in values.items()
            if len(seen) == 1 and seen <= modifiers}

def modifier_aliases(wm, root, path, text):
    """Resolve literal aliases for conflict checks while keeping their spelling on disk."""
    candidates = []
    if wm == "sway":
        return sway_modifiers(root, path, text)
    elif wm == "hyprland":
        source = read_optional(root / "hypr/config/variables.lua") + "\n" + text
        candidates = re.findall(r'^[ \t]*(?:local\s+|_G\.)?mainMod\s*=\s*["\']([\w]+)["\'][ \t]*(?:--.*)?$', source, re.M)
    elif wm == "niri":
        source = read_optional(root / "niri/config.kdl") + "\n" + read_optional(root / "niri/config/input.kdl")
        # A matching pair of explicit settings works even without a session.
        native = re.findall(r'^[ \t]*mod-key[ \t]+"(\w+)"', source, re.M)
        nested_values = re.findall(r'^[ \t]*mod-key-nested[ \t]+"(\w+)"', source, re.M)
        if native and nested_values:
            candidates = native + nested_values
        if os.getenv("NIRI_SOCKET"):
            try:
                outputs = json.loads(subprocess.check_output(
                    ["niri", "msg", "--json", "outputs"], stderr=subprocess.DEVNULL, timeout=0.6
                ))
                if isinstance(outputs, dict) and outputs:
                    nested = "winit" in outputs
                    candidates = (nested_values or ["Alt"]) if nested else (native or ["Super"])
            except (OSError, ValueError, subprocess.SubprocessError):
                pass
    elif wm == "umbriel":
        try:
            general = tomllib.loads(read_optional(root / "umbriel/config.toml")).get("general", {})
            value = general.get("mod_key") if isinstance(general, dict) else None
            if isinstance(value, str):
                candidates = ["Super" if value.casefold() == "logo" else value]
            elif isinstance(general, dict) and "mod_key" not in general:
                default = "Super"
                if os.getenv("UMBRIEL_SOCKET"):
                    try:
                        reply = json.loads(subprocess.check_output(
                            ["umbriel", "outputs", "--json"], stderr=subprocess.DEVNULL, timeout=0.6
                        ))
                        outputs = reply if isinstance(reply, list) else reply.get("ok", reply).get("outputs", [])
                        if any(re.fullmatch(r'(?:WL|X11)-\d+', out.get("name", "")) for out in outputs):
                            default = "Alt"
                    except (OSError, ValueError, AttributeError, TypeError, subprocess.SubprocessError):
                        pass
                candidates = [default]
        except ValueError:
            pass
    names = {ALIASES.get(name.upper(), name.upper()) for name in candidates}
    if len(names) == 1 and names <= MODS.keys():
        return {SYMBOLIC_MOD[wm].upper(): names.pop()}
    return {}

def main(wm, request):
    root = Path(os.getenv("XDG_CONFIG_HOME") or Path.home()/".config")
    path = root / FILES[wm]
    if wm == "sway" and not path.is_symlink() and not path.exists():
        path = root / "sway/configDir/keybinds"
    check(not path.is_symlink(), "linked")
    check(path.is_file(), "missing")
    if wm=="hyprland": check("keybinds.json" not in path.read_text(),"missing")
    if wm=="niri" and os.getenv("NIRI_CONFIG"):
        check(Path(os.environ["NIRI_CONFIG"]).resolve()==(root/"niri/config.kdl").resolve(), "format")
    text = path.read_bytes().decode()
    cfg = Config(wm, text, modifier_aliases(wm, root, path, text))
    error = ""
    if request:
        check(request["version"]==cfg.version,"changed")
        updated = cfg.change(request["index"],request["item"])
        check(path.read_bytes()==cfg.text.encode(),"changed")
        mode = stat.S_IMODE(path.stat().st_mode)
        write(path.with_name(path.name+".blueberry.bak"),cfg.text)
        write(path,updated.text,mode)
        try:
            if wm in RELOAD or wm=="niri":
                proc = subprocess.run(RELOAD.get(wm,["niri","validate"]), capture_output=True,timeout=8)
                if proc.returncode:
                    if wm=="niri" and path.read_bytes()==updated.text.encode():
                        write(path,cfg.text,mode)
                        raise ValueError("invalid")
                    error="reload"
        except (OSError,subprocess.TimeoutExpired): error="reload"
        cfg=updated
    return dict(folder=str(path.parent), binds=cfg.items, reserved=cfg.reserved, modifiers=cfg.modifiers, version=cfg.version, error=error)

if __name__=="__main__":
    try: print(json.dumps(main(sys.argv[1],json.loads(sys.argv[2])),ensure_ascii=False))
    except OSError:
        print(json.dumps({"error":"write"}))
    except Exception as e:
        msg=str(e)
        print(json.dumps({"error":msg if msg in (
            "missing", "linked", "changed", "invalid", "conflict", "reload", "swaySeparator"
        ) else "format"}))
