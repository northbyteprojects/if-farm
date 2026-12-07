"""Fake OC components that do not need the world: filesystem, eeprom, screen, gpu, keyboard, internet, modem,
redstone. Method names and return values follow OC 1.12 (what the raw component API gives, not OpenOS wrappers)."""
import math
import os

from oc import Component, OCError, arg_str, arg_int, arg_num, arg_bool, tn, s, b, TICK

GITHUB_BASE = "https://raw.githubusercontent.com/northbyteprojects/if-farm/main/"


# ---------------------------------------------------------------- filesystem

def norm(path):
    parts = []
    for p in path.replace("\\", "/").split("/"):
        if p in ("", "."): continue
        if p == "..":
            if parts: parts.pop()
            continue
        parts.append(p)
    return "/".join(parts)


class Filesystem(Component):
    """In-memory filesystem component. OC behaviours kept on purpose: a read returns at most MAX_READ bytes
    (fileSystem.maxReadBuffer, 2048), 16 open handles, rename onto an existing file fails (rename_replaces)."""
    type = "filesystem"
    MAX_READ = 2048
    MAX_HANDLES = 16

    def __init__(self, label=None, readonly=False, capacity=4 * 1024 * 1024, address=None, rename_replaces=False):
        super().__init__(address)
        self.files = {}
        self.dirs = {""}
        self.mtime = {}
        self.label = label
        self.readonly = readonly
        self.capacity = capacity
        self.rename_replaces = rename_replaces
        self.handles = {}
        self._next = 1

    # ---- python-side helpers
    def clear(self):
        self.files.clear()
        self.dirs = {""}
        self.mtime.clear()
        self.handles.clear()

    def put(self, path, data):
        path = norm(path)
        if isinstance(data, str): data = data.encode("utf-8")
        parent = path.rsplit("/", 1)[0] if "/" in path else ""
        self._mkdirs(parent)
        self.files[path] = bytearray(data)
        self.mtime[path] = self._now()

    def get(self, path):
        d = self.files.get(norm(path))
        return bytes(d) if d is not None else None

    def get_text(self, path):
        d = self.get(path)
        return d.decode("utf-8") if d is not None else None

    def has(self, path): return norm(path) in self.files or norm(path) in self.dirs

    def paths(self, prefix=""):
        prefix = norm(prefix)
        return sorted(p for p in self.files if p == prefix or p.startswith(prefix + "/") or not prefix)

    def load_tree(self, host_dir, dest=""):
        for root, _, names in os.walk(host_dir):
            for n in names:
                full = os.path.join(root, n)
                rel = os.path.relpath(full, host_dir).replace(os.sep, "/")
                with open(full, "rb") as f: self.put(dest + "/" + rel, f.read())

    def _now(self):
        return int(self.machine.sim.clock * TICK * 1000) if self.machine else 0

    def _mkdirs(self, path):
        acc = ""
        for p in [x for x in path.split("/") if x]:
            acc = acc + "/" + p if acc else p
            self.dirs.add(acc)

    def used(self): return sum(len(v) for v in self.files.values())

    def on_halt(self): self.handles.clear()
    def on_boot(self): self.handles.clear()

    # ---- component methods
    def m_getLabel(self): return b(self.label) if self.label is not None else None

    def m_setLabel(self, *a):
        if self.readonly: raise OCError("filesystem is read only")
        self.label = arg_str(a, 1, None)
        return b(self.label) if self.label is not None else None

    def m_isReadOnly(self): return self.readonly
    def m_spaceTotal(self): return self.capacity
    def m_spaceUsed(self): return self.used()

    def m_exists(self, *a):
        p = norm(arg_str(a, 1))
        return p in self.files or p in self.dirs

    def m_isDirectory(self, *a): return norm(arg_str(a, 1)) in self.dirs
    def m_size(self, *a):
        p = norm(arg_str(a, 1))
        return len(self.files[p]) if p in self.files else 0

    def m_lastModified(self, *a):
        p = norm(arg_str(a, 1))
        return self.mtime.get(p, 0)

    def m_list(self, *a):
        p = norm(arg_str(a, 1))
        if p not in self.dirs: return None
        pre = p + "/" if p else ""
        out = set()
        for f in self.files:
            if f.startswith(pre) and "/" not in f[len(pre):]: out.add(f[len(pre):])
        for d in self.dirs:
            if d and d.startswith(pre) and d != p and "/" not in d[len(pre):]: out.add(d[len(pre):] + "/")
        return [x.encode() for x in sorted(out)]

    def m_makeDirectory(self, *a):
        p = norm(arg_str(a, 1))
        if self.readonly or p in self.files or p in self.dirs: return False
        self._mkdirs(p)
        return True

    def m_remove(self, *a):
        p = norm(arg_str(a, 1))
        if self.readonly or (p not in self.files and p not in self.dirs) or p == "": return False
        if p in self.files:
            del self.files[p]
            self.mtime.pop(p, None)
            return True
        pre = p + "/"
        for f in [f for f in self.files if f.startswith(pre)]: del self.files[f]
        for d in [d for d in self.dirs if d == p or d.startswith(pre)]: self.dirs.discard(d)
        return True

    def m_rename(self, *a):
        src, dst = norm(arg_str(a, 1)), norm(arg_str(a, 2))
        if self.readonly or (src not in self.files and src not in self.dirs): return False
        if dst in self.files or dst in self.dirs:
            if not (self.rename_replaces and src in self.files and dst in self.files): return False
            del self.files[dst]
        parent = dst.rsplit("/", 1)[0] if "/" in dst else ""
        if parent not in self.dirs: return False
        if src in self.files:
            self.files[dst] = self.files.pop(src)
            self.mtime[dst] = self.mtime.pop(src, 0)
        else:
            for f in [f for f in self.files if f.startswith(src + "/")]:
                self.files[dst + f[len(src):]] = self.files.pop(f)
            for d in [d for d in self.dirs if d == src or d.startswith(src + "/")]:
                self.dirs.discard(d)
                self.dirs.add(dst + d[len(src):])
        return True

    def m_open(self, *a):
        p = norm(arg_str(a, 1))
        mode = arg_str(a, 2, "r").replace("b", "")
        if mode not in ("r", "w", "a"): raise OCError("unsupported mode")
        if len(self.handles) >= self.MAX_HANDLES: raise OCError("too many open handles")
        if mode == "r":
            if p not in self.files: return (None, b(p))
            h = {"path": p, "mode": "r", "pos": 0}
        else:
            if self.readonly: return (None, b(p))
            if p in self.dirs: return (None, b(p))
            parent = p.rsplit("/", 1)[0] if "/" in p else ""
            if parent not in self.dirs: return (None, b(p))
            if mode == "w" or p not in self.files:
                self.files[p] = bytearray()
                self.mtime[p] = self._now()
            h = {"path": p, "mode": mode, "pos": len(self.files[p]) if mode == "a" else 0}
        n = self._next
        self._next += 1
        self.handles[n] = h
        return n

    def _h(self, a):
        n = arg_int(a, 1)
        h = self.handles.get(n)
        if h is None: raise OCError("bad file descriptor")
        return h

    def m_read(self, *a):
        h = self._h(a)
        if h["mode"] != "r": raise OCError("bad file descriptor")
        n = arg_int(a, 2) if len(a) > 1 else 2 ** 31 - 1
        data = self.files.get(h["path"], bytearray())
        if h["pos"] >= len(data): return None
        n = min(max(n, 0), self.MAX_READ)
        out = bytes(data[h["pos"]:h["pos"] + n])
        h["pos"] += len(out)
        return out

    def m_write(self, *a):
        h = self._h(a)
        if h["mode"] == "r": raise OCError("bad file descriptor")
        v = a[1] if len(a) > 1 else None
        if isinstance(v, (int, float)) and not isinstance(v, bool): v = str(v)
        if not isinstance(v, bytes): raise OCError("bad argument #2 (string expected, got %s)" % tn(v))
        data = self.files[h["path"]]
        if self.used() + len(v) > self.capacity: return (None, b"not enough space")
        pos = h["pos"]
        if pos > len(data): data.extend(b"\0" * (pos - len(data)))
        data[pos:pos + len(v)] = v
        h["pos"] = pos + len(v)
        self.mtime[h["path"]] = self._now()
        return True

    def m_seek(self, *a):
        h = self._h(a)
        whence = arg_str(a, 2)
        off = arg_int(a, 3, 0)
        size = len(self.files.get(h["path"], b""))
        if whence == "set": new = off
        elif whence == "cur": new = h["pos"] + off
        elif whence == "end": new = size + off
        else: raise OCError("invalid mode")
        if new < 0: return (None, b"Negative seek offset")
        h["pos"] = new
        return new

    def m_close(self, *a):
        h = self._h(a)
        del self.handles[arg_int(a, 1)]
        return True


# ---------------------------------------------------------------- eeprom

class Eeprom(Component):
    type = "eeprom"
    DELAYS = {"set": 1, "setData": 1}

    def __init__(self, code=b"", data=b"", size=4096, data_size=256, label="EEPROM", address=None):
        super().__init__(address)
        self.code = b(code) if not isinstance(code, bytes) else code
        self.data = data
        self.size = size
        self.data_size = data_size
        self.label = label
        self.readonly = False

    def m_get(self): return self.code
    def m_getData(self): return self.data
    def m_getLabel(self): return b(self.label)
    def m_getSize(self): return self.size
    def m_getDataSize(self): return self.data_size
    def m_getChecksum(self): return ("%08x" % (sum(self.code) & 0xffffffff)).encode()

    def m_set(self, *a):
        v = a[0] if a else None
        if v is None: v = b""
        if not isinstance(v, bytes): raise OCError("bad argument #1 (string expected, got %s)" % tn(v))
        if self.readonly: return (None, b"storage is readonly")
        if len(v) > self.size: raise OCError("not enough space")
        self.code = v
        return True

    def m_setData(self, *a):
        v = a[0] if a else None
        if v is None: v = b""
        if not isinstance(v, bytes): raise OCError("bad argument #1 (string expected, got %s)" % tn(v))
        if len(v) > self.data_size: raise OCError("not enough space")
        self.data = v
        return True

    def m_setLabel(self, *a):
        self.label = arg_str(a, 1, "EEPROM")[:24]
        return b(self.label)

    def m_makeReadonly(self, *a):
        self.readonly = True
        return True


# ---------------------------------------------------------------- screen, gpu, keyboard

class Screen(Component):
    type = "screen"

    def __init__(self, width=160, height=50, address=None):
        super().__init__(address)
        self.max_w, self.max_h = width, height
        self.on = True
        self.keyboards = []
        self.resize(width, height)

    def resize(self, w, h):
        self.w, self.h = w, h
        self.chars = [[" "] * w for _ in range(h)]
        self.fg = [[0xFFFFFF] * w for _ in range(h)]
        self.bg = [[0x000000] * w for _ in range(h)]

    def lines(self):
        return ["".join(r).rstrip() for r in self.chars]

    def text(self):
        ls = self.lines()
        while ls and not ls[-1]: ls.pop()
        return "\n".join(ls)

    def contains(self, needle):
        return needle in "\n".join(self.lines())

    def m_isOn(self): return self.on
    def m_turnOn(self):
        was = not self.on
        self.on = True
        return was, self.on
    def m_turnOff(self):
        was = self.on
        self.on = False
        return was, self.on
    def m_getAspectRatio(self): return (self.w / 8.0, self.h / 8.0)
    def m_getKeyboards(self): return [b(k) for k in self.keyboards]
    def m_setPrecise(self, *a): return False
    def m_isPrecise(self): return False
    def m_setTouchModeInverted(self, *a): return False
    def m_isTouchModeInverted(self): return False


class VBuffer:
    """A video memory page: same cell layout as a Screen."""
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.chars = [[" "] * w for _ in range(h)]
        self.fg = [[0xFFFFFF] * w for _ in range(h)]
        self.bg = [[0x000000] * w for _ in range(h)]


class Gpu(Component):
    type = "gpu"
    VRAM_TIERS = 3                         # OpenComputers.cfg gpu.vramSizes for a tier 3 card: 3 x max resolution

    def __init__(self, max_w=160, max_h=50, max_depth=8, address=None, vram=True):
        super().__init__(address)
        self.max_w, self.max_h, self.max_depth = max_w, max_h, max_depth
        self.screen_addr = None
        self.fg, self.bg = 0xFFFFFF, 0x000000
        self.depth = max_depth
        self.vram = vram                   # False: a GPU without the video memory API (older OpenComputers)
        self.buffers, self.active, self.next_buf = {}, 0, 1
        self.bitblts = 0
        if not vram:
            for n in ("m_allocateBuffer", "m_freeBuffer", "m_setActiveBuffer", "m_getActiveBuffer", "m_bitblt",
                      "m_totalMemory", "m_freeMemory", "m_buffers"):
                setattr(self, n, None)

    def _screen(self):
        scr = self.machine.components.get(self.screen_addr) if self.screen_addr else None
        if scr is None: raise OCError("no screen")
        return scr

    def _scr(self):
        """Where set / fill / get / copy go: the active video memory page, else the bound screen."""
        if self.active: return self.buffers[self.active]
        return self._screen()

    # ---- video memory
    def _vram_total(self): return self.max_w * self.max_h * self.VRAM_TIERS
    def _vram_used(self): return sum(v.w * v.h for v in self.buffers.values())
    def m_totalMemory(self): return self._vram_total()
    def m_freeMemory(self): return self._vram_total() - self._vram_used()
    def m_buffers(self): return sorted(self.buffers)
    def m_getActiveBuffer(self): return self.active

    def m_allocateBuffer(self, *a):
        w = arg_int(a, 1, self.max_w)
        h = arg_int(a, 2, self.max_h)
        if w < 1 or h < 1: raise OCError("invalid page dimensions")
        if w * h > self.m_freeMemory(): return (None, b"not enough video memory")
        i = self.next_buf
        self.next_buf += 1
        self.buffers[i] = VBuffer(w, h)
        return i

    def m_freeBuffer(self, *a):
        i = arg_int(a, 1, self.active)
        if i not in self.buffers: return (None, b"no buffer at index")
        del self.buffers[i]
        if self.active == i: self.active = 0
        return True

    def m_setActiveBuffer(self, *a):
        i = arg_int(a, 1)
        if i != 0 and i not in self.buffers: return (None, b"invalid buffer index")
        old, self.active = self.active, i
        return old

    def m_bitblt(self, *a):
        dst = arg_int(a, 1, 0)
        col, row = arg_int(a, 2, 1), arg_int(a, 3, 1)
        src = arg_int(a, 6, self.active)
        sb = self.buffers.get(src) if src else self._screen()
        db = self.buffers.get(dst) if dst else self._screen()
        if sb is None or db is None: raise OCError("invalid buffer index")
        w, h = arg_int(a, 4, sb.w), arg_int(a, 5, sb.h)
        fc, fr = arg_int(a, 7, 1), arg_int(a, 8, 1)
        for y in range(h):
            for x in range(w):
                sx, sy, dx, dy = fc - 1 + x, fr - 1 + y, col - 1 + x, row - 1 + y
                if 0 <= sx < sb.w and 0 <= sy < sb.h and 0 <= dx < db.w and 0 <= dy < db.h:
                    db.chars[dy][dx], db.fg[dy][dx], db.bg[dy][dx] = sb.chars[sy][sx], sb.fg[sy][sx], sb.bg[sy][sx]
        self.bitblts += 1
        return True

    def m_bind(self, *a):
        addr = arg_str(a, 1)
        reset = arg_bool(a, 2, True)
        scr = self.machine.components.get(addr)
        if scr is None or scr.type != "screen": return (None, b"invalid address")
        self.screen_addr = addr
        if reset:
            scr.resize(min(self.max_w, scr.max_w), min(self.max_h, scr.max_h))
            self.fg, self.bg = 0xFFFFFF, 0x000000
        return True

    def m_getScreen(self): return b(self.screen_addr) if self.screen_addr else None
    def m_maxDepth(self): return self.max_depth
    def m_getDepth(self): return self.depth
    def m_setDepth(self, *a):
        old = self.depth
        self.depth = arg_int(a, 1)
        return old
    def m_getResolution(self):
        sc = self._screen()
        return (sc.w, sc.h)
    m_getViewport = m_getResolution

    def m_maxResolution(self):
        sc = self._screen()
        return (min(self.max_w, sc.max_w), min(self.max_h, sc.max_h))

    def m_setResolution(self, *a):
        sc = self._screen()
        w, h = arg_int(a, 1), arg_int(a, 2)
        if w < 1 or h < 1 or w > min(self.max_w, sc.max_w) or h > min(self.max_h, sc.max_h):
            raise OCError("unsupported resolution")
        if (w, h) == (sc.w, sc.h): return False
        sc.resize(w, h)
        return True
    m_setViewport = m_setResolution

    def m_setForeground(self, *a):
        old = self.fg
        self.fg = arg_int(a, 1)
        return (old, None)

    def m_setBackground(self, *a):
        old = self.bg
        self.bg = arg_int(a, 1)
        return (old, None)

    def m_getForeground(self): return (self.fg, False)
    def m_getBackground(self): return (self.bg, False)

    def m_set(self, *a):
        sc = self._scr()
        x, y = arg_int(a, 1), arg_int(a, 2)
        txt = arg_str(a, 3)
        vertical = arg_bool(a, 4, False)
        for i, ch in enumerate(txt):
            cx, cy = (x - 1, y - 1 + i) if vertical else (x - 1 + i, y - 1)
            if 0 <= cx < sc.w and 0 <= cy < sc.h:
                sc.chars[cy][cx] = ch
                sc.fg[cy][cx] = self.fg
                sc.bg[cy][cx] = self.bg
        return True

    def m_get(self, *a):
        sc = self._scr()
        x, y = arg_int(a, 1) - 1, arg_int(a, 2) - 1
        if not (0 <= x < sc.w and 0 <= y < sc.h): raise OCError("index out of bounds")
        return (sc.chars[y][x].encode(), sc.fg[y][x], sc.bg[y][x], None, None)

    def m_fill(self, *a):
        sc = self._scr()
        x, y, w, h = [arg_int(a, i) for i in (1, 2, 3, 4)]
        ch = arg_str(a, 5)
        if len(ch) != 1: raise OCError("invalid fill value")
        for cy in range(max(0, y - 1), min(sc.h, y - 1 + h)):
            for cx in range(max(0, x - 1), min(sc.w, x - 1 + w)):
                sc.chars[cy][cx] = ch
                sc.fg[cy][cx] = self.fg
                sc.bg[cy][cx] = self.bg
        return True

    def m_copy(self, *a):
        sc = self._scr()
        x, y, w, h, tx, ty = [arg_int(a, i) for i in range(1, 7)]
        cells = []
        for cy in range(y - 1, y - 1 + h):
            for cx in range(x - 1, x - 1 + w):
                if 0 <= cx < sc.w and 0 <= cy < sc.h:
                    cells.append((cx, cy, sc.chars[cy][cx], sc.fg[cy][cx], sc.bg[cy][cx]))
        for cx, cy, ch, f, g in cells:
            nx, ny = cx + tx, cy + ty
            if 0 <= nx < sc.w and 0 <= ny < sc.h:
                sc.chars[ny][nx], sc.fg[ny][nx], sc.bg[ny][nx] = ch, f, g
        return True


class Keyboard(Component):
    type = "keyboard"


# ---------------------------------------------------------------- internet

class Internet(Component):
    """request(url) serves files of the repo working tree for urls under GITHUB_BASE, 404 otherwise.
    `overrides` (url -> bytes) wins; `offline = True` makes request refuse. Connecting takes LATENCY ticks and
    read returns CHUNK bytes at a time (b"" while nothing has arrived yet, nil at the end)."""
    type = "internet"
    LATENCY = 2
    CHUNK = 2048

    def __init__(self, base=GITHUB_BASE, address=None):
        super().__init__(address)
        self.base = base
        self.overrides = {}
        self.offline = False
        self.requests = []

    def m_isTcpEnabled(self): return False
    def m_isHttpEnabled(self): return True
    def m_connect(self, *a): return (None, b"tcp connections are not simulated")

    def _fetch(self, url):
        if url in self.overrides:
            v = self.overrides[url]
            return 200, (v if isinstance(v, bytes) else v.encode("utf-8"))
        if url.startswith(self.base):
            rel = url[len(self.base):].split("?")[0]
            parts = [p for p in rel.split("/") if p not in ("", ".")]
            if ".." not in parts and parts:
                root = os.path.realpath(self.machine.sim.repo_root)
                full = os.path.realpath(os.path.join(root, *parts))
                if full.startswith(root + os.sep) and os.path.isfile(full):
                    with open(full, "rb") as f: data = f.read()
                    # GitHub serves the repository's LF form; manifest sizes are counted on that
                    if b"\0" not in data: data = data.replace(b"\r\n", b"\n")
                    return 200, data
        return 404, b"404: Not Found"

    def m_request(self, *a):
        url = arg_str(a, 1)
        if self.offline: return (None, b"request failed")
        if not url.startswith("http://") and not url.startswith("https://"):
            raise OCError("unsupported protocol")
        self.requests.append(url)
        code, body = self._fetch(url)
        m = self.machine
        st = {"ready": m.sim.clock + self.LATENCY, "code": code, "body": body, "pos": 0, "closed": False}

        def now(): return m.sim.clock >= st["ready"]

        def finishConnect(): return now()

        def response():
            if not now(): return None
            msg = {200: "OK", 404: "Not Found"}.get(st["code"], "")
            return (st["code"], b(msg), m.L.table_from({}))

        def read(*args):
            if st["closed"]: return (None, b"connection is closed")
            if not now(): return b""
            if st["code"] != 200: return None
            if st["pos"] >= len(st["body"]): return None
            n = self.CHUNK
            if args and isinstance(args[0], (int, float)) and 0 < args[0] < 1e9: n = min(n, int(args[0]))
            out = st["body"][st["pos"]:st["pos"] + n]
            st["pos"] += len(out)
            return out

        def close():
            st["closed"] = True

        return m.lua_obj({"finishConnect": finishConnect, "response": response, "read": read, "close": close})


# ---------------------------------------------------------------- modem

class Modem(Component):
    """Wireless network card. Every machine with this port open gets modem_message(receiver, sender, port,
    distance, ...) one tick later. Limits as OC: 8 parts per packet, maxPacketSize bytes, 16 open ports."""
    type = "modem"
    MAX_PARTS = 8
    MAX_PORTS = 16

    def __init__(self, max_packet=8192, address=None, wireless=True):
        super().__init__(address)
        self.ports = set()
        self.max_packet = max_packet
        self.wireless = wireless
        self.strength = 400.0
        self.sent = 0
        self.log = []                      # (direction, port, payload) when keep_log

    def attach(self, machine):
        super().attach(machine)
        machine.sim.modems.append(self)

    def on_halt(self): self.ports.clear()
    def on_boot(self): self.ports.clear()

    def m_isWireless(self): return self.wireless
    def m_maxPacketSize(self): return self.max_packet
    def m_getStrength(self): return self.strength
    def m_setStrength(self, *a):
        old = self.strength
        self.strength = float(arg_num(a, 1))
        return old

    def m_open(self, *a):
        p = arg_int(a, 1)
        if p < 1 or p > 65535: raise OCError("invalid port number")
        if p in self.ports: return False
        if len(self.ports) >= self.MAX_PORTS: raise OCError("too many open ports")
        self.ports.add(p)
        return True

    def m_isOpen(self, *a): return arg_int(a, 1) in self.ports

    def m_close(self, *a):
        if not a or a[0] is None:
            had = bool(self.ports)
            self.ports.clear()
            return had
        p = arg_int(a, 1)
        if p in self.ports:
            self.ports.discard(p)
            return True
        return False

    def _payload(self, a, first):
        parts = list(a[first:])
        if len(parts) > self.MAX_PARTS: raise OCError("packet has too many parts")
        size = 0
        for i, v in enumerate(parts):
            if v is None or isinstance(v, bool): size += 4
            elif isinstance(v, (int, float)): size += 8
            elif isinstance(v, bytes): size += len(v)
            else: raise OCError("bad argument #%d (nil, boolean, number or string expected, got %s)" % (first + i + 1, tn(v)))
        if size > self.max_packet: raise OCError("packet too big (max %d)" % self.max_packet)
        return tuple(parts)

    def m_send(self, *a):
        addr = arg_str(a, 1)
        port = arg_int(a, 2)
        payload = self._payload(a, 2)
        self._route(port, payload, addr)
        return True

    def m_broadcast(self, *a):
        port = arg_int(a, 1)
        payload = self._payload(a, 1)
        self._route(port, payload, None)
        return True

    def _route(self, port, payload, addr):
        self.sent += 1
        sim = self.machine.sim
        sim.packets.append((sim.clock, self.machine.name, port, payload, addr))
        if len(sim.packets) > 50000: del sim.packets[:10000]
        for mo in list(sim.modems):
            if mo is self or mo.machine is None: continue
            if addr is not None and mo.address != addr: continue
            if port not in mo.ports: continue
            if not mo.wireless and not self.wireless: continue
            sim.after(1, lambda mo=mo: mo.machine.push_signal(
                "modem_message", mo.address, self.address, port, 1.0, *payload))


# ---------------------------------------------------------------- redstone

class Redstone(Component):
    """Redstone card / I/O block. The world sets inputs with set_input / set_bundled; changes raise
    redstone_changed(address, side, old, new[, colour])."""
    type = "redstone"

    def __init__(self, address=None):
        super().__init__(address)
        self.inp = [0] * 6
        self.bund = [[0] * 16 for _ in range(6)]
        self.out = [0] * 6
        self.bout = [[0] * 16 for _ in range(6)]

    def set_input(self, side, value):
        old = self.inp[side]
        self.inp[side] = value
        if old != value and self.machine is not None:
            self.machine.push_signal("redstone_changed", self.address, side, old, value)

    def set_bundled(self, side, colour, value):
        old = self.bund[side][colour]
        self.bund[side][colour] = value
        if old != value and self.machine is not None:
            self.machine.push_signal("redstone_changed", self.address, side, old, value, colour)

    @staticmethod
    def _side(a, i=1):
        sd = arg_int(a, i)
        if sd < 0 or sd > 5: raise OCError("invalid side")
        return sd

    def m_getInput(self, *a): return self.inp[self._side(a)]

    def m_getBundledInput(self, *a):
        sd = self._side(a)
        if len(a) > 1 and a[1] is not None:
            c = arg_int(a, 2)
            if c < 0 or c > 15: raise OCError("invalid color")
            return self.bund[sd][c]
        return {c: self.bund[sd][c] for c in range(16)}

    def m_getOutput(self, *a): return self.out[self._side(a)]

    def m_setOutput(self, *a):
        sd = self._side(a)
        old = self.out[sd]
        self.out[sd] = max(0, min(15, arg_int(a, 2)))
        return old

    def m_getBundledOutput(self, *a):
        sd = self._side(a)
        if len(a) > 1 and a[1] is not None: return self.bout[sd][arg_int(a, 2)]
        return {c: self.bout[sd][c] for c in range(16)}

    def m_setBundledOutput(self, *a):
        sd = self._side(a)
        v = a[1] if len(a) > 1 else None
        if isinstance(v, (int, float)):
            self.bout[sd][arg_int(a, 2)] = arg_int(a, 3)
        elif v is not None:
            for k in range(0, 16):
                try: x = v[k]
                except Exception: x = None
                if x is not None: self.bout[sd][k] = int(x)
        return True
