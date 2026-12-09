import ctypes
import ctypes.util
import json
import os
import shutil
import subprocess
import sys
import time
from typing import NamedTuple

CLICK_TIMEOUT_S = 12.0
RELEASE_TIMEOUT_S = 1.0
POLL_INTERVAL_S = 0.005
SETTLE_S = 0.3
STAGE_GAP_S = 0.05
XDOTOOL_TIMEOUT_S = 2.0
MAX_TREE_DEPTH = 40
BUTTON1_MASK = 0x100
MODIFIER_MASK = 0x01 | 0x04 | 0x08 | 0x20 | 0x40 | 0x80
MACRO_STAGES = ["ctrl+c", "F", "A", "S", "T", "E", "R", "Return"]


class PointerState(NamedTuple):
    x: int
    y: int
    button1: bool
    modifiers: int


class Pointer:
    def __init__(self, lib, display):
        self._lib = lib
        self._display = display
        self._root = lib.XDefaultRootWindow(display)

    def query(self):
        root_return = ctypes.c_ulong()
        child_return = ctypes.c_ulong()
        root_x = ctypes.c_int()
        root_y = ctypes.c_int()
        win_x = ctypes.c_int()
        win_y = ctypes.c_int()
        mask = ctypes.c_uint()
        on_same_screen = self._lib.XQueryPointer(
            self._display,
            self._root,
            ctypes.byref(root_return),
            ctypes.byref(child_return),
            ctypes.byref(root_x),
            ctypes.byref(root_y),
            ctypes.byref(win_x),
            ctypes.byref(win_y),
            ctypes.byref(mask),
        )
        if not on_same_screen:
            return None
        return PointerState(
            x=root_x.value,
            y=root_y.value,
            button1=bool(mask.value & BUTTON1_MASK),
            modifiers=mask.value & MODIFIER_MASK,
        )


def emit(payload):
    print(json.dumps(payload), flush=True)


def skipped(reason):
    return {"nudge": "skipped", "reason": reason}


def open_pointer():
    library_path = ctypes.util.find_library("X11")
    if library_path is None:
        return None
    lib = ctypes.CDLL(library_path)
    lib.XOpenDisplay.argtypes = [ctypes.c_char_p]
    lib.XOpenDisplay.restype = ctypes.c_void_p
    lib.XDefaultRootWindow.argtypes = [ctypes.c_void_p]
    lib.XDefaultRootWindow.restype = ctypes.c_ulong
    lib.XQueryPointer.argtypes = [
        ctypes.c_void_p,
        ctypes.c_ulong,
        ctypes.POINTER(ctypes.c_ulong),
        ctypes.POINTER(ctypes.c_ulong),
        ctypes.POINTER(ctypes.c_int),
        ctypes.POINTER(ctypes.c_int),
        ctypes.POINTER(ctypes.c_int),
        ctypes.POINTER(ctypes.c_int),
        ctypes.POINTER(ctypes.c_uint),
    ]
    lib.XQueryPointer.restype = ctypes.c_int
    display = lib.XOpenDisplay(None)
    if not display:
        return None
    return Pointer(lib, display)


def load_atspi():
    try:
        import gi

        gi.require_version("Atspi", "2.0")
        from gi.repository import Atspi
    except (ImportError, ValueError):
        return None
    if Atspi.init() not in (0, 1):
        return None
    return Atspi


def missing_nudge_deps(atspi):
    missing = []
    if atspi is None:
        missing.append("AT-SPI (python gi with Atspi 2.0 typelib)")
    if shutil.which("xdotool") is None:
        missing.append("xdotool")
    return missing


def wait_for_left_click(pointer):
    deadline = time.monotonic() + CLICK_TIMEOUT_S
    armed = False
    while time.monotonic() < deadline:
        state = pointer.query()
        if state is not None and not state.button1:
            armed = True
        elif state is not None and armed:
            return state
        time.sleep(POLL_INTERVAL_S)
    return None


def wait_for_button_release(pointer):
    deadline = time.monotonic() + RELEASE_TIMEOUT_S
    while time.monotonic() < deadline:
        state = pointer.query()
        if state is not None and not state.button1:
            return True
        time.sleep(POLL_INTERVAL_S)
    return False


def children(accessible):
    result = []
    for index in range(accessible.get_child_count()):
        child = accessible.get_child_at_index(index)
        if child is not None:
            result.append(child)
    return result


def window_contains_point(atspi, window, x, y):
    component = window.get_component_iface()
    if component is None:
        return False
    return component.contains(x, y, atspi.CoordType.SCREEN)


def find_active_window_at(atspi, desktop, x, y):
    for app in children(desktop):
        for window in children(app):
            states = window.get_state_set()
            if not states.contains(atspi.StateType.ACTIVE):
                continue
            if window_contains_point(atspi, window, x, y):
                return window
    return None


def accessible_key(accessible):
    return (accessible.get_role(), accessible.get_name(), accessible.get_index_in_parent())


def deepest_accessible_at(atspi, window, x, y):
    current = window
    for _ in range(MAX_TREE_DEPTH):
        component = current.get_component_iface()
        if component is None:
            break
        child = component.get_accessible_at_point(x, y, atspi.CoordType.SCREEN)
        if child is None or accessible_key(child) == accessible_key(current):
            break
        current = child
    return current


def is_writable_text(atspi, role, states):
    if role == atspi.Role.TERMINAL:
        return True
    if role not in (atspi.Role.ENTRY, atspi.Role.TEXT):
        return False
    is_editable = states.contains(atspi.StateType.EDITABLE)
    is_read_only = states.contains(atspi.StateType.READ_ONLY)
    return is_editable and not is_read_only


def resolve_writable_target(atspi, desktop, x, y):
    window = find_active_window_at(atspi, desktop, x, y)
    if window is None:
        return None
    target = deepest_accessible_at(atspi, window, x, y)
    states = target.get_state_set()
    if not states.contains(atspi.StateType.FOCUSED):
        return None
    if not is_writable_text(atspi, target.get_role(), states):
        return None
    return target


def focus_still_valid(atspi, desktop, pointer, x, y):
    state = pointer.query()
    if state is None or state.modifiers != 0:
        return False
    return resolve_writable_target(atspi, desktop, x, y) is not None


def send_macro(atspi, desktop, pointer, x, y):
    for keys in MACRO_STAGES:
        if not focus_still_valid(atspi, desktop, pointer, x, y):
            return "focus moved or a modifier was held before " + keys
        try:
            result = subprocess.run(
                ["xdotool", "key", keys],
                check=False,
                timeout=XDOTOOL_TIMEOUT_S,
            )
        except subprocess.TimeoutExpired:
            return "xdotool timed out during the macro"
        if result.returncode != 0:
            return "xdotool failed during the macro"
        time.sleep(STAGE_GAP_S)
    return None


def attempt_nudge(atspi, pointer, state):
    if not wait_for_button_release(pointer):
        return skipped("mouse button stayed held after the click")
    desktop = atspi.get_desktop(0)
    time.sleep(SETTLE_S)
    if resolve_writable_target(atspi, desktop, state.x, state.y) is None:
        return skipped("click did not land on a focused writable text field or terminal")
    failure = send_macro(atspi, desktop, pointer, state.x, state.y)
    if failure is not None:
        return skipped(failure)
    return {"nudge": "sent"}


def nudge_result(atspi, pointer, state):
    from gi.repository import GLib

    try:
        return attempt_nudge(atspi, pointer, state)
    except GLib.Error as error:
        return skipped("accessibility query failed: " + error.message)


def main():
    nudge = os.environ.get("OPENSHOOT_NUDGE") == "1"
    atspi = load_atspi() if nudge else None
    if nudge:
        missing = missing_nudge_deps(atspi)
        if missing:
            emit({"error": "Nudge needs " + " and ".join(missing) + ". Install it, or use Effect only."})
            return 1

    pointer = open_pointer()
    if pointer is None:
        emit({"error": "no X11 display; run inside an X11 session with DISPLAY set"})
        return 1

    emit({"ready": True})
    state = wait_for_left_click(pointer)
    if state is None:
        return 0

    emit({"shot": True, "x": state.x, "y": state.y})
    if nudge:
        emit(nudge_result(atspi, pointer, state))
    return 0


if __name__ == "__main__":
    sys.exit(main())
