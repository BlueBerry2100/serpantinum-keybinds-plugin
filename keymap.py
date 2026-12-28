"""Resolve the unshifted keysym from the session's XKB layout."""
import ctypes
import json
import os
import subprocess
import sys


class RuleNames(ctypes.Structure):
    _fields_ = [(name, ctypes.c_char_p) for name in ("rules", "model", "layout", "variant", "options")]


def key_name(code, character, rules):
    xkb = ctypes.CDLL("libxkbcommon.so.0")
    pointer = ctypes.c_void_p
    number = ctypes.c_uint32
    symbols = ctypes.POINTER(number)
    signatures = {
        "xkb_context_new": (pointer, [ctypes.c_int]),
        "xkb_context_unref": (None, [pointer]),
        "xkb_keymap_new_from_names": (pointer, [pointer, ctypes.POINTER(RuleNames), ctypes.c_int]),
        "xkb_keymap_unref": (None, [pointer]),
        "xkb_keymap_num_layouts_for_key": (number, [pointer, number]),
        "xkb_keymap_num_levels_for_key": (number, [pointer, number, number]),
        "xkb_keymap_key_get_syms_by_level": (ctypes.c_int, [pointer, number, number, number, ctypes.POINTER(symbols)]),
        "xkb_keysym_to_utf32": (number, [number]),
        "xkb_keysym_get_name": (ctypes.c_int, [number, ctypes.c_char_p, ctypes.c_size_t]),
    }
    for name, (result, args) in signatures.items():
        function = getattr(xkb, name)
        function.restype, function.argtypes = result, args

    names = RuleNames(*(str(rules[name]).encode() if rules.get(name) else None for name, _ in RuleNames._fields_))
    context = xkb.xkb_context_new(0)
    if not context:
        return ""
    keymap = None
    try:
        keymap = xkb.xkb_keymap_new_from_names(context, ctypes.byref(names), 0)
        if not keymap:
            return ""
        bases = set()
        for layout in range(xkb.xkb_keymap_num_layouts_for_key(keymap, code)):
            matched = False
            base = 0
            for level in range(xkb.xkb_keymap_num_levels_for_key(keymap, code, layout)):
                syms = symbols()
                count = xkb.xkb_keymap_key_get_syms_by_level(keymap, code, layout, level, ctypes.byref(syms))
                if level == 0 and count == 1:
                    base = syms[0]
                matched |= any(chr(xkb.xkb_keysym_to_utf32(syms[i])).casefold() == character.casefold()
                               for i in range(count))
            if matched and base:
                bases.add(base)
        if len(bases) != 1:
            return ""
        name = ctypes.create_string_buffer(64)
        return name.value.decode() if xkb.xkb_keysym_get_name(bases.pop(), name, len(name)) > 0 else ""
    finally:
        if keymap:
            xkb.xkb_keymap_unref(keymap)
        xkb.xkb_context_unref(context)


if __name__ == "__main__":
    try:
        core = os.getenv("SERPANTINUM_CORE") or "serpantinum-core"
        result = subprocess.check_output([core, "keymap"], stderr=subprocess.DEVNULL, timeout=1.5)
        rules = json.loads(result)
        print(key_name(int(sys.argv[1]), sys.argv[2], rules) if rules.get("layout") else "")
    except (OSError, ValueError, subprocess.SubprocessError):
        print("")
