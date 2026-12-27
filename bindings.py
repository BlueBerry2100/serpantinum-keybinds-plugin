"""Line-preserving editor for Serpantinum's split compositor configurations."""
import ctypes
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile
import tomllib

TOGGLE = "serpantinum plugin ipc blueberry.keybinds toggleEditor"
FILES = {"niri": "niri/config/keybinds.kdl", "sway": "sway/config/keybinds",
         "mango": "mango/config/keybinds.conf", "umbriel": "umbriel/config/keybinds.toml",
         "hyprland": "hypr/config/keybinds.lua"}
RELOAD = {"sway": ["swaymsg", "reload"], "mango": ["mmsg", "dispatch", "reload_config"],
          "hyprland": ["hyprctl", "reload"]}
MODS = {"SUPER": "Super", "SHIFT": "Shift", "CTRL": "Ctrl", "ALT": "Alt"}
ALIASES = {"$MOD": "SUPER", "MOD": "SUPER", "MOD4": "SUPER", "WIN": "SUPER",
           "META": "SUPER", "CONTROL": "CTRL", "MOD1": "ALT"}
SYMS = "Return Tab BackSpace Delete Home End Left Right Down Up Insert Print Prior Next Escape Menu".split()
SYMS += "space minus equal comma period slash semicolon apostrophe backslash bracketleft bracketright grave".split()
SYMS += "XF86MonBrightnessDown XF86MonBrightnessUp XF86AudioPlay XF86AudioPause XF86AudioNext XF86AudioPrev XF86AudioMute XF86AudioMicMute XF86AudioLowerVolume XF86AudioRaiseVolume XF86PowerOff".split()
MARK = "blueberry.keybinds "
Q = r'"(?:[^"\\]|\\.)*"'

def check(ok, error="format"):
    if not ok:
        raise ValueError(error)

def quote(s):
    return json.dumps(s, ensure_ascii=False)

def combo(s):
    parts = [x.strip() for x in s.split("+")]
    mods = [ALIASES.get(x.upper(), x.upper()) for x in parts[:-1]]
    key = parts[-1]
    check(all(x in MODS for x in mods) and len(set(mods)) == len(mods)
          and re.fullmatch(r'[a-zA-Z0-9_]+', key) and key.upper() not in MODS, "invalid")
    return " + ".join([m for m in MODS if m in mods] + [key])

def render_key(wm, keys):
    parts = combo(keys).split(" + ")
    key = parts.pop()
    xkb = ctypes.CDLL("libxkbcommon.so.0")
    check(xkb.xkb_keysym_from_name(key.encode(), 1) != 0, "invalid")
    key = next((k for k in SYMS if k.lower() == key.lower()), key)
    if wm == "mango":
        return ("+".join(parts) or "NONE") + "," + key
    if wm == "hyprland":
        return quote(" + ".join(parts + [key]))
    names = dict(MODS, SUPER={"sway": "$mod", "umbriel": "Mod", "niri": "Super"}[wm])
    return "+".join([names[m] for m in parts] + [key])

def group(action):
    if "workspace" in action: return 3
    if "screenshot" in action: return 6
    if "playerctl" in action or " volume " in action or "brightness" in action: return 5
    if " lock" in action or " reload" in action: return 4
    if "serpantinum" in action: return 1
    return 0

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
        m = re.fullmatch(r'\s*hl\.bind\(((?:mainMod\s*\.\.\s*)?'+Q+r'),\s*(hl\.dsp\.[\w.]+\(.*?\))(?:,\s*\{.*\})?\)\s*', line)
        check(m)
        action = m[2]
        if re.fullmatch(r'hl\.dsp\.exec_cmd\('+Q+r'\)', action):
            command = json.loads(action[action.index("(")+1:-1])
    key = m[1]
    if wm == "mango": key = re.sub("^NONE,", "", key).replace(",", "+")
    if wm == "hyprland": key = re.sub(r'^mainMod\s*\.\.\s*', "SUPER", key).replace('"', '')
    name = command or action
    return dict(name=name, keys=combo(key), group=group(command) if command else 2,
                type="exec" if command else "dispatch", cmd=command or ""), m

def command_text(wm, cmd):
    check(cmd.strip() and not re.search(r'[\x00-\x1f]', cmd), "invalid")
    if wm == "niri":
        try: args = shlex.split(cmd)
        except ValueError: raise ValueError("invalid")
        check(args and args[0], "invalid")
        return "spawn " + " ".join(map(quote, args))
    if wm == "sway":
        check(not re.search(r'[;,]|\\$',cmd), "invalid")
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
    def __init__(self, wm, text):
        self.wm, self.text = wm, text
        self.version = hashlib.sha256(text.encode()).hexdigest()
        self.nl = "\r\n" if "\r\n" in text else "\n"
        self.lines = text.splitlines(keepends=True)
        self.prefix = {"niri":"//", "hyprland":"--"}.get(wm,"#") + " " + MARK
        self.items, self.spans = [], []
        self.end = len(self.lines)
        if wm == "umbriel":
            check(isinstance(tomllib.loads(text).get("keybinds"),dict))
        active = wm not in ("niri","umbriel")
        for i, raw in enumerate(self.lines):
            line = raw.rstrip("\r\n")
            s = line.strip()
            if not s or s.startswith(("#","//","--")): continue
            if wm == "niri" and s == "binds {":
                check(not active and self.end == len(self.lines))
                active = True
                continue
            if wm == "niri" and s == "}" and active:
                active = False
                self.end = i
                continue
            if wm == "umbriel" and s.startswith("["):
                if active: self.end = i
                active = s == "[keybinds]"
                continue
            if not active: continue
            if wm == "hyprland":
                if not s.startswith("hl.bind(") or "mouse:" in s: continue
                if ".. key," in s:
                    match = re.match(r'\s*hl.bind\((mainMod \.\. "([^"]*)") \.\. key,',line)
                    check(match)
                    kind = "workspace_move" if " move" in s else "workspace_goto"
                    item = dict(group=3, keys=("SUPER"+match[2]).rstrip(" +"), name=kind, type=kind)
                else: item, match = parse_line(wm,line)
            else: item, match = parse_line(wm,line)
            start = i
            if i and self.lines[i-1].strip().startswith(self.prefix):
                meta = json.loads(self.lines[i-1].strip()[len(self.prefix):])
                item.update(name=meta["name"],group=meta["group"])
                start -= 1
            if wm=="mango" and s.startswith("bindc=") and self.items and self.items[-1]["keys"]==item["keys"] and self.spans[-1][1]+1==i:
                self.spans[-1].append(i)
                continue
            self.items.append(item)
            self.spans.append([start,i])
        if wm=="niri": check(not active and self.end<len(self.lines))
        if wm=="umbriel": check("[keybinds]" in text)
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
            key = combo(item["keys"]+(" + 1" if workspace else ""))
            for j,b in enumerate(self.items):
                if j == idx: continue
                occupied = [b["keys"]]
                if b["type"].startswith("workspace_"): occupied = [b["keys"]+" + "+str(n) for n in range(10)]
                wanted = [key] if not workspace else [key[:-1]+str(n) for n in range(10)]
                check(not set(map(str.upper,occupied)).intersection(map(str.upper,wanted)), "conflict")
            if not old or start != first or any(old[k]!=item[k] for k in ("name","group")):
                new.append(self.prefix + quote(dict(name=item["name"],group=item["group"])) + self.nl)
            if not old: new.append(new_line(wm,item)+self.nl)
            else:
                check(item["type"]==old["type"])
                for pos in range(first,stop):
                    line = lines[pos].rstrip("\r\n")
                    if workspace:
                        line = re.sub(r'(?<=hl.bind\().+?(?= \.\. key,)',lambda _:quote(key[:-1]),line,count=1)
                        if not line.strip().startswith('hl.bind(mainMod'):
                            check(key.startswith("SUPER + "), "invalid")
                            line = line.replace(quote(key[:-1]), 'mainMod .. '+quote(key[5:-1]),1)
                    else:
                        _, m = parse_line(wm,line)
                        if old.get("cmd") != item.get("cmd") and old["type"]=="exec":
                            action = command_text(wm,item["cmd"])
                            if wm=="niri" and m[2].startswith("spawn-sh "): action="spawn-sh "+quote(item["cmd"])
                            line = line[:m.start(2)]+action+line[m.end(2):]
                        if old["keys"]!=item["keys"]:
                            line = line[:m.start(1)]+render_key(wm,key)+line[m.end(1):]
                    new.append(line + lines[pos][len(lines[pos].rstrip("\r\n")):])
        if new and start and not lines[start-1].endswith("\n"): new.insert(0,self.nl)
        lines[start:stop] = new
        result = Config(wm,"".join(lines))
        check(len(result.items)==len(self.items)+(idx==-2)-(item is None))
        return result

def write(path, data):
    with tempfile.NamedTemporaryFile(dir=path.parent,delete=False) as f:
        f.write(data.encode())
        f.flush()
        os.fsync(f.fileno())
    try: os.replace(f.name,path)
    finally: Path(f.name).unlink(missing_ok=True)

def main(wm, request):
    root = Path(os.getenv("XDG_CONFIG_HOME") or Path.home()/".config")
    path = root / FILES[wm]
    if wm=="sway" and not path.exists(): path=root/"sway/configDir/keybinds"
    check(not path.is_symlink() and path.is_file(), "missing")
    if wm=="hyprland": check("keybinds.json" not in path.read_text(),"missing")
    if wm=="niri" and os.getenv("NIRI_CONFIG"):
        check(Path(os.environ["NIRI_CONFIG"]).resolve()==(root/"niri/config.kdl").resolve(), "format")
    cfg = Config(wm,path.read_bytes().decode())
    error = ""
    if request:
        check(request["version"]==cfg.version,"changed")
        updated = cfg.change(request["index"],request["item"])
        check(path.read_bytes()==cfg.text.encode(),"changed")
        write(path.with_name(path.name+".blueberry.bak"),cfg.text)
        write(path,updated.text)
        try:
            if wm in RELOAD or wm=="niri":
                proc = subprocess.run(RELOAD.get(wm,["niri","validate"]), capture_output=True,timeout=8)
                if proc.returncode:
                    if wm=="niri" and path.read_bytes()==updated.text.encode():
                        write(path,cfg.text)
                        raise ValueError("invalid")
                    error="reload"
        except (OSError,subprocess.TimeoutExpired): error="reload"
        cfg=updated
    return dict(binds=cfg.items,version=cfg.version,error=error)

if __name__=="__main__":
    try: print(json.dumps(main(sys.argv[1],json.loads(sys.argv[2])),ensure_ascii=False))
    except OSError:
        print(json.dumps({"error":"write"}))
    except Exception as e:
        msg=str(e)
        print(json.dumps({"error":msg if msg in ("missing","changed","invalid","conflict","reload") else "format"}))
