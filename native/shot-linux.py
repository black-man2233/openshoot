import ctypes as C
import json
import os
import queue
import random
import re
import select
import shutil
import struct
import subprocess
import sys
import threading
import time

BUTTON_PRESS = 4
BUTTON_RELEASE = 5
MOTION_NOTIFY = 6
RECORD_FROM_SERVER = 0
RECORD_START = 4
BUTTON1_MASK = 0x100
INPUT_MASK = 0x1FFF
MAX_TREE_DEPTH = 40
OUTPUT_LOCK = threading.Lock()


class ScreenIterator(C.Structure):
    _fields_ = [("data", C.POINTER(C.c_uint32)), ("rem", C.c_int), ("index", C.c_int)]


def bind(lib, name, result, *args):
    function = getattr(lib, name)
    function.restype = result
    function.argtypes = args
    return function


class X11:
    def __init__(self):
        xcb = C.CDLL("libxcb.so.1")
        record = C.CDLL("libxcb-record.so.0")
        libc = C.CDLL(None)
        ptr = C.c_void_p
        u32 = C.c_uint32
        connect = bind(xcb, "xcb_connect", ptr, C.c_char_p, C.POINTER(C.c_int))
        get_setup = bind(xcb, "xcb_get_setup", ptr, ptr)
        roots = bind(xcb, "xcb_setup_roots_iterator", ScreenIterator, ptr)
        next_root = bind(xcb, "xcb_screen_next", None, C.POINTER(ScreenIterator))
        self.disconnect = bind(xcb, "xcb_disconnect", None, ptr)
        self.connection_error = bind(xcb, "xcb_connection_has_error", C.c_int, ptr)
        self.poll_reply = bind(xcb, "xcb_poll_for_reply", C.c_int, ptr, u32, C.POINTER(ptr), ptr)
        self.wait_reply = bind(xcb, "xcb_wait_for_reply", ptr, ptr, u32, ptr)
        self.query_pointer = bind(xcb, "xcb_query_pointer", u32, ptr, u32)
        self.keyboard_focus = bind(xcb, "xcb_get_input_focus", u32, ptr)
        self.query_tree = bind(xcb, "xcb_query_tree", u32, ptr, u32)
        self.free = bind(libc, "free", None, ptr)
        screen = C.c_int()
        self.query = connect(None, C.byref(screen))
        self.stream = connect(None, None)
        try:
            if self.connection_error(self.query) or self.connection_error(self.stream):
                raise OSError("no X11 display; run inside an X11 session with DISPLAY set")
            root_iter = roots(get_setup(self.query))
            for _ in range(screen.value):
                next_root(C.byref(root_iter))
            self.root = root_iter.data[0]
            self.fd = bind(xcb, "xcb_get_file_descriptor", C.c_int, ptr)(self.stream)
            generate_id = bind(xcb, "xcb_generate_id", u32, ptr)
            check = bind(xcb, "xcb_request_check", ptr, ptr, u32)
            create = bind(record, "xcb_record_create_context_checked", u32, ptr, u32, C.c_uint8,
                          u32, u32, C.POINTER(u32), C.c_char_p)
            enable = bind(record, "xcb_record_enable_context", u32, ptr, u32)
            flush = bind(xcb, "xcb_flush", C.c_int, ptr)
            context = generate_id(self.stream)
            all_clients = u32(3)
            device_events = struct.pack("=18xBB4x", BUTTON_PRESS, MOTION_NOTIFY)
            cookie = create(self.stream, context, 0, 1, 1, C.byref(all_clients), device_events)
            error = check(self.stream, cookie)
            if error:
                self.free(error)
                raise OSError("X11 RECORD extension is not available")
            self.record_cookie = enable(self.stream, context)
            if flush(self.stream) <= 0:
                raise OSError("could not start X11 RECORD stream")
        except OSError:
            self.disconnect(self.query)
            self.disconnect(self.stream)
            raise

    def reply(self, cookie):
        reply = self.wait_reply(self.query, cookie, None)
        if not reply:
            return None
        try:
            return C.string_at(reply, 32)
        finally:
            self.free(reply)

    def pointer(self):
        data = self.reply(self.query_pointer(self.query, self.root))
        if data is None:
            return None
        child, x, y, mask = struct.unpack_from("=Ihh4xH", data, 12)
        return (x, y), child if data[1] else 0, mask

    def focus(self):
        data = self.reply(self.keyboard_focus(self.query))
        if data is None:
            return None
        return struct.unpack_from("=I", data, 8)[0]

    def focus_at(self, point):
        state = self.pointer()
        if state is None:
            return None
        position, child, mask = state
        if position != point or not child or mask & INPUT_MASK:
            return None
        focus = self.focus()
        if focus is None or focus <= 1:
            return None
        window = focus
        for _ in range(MAX_TREE_DEPTH):
            if window == child:
                return focus, child
            data = self.reply(self.query_tree(self.query, window))
            if data is None:
                return None
            window = struct.unpack_from("=I", data, 12)[0]
            if not window or window == self.root:
                return None
        return None

    def records(self, parent_alive):
        reply = C.c_void_p()
        while parent_alive():
            if self.poll_reply(self.stream, self.record_cookie, C.byref(reply), None):
                if not reply:
                    raise OSError("X11 RECORD stream ended")
                try:
                    header = C.string_at(reply, 32)
                    category = header[1]
                    size = struct.unpack_from("=I", header, 4)[0] * 4
                    payload = C.string_at(reply.value + 32, size)
                finally:
                    self.free(reply)
                yield category, payload
            elif self.connection_error(self.stream):
                raise OSError("X11 RECORD connection closed")
            else:
                select.select([self.fd], [], [], 0.1)


def emit(payload):
    with OUTPUT_LOCK:
        print(json.dumps(payload), flush=True)


def skipped(reason):
    emit({"nudge": "skipped", "reason": reason})


def read_lines(raw):
    if len(raw) > 4096:
        return ()
    try:
        lines = json.loads(raw)
    except (ValueError, RecursionError):
        return ()
    if not isinstance(lines, list) or not 1 <= len(lines) <= 32:
        return ()
    for line in lines:
        if not isinstance(line, str) or not 1 <= len(line) <= 64:
            return ()
        if re.fullmatch(r"[a-z]+(?: [a-z]+)*", line) is None:
            return ()
    return tuple(dict.fromkeys(lines))


def children(accessible):
    for index in range(accessible.get_child_count()):
        child = accessible.get_child_at_index(index)
        if child is not None:
            yield child


def resolve_target(atspi, desktop, point, valid):
    x, y = point
    active_window = None
    for app in children(desktop):
        for window in children(app):
            if not valid():
                return None
            states = window.get_state_set()
            if states is None or not states.contains(atspi.StateType.ACTIVE):
                continue
            component = window.get_component_iface()
            if component is not None and component.contains(x, y, atspi.CoordType.SCREEN):
                if active_window is not None:
                    return None
                active_window = window
    if active_window is None:
        return None

    target = active_window
    for _ in range(MAX_TREE_DEPTH):
        if not valid():
            return None
        role = target.get_role()
        if role == atspi.Role.PASSWORD_TEXT:
            return None
        component = target.get_component_iface()
        if component is None or not component.contains(x, y, atspi.CoordType.SCREEN):
            return None
        hit = component.get_accessible_at_point(x, y, atspi.CoordType.SCREEN)
        if hit is None or hit is target:
            break
        target = hit
    else:
        return None

    ancestor = target
    for _ in range(MAX_TREE_DEPTH):
        if ancestor is active_window:
            break
        if not valid():
            return None
        ancestor = ancestor.get_parent()
        if ancestor is None or ancestor.get_role() == atspi.Role.PASSWORD_TEXT:
            return None
    else:
        return None

    states = target.get_state_set()
    required = (atspi.StateType.FOCUSED, atspi.StateType.SENSITIVE, atspi.StateType.SHOWING)
    if states is None or not all(states.contains(state) for state in required):
        return None
    if states.contains(atspi.StateType.READ_ONLY) or states.contains(atspi.StateType.DEFUNCT):
        return None
    if role == atspi.Role.TERMINAL:
        return target
    if role in (atspi.Role.ENTRY, atspi.Role.TEXT) and states.contains(atspi.StateType.EDITABLE):
        return target
    return None


def attempt_nudge(atspi, x11, point, line, xdotool, valid, remember_line):
    desktop = atspi.get_desktop(0)
    focus = x11.focus_at(point)
    if desktop is None or focus is None or not valid():
        return "Target or modifiers could not be verified."
    target = resolve_target(atspi, desktop, point, valid)
    if target is None or x11.focus_at(point) != focus or not valid():
        return "Click did not resolve to a focused writable field or terminal."
    remember_line(line)
    subprocess.run([xdotool, "type", "--delay", "0", "--", line],
                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, check=True, timeout=0.5)

    if not valid() or resolve_target(atspi, desktop, point, valid) is not target:
        return "Target changed; Enter was not sent."
    if x11.focus_at(point) != focus or not valid():
        return "Focus or modifiers changed; Enter was not sent."
    subprocess.run([xdotool, "key", "Return"],
                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, check=True, timeout=0.5)
    return None


def nudge_worker(x11, jobs, busy, parent_alive, lines, xdotool):
    try:
        import gi

        gi.require_version("Atspi", "2.0")
        from gi.repository import Atspi, GLib
    except (ImportError, ValueError):
        Atspi = None
    if Atspi is not None:
        os.environ["ATSPI_NO_CACHE"] = "1"
        Atspi.set_timeout(150, 150)
        if Atspi.init() not in (0, 1):
            Atspi = None

    last_line = None

    def remember_line(line):
        nonlocal last_line
        last_line = line

    while parent_alive():
        point, cancelled, deadline = jobs.get()
        try:
            if Atspi is None:
                skipped("AT-SPI is unavailable.")
                continue
            if cancelled.wait(0.05) or not parent_alive():
                skipped("Click was superseded.")
                continue

            def valid():
                return parent_alive() and not cancelled.is_set() and time.monotonic() < deadline

            choices = [line for line in lines if line != last_line]
            if not choices:
                skipped("No different nudge line is configured.")
                continue
            line = random.choice(choices)
            try:
                reason = attempt_nudge(Atspi, x11, point, line, xdotool, valid, remember_line)
            except GLib.Error:
                reason = "Accessibility query failed."
            except (OSError, subprocess.SubprocessError):
                reason = "xdotool could not complete the nudge."
            if reason is None:
                emit({"nudge": "sent"})
            else:
                skipped(reason)
        finally:
            busy.clear()


def listen(x11, parent_alive, nudge, lines, xdotool):
    position = None
    pending = None
    cancelled = None
    jobs = queue.Queue(maxsize=1)
    busy = threading.Event()
    ready = False
    for category, data in x11.records(parent_alive):
        if category == RECORD_START and not ready:
            initial = x11.pointer()
            if not parent_alive():
                return
            if initial is None:
                raise OSError("could not read initial X11 pointer position")
            if nudge and lines and xdotool:
                threading.Thread(target=nudge_worker, args=(x11, jobs, busy, parent_alive, lines, xdotool),
                                 daemon=True).start()
            emit({"ready": True})
            ready = True
            position = initial[0]
            emit({"move": True, "x": position[0], "y": position[1]})
            continue
        if not ready or category != RECORD_FROM_SERVER or len(data) % 32:
            raise OSError("unexpected response from X11 RECORD")
        for offset in range(0, len(data), 32):
            if not parent_alive():
                return
            kind, button = struct.unpack_from("BB", data, offset)
            if kind not in (BUTTON_PRESS, BUTTON_RELEASE, MOTION_NOTIFY):
                continue
            x, y, mask = struct.unpack_from("=hh4xH", data, offset + 20)
            if (x, y) != position:
                position = (x, y)
                emit({"move": True, "x": x, "y": y})
                if cancelled is not None:
                    cancelled.set()
                if pending is not None:
                    skipped("Pointer moved during the click.")
                    pending = None
            if kind == BUTTON_PRESS:
                if cancelled is not None:
                    cancelled.set()
                if button != 1:
                    continue
                emit({"shot": True, "x": x, "y": y})
                if not nudge:
                    continue
                if pending is not None:
                    skipped("Click was superseded.")
                    pending = None
                if not lines or not xdotool:
                    skipped("Valid OPENSHOOT_LINES and xdotool are required.")
                elif mask & INPUT_MASK:
                    skipped("A button or modifier was held at the click.")
                else:
                    pending = (x, y)
            elif kind == BUTTON_RELEASE and button == 1 and pending is not None:
                if busy.is_set() or pending != (x, y) or mask & (INPUT_MASK ^ BUTTON1_MASK):
                    skipped("Another nudge was active or the pointer moved during the click.")
                else:
                    cancelled = threading.Event()
                    busy.set()
                    jobs.put_nowait((pending, cancelled, time.monotonic() + 1.0))
                pending = None


def main():
    try:
        parent = int(os.environ.get("OPENSHOOT_PARENT_PID", os.getppid()))
    except ValueError:
        emit({"error": "invalid OPENSHOOT_PARENT_PID"})
        return 1

    def parent_alive():
        return os.getppid() == parent

    if not parent_alive():
        return 0
    nudge = os.environ.get("OPENSHOOT_NUDGE") == "1"
    lines = read_lines(os.environ.get("OPENSHOOT_LINES", "")) if nudge else ()
    xdotool = shutil.which("xdotool") if nudge and lines else None
    try:
        x11 = X11()
        listen(x11, parent_alive, nudge, lines, xdotool)
    except BrokenPipeError:
        return 0
    except OSError as error:
        emit({"error": str(error)})
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
