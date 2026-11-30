#!/usr/bin/env python3
"""Minimal V4L2 stateful-decoder client (stdlib only, 64-bit struct layouts) -- Furifox project.

v4l2decode.py v1 (2026-11-28)

Purpose: prove whether the MediaTek mtk-vcodec-dec on /dev/video1 really decodes for an unprivileged
user, using the sequence the downstream (4.19) driver expects -- which stock FFmpeg/GStreamer do not
follow (no SOURCE_CHANGE events; capture buffers are sized from the parsed header, not from S_FMT;
the default capture format is the MediaTek-private M21S):

  1. S_FMT OUTPUT <codec> with a coded-buffer sizeimage, REQBUFS(MMAP), mmap, QBUF the first access
     units, STREAMON OUTPUT.
  2. Poll G_FMT CAPTURE until the driver reports the parsed picture size (no event support).
  3. S_FMT CAPTURE to the preferred raw format (NV12 by default), REQBUFS(MMAP), mmap, QBUF all,
     STREAMON CAPTURE.
  4. Pump: DQBUF capture frames (count, first-bytes sanity), re-QBUF; DQBUF output, QBUF next AU.
  5. DECODER_CMD STOP (if supported) / idle timeout, STREAMOFF both, REQBUFS(0), close.

Input: raw Annex-B H.264/H.265 (.h264/.h265: NAL start codes; one slice per frame assumed, non-VCL
NALs are grouped with the following VCL NAL) or IVF (.ivf: VP8/VP9/AV1 frames).

Usage:
  python3 v4l2decode.py [--device /dev/video1] [--capture NV12] [--max-frames N] [--timeout 10] FILE
Decodes to memory only; nothing is displayed or written.  Always run under `timeout -s KILL`.
"""
import argparse
import ctypes
import fcntl
import mmap
import os
import select
import struct
import sys
import time

VERSION = "v4l2decode.py v1.1 (2026-11-28; events + MTK Get Video Log)"

# ---------------------------------------------------------------- ioctl plumbing
def _IOC(d, t, nr, size):
    return (d << 30) | (size << 16) | (ord(t) << 8) | nr


def _IOWR(t, nr, size):
    return _IOC(3, t, nr, size)


def _IOW(t, nr, size):
    return _IOC(1, t, nr, size)


SZ_FORMAT, SZ_REQUESTBUFFERS, SZ_BUFFER, SZ_PLANE, SZ_CONTROL, SZ_DECODER_CMD = 208, 20, 88, 64, 8, 72
VIDIOC_G_FMT = _IOWR("V", 4, SZ_FORMAT)
VIDIOC_S_FMT = _IOWR("V", 5, SZ_FORMAT)
VIDIOC_REQBUFS = _IOWR("V", 8, SZ_REQUESTBUFFERS)
VIDIOC_QUERYBUF = _IOWR("V", 9, SZ_BUFFER)
VIDIOC_QBUF = _IOWR("V", 15, SZ_BUFFER)
VIDIOC_DQBUF = _IOWR("V", 17, SZ_BUFFER)
VIDIOC_STREAMON = _IOW("V", 18, 4)
VIDIOC_STREAMOFF = _IOW("V", 19, 4)
VIDIOC_G_CTRL = _IOWR("V", 27, SZ_CONTROL)
VIDIOC_DECODER_CMD = _IOWR("V", 96, SZ_DECODER_CMD)

SZ_EVENT_SUBSCRIPTION, SZ_EVENT, SZ_EXT_CONTROLS, SZ_EXT_CONTROL = 32, 136, 32, 20
VIDIOC_G_EXT_CTRLS = _IOWR("V", 71, SZ_EXT_CONTROLS)
VIDIOC_DQEVENT = _IOC(2, "V", 89, SZ_EVENT)
VIDIOC_SUBSCRIBE_EVENT = _IOW("V", 90, SZ_EVENT_SUBSCRIPTION)   # NB: 90, not 82 (v4l2probe v2.1 bug)

OUT, CAP = 10, 9  # V4L2_BUF_TYPE_VIDEO_OUTPUT_MPLANE, _CAPTURE_MPLANE
V4L2_MEMORY_MMAP = 1
V4L2_BUF_FLAG_LAST = 0x00100000
V4L2_BUF_FLAG_ERROR = 0x00000040
V4L2_CID_MIN_BUFFERS_FOR_CAPTURE = 0x00980927
V4L2_CID_MPEG_MTK_GET_LOG = 0x0099203f          # 'Get Video Log' STRING(1024), READ_ONLY|VOLATILE
V4L2_CID_MPEG_MTK_LOG = 0x0099202e              # 'Video Log' STRING(255), WRITE_ONLY -> mtk_vcodec_set_log()
V4L2_CID_MPEG_MTK_DECODE_MODE = 0x00992002
V4L2_CID_MPEG_MTK_FRAME_SIZE = 0x00992003       # set twice: width, then height (kernel s_ctrl fills w then h)
V4L2_CID_MPEG_MTK_FIXED_MAX_FRAME_BUFFER = 0x00992004
V4L2_CID_MPEG_MTK_SET_WAIT_KEY_FRAME = 0x00992009
V4L2_CID_MPEG_MTK_QUEUED_FRAMEBUF_COUNT = 0x00992012
VIDIOC_S_CTRL = _IOWR("V", 28, SZ_CONTROL)
VIDIOC_S_EXT_CTRLS = _IOWR("V", 72, SZ_EXT_CONTROLS)


def s_ctrl(fd, cid, value):
    b = bytearray(SZ_CONTROL)
    struct.pack_into("<Ii", b, 0, cid, value)
    try:
        fcntl.ioctl(fd, VIDIOC_S_CTRL, b)
        return "ok"
    except OSError as e:
        return os.strerror(e.errno)


def s_ext_ctrl_string(fd, cid, text):
    data = text.encode() + b"\0"
    buf = ctypes.create_string_buffer(data, len(data))
    ctl = ctypes.create_string_buffer(SZ_EXT_CONTROL)
    struct.pack_into("<III", ctl, 0, cid, len(data), 0)
    struct.pack_into("<Q", ctl, 12, ctypes.addressof(buf))
    ctls = ctypes.create_string_buffer(SZ_EXT_CONTROLS)
    struct.pack_into("<IIIi", ctls, 0, cid & 0x0FFF0000, 1, 0, -1)
    struct.pack_into("<Q", ctls, 24, ctypes.addressof(ctl))
    try:
        fcntl.ioctl(fd, VIDIOC_S_EXT_CTRLS, ctls)
        return "ok"
    except OSError as e:
        return os.strerror(e.errno)
EVENTS = {2: "EOS", 5: "SOURCE_CHANGE", 0x08002001: "MTK_VDEC_ERROR", 0x08002002: "MTK_VDEC_NOHEADER"}


def subscribe_events(fd):
    out = []
    for typ, name in EVENTS.items():
        b = bytearray(SZ_EVENT_SUBSCRIPTION)
        struct.pack_into("<III", b, 0, typ, 0, 0)
        try:
            fcntl.ioctl(fd, VIDIOC_SUBSCRIBE_EVENT, b)
            out.append(name)
        except OSError as e:
            out.append(f"{name}={os.strerror(e.errno)}")
    return out


def dqevents(fd):
    """Drain pending events; returns list of (name, payload_hex)."""
    got = []
    while True:
        b = bytearray(SZ_EVENT)
        try:
            fcntl.ioctl(fd, VIDIOC_DQEVENT, b)
        except OSError:
            break
        typ, = struct.unpack_from("<I", b, 0)
        pending, seq = struct.unpack_from("<II", b, 72)
        got.append((EVENTS.get(typ, hex(typ)), bytes(b[8:24]).hex(), pending, seq))
        if not pending:
            break
    return got


def get_video_log(fd):
    buf = ctypes.create_string_buffer(1025)
    ctl = ctypes.create_string_buffer(SZ_EXT_CONTROL)
    struct.pack_into("<III", ctl, 0, V4L2_CID_MPEG_MTK_GET_LOG, 1025, 0)
    struct.pack_into("<Q", ctl, 12, ctypes.addressof(buf))
    ctls = ctypes.create_string_buffer(SZ_EXT_CONTROLS)
    struct.pack_into("<IIIi", ctls, 0, V4L2_CID_MPEG_MTK_GET_LOG & 0x0FFF0000, 1, 0, -1)
    struct.pack_into("<Q", ctls, 24, ctypes.addressof(ctl))
    try:
        fcntl.ioctl(fd, VIDIOC_G_EXT_CTRLS, ctls)
        return buf.value.decode(errors="replace")
    except OSError as e:
        return f"<G_EXT_CTRLS failed: {os.strerror(e.errno)}>"


def fourcc(v):
    return "".join(chr((v >> (8 * i)) & 0xFF) for i in range(4))


def fourcc_code(s):
    return ord(s[0]) | (ord(s[1]) << 8) | (ord(s[2]) << 16) | (ord(s[3]) << 24)


def make_fmt(buftype, pix=None, w=0, h=0, nplanes=1, sizeimage=0):
    buf = bytearray(SZ_FORMAT)
    struct.pack_into("<I", buf, 0, buftype)
    if pix is not None:
        struct.pack_into("<IIIII", buf, 8, w, h, pix, 1, 0)
        struct.pack_into("<I", buf, 8 + 20, sizeimage)
        struct.pack_into("<B", buf, 8 + 180, nplanes)
    return buf


def parse_fmt(buf):
    w, h, pix, field, cs = struct.unpack_from("<IIIII", buf, 8)
    nplanes = buf[8 + 180]
    planes = [struct.unpack_from("<II", buf, 8 + 20 + i * 20) for i in range(min(nplanes, 8))]
    return dict(w=w, h=h, pix=pix, colorspace=cs, nplanes=nplanes, planes=planes)


def g_fmt(fd, buftype):
    buf = make_fmt(buftype)
    fcntl.ioctl(fd, VIDIOC_G_FMT, buf)
    return parse_fmt(buf)


def s_fmt(fd, buftype, pix, w, h, nplanes=1, sizeimage=0):
    buf = make_fmt(buftype, pix, w, h, nplanes, sizeimage)
    fcntl.ioctl(fd, VIDIOC_S_FMT, buf)
    return parse_fmt(buf)


def reqbufs(fd, buftype, count, memory=1):
    buf = bytearray(SZ_REQUESTBUFFERS)
    struct.pack_into("<III", buf, 0, count, buftype, memory)
    fcntl.ioctl(fd, VIDIOC_REQBUFS, buf)
    return struct.unpack_from("<I", buf, 0)[0]


def streamon(fd, buftype):
    fcntl.ioctl(fd, VIDIOC_STREAMON, struct.pack("<i", buftype))


def streamoff(fd, buftype):
    fcntl.ioctl(fd, VIDIOC_STREAMOFF, struct.pack("<i", buftype))


V4L2_MEMORY_DMABUF = 4


class Ion:
    """Legacy ION allocator (Android 4.19 MTK kernel: ION_IOC_ALLOC/SHARE/FREE with handles).
    /dev/ion is 0666 on FuriOS. Heap ids (debugfs /sys/kernel/debug/ion/heaps): mm heap = bit 10,
    system heap = bit 0 (both accept 4 KiB test allocations from an unprivileged user, 2026-11-28)."""
    ION_IOC_ALLOC = _IOWR("I", 0, 32)   # struct ion_allocation_data {size_t len, align; u32 heap_id_mask, flags; int handle}
    ION_IOC_FREE = _IOWR("I", 1, 4)     # struct ion_handle_data {int handle}
    ION_IOC_SHARE = _IOWR("I", 4, 8)    # struct ion_fd_data {int handle; int fd}

    def __init__(self, heap_mask=1 << 10, flags=0):
        self.fd = os.open("/dev/ion", os.O_RDONLY | os.O_CLOEXEC)
        self.heap_mask, self.flags = heap_mask, flags
        self.handles = []

    def alloc(self, length):
        """Returns a dma-buf fd of at least `length` bytes (page aligned)."""
        a = bytearray(32)
        struct.pack_into("<QQIIi", a, 0, length, 0, self.heap_mask, self.flags, 0)
        fcntl.ioctl(self.fd, self.ION_IOC_ALLOC, a)
        handle = struct.unpack_from("<i", a, 24)[0]
        s = bytearray(8)
        struct.pack_into("<ii", s, 0, handle, 0)
        fcntl.ioctl(self.fd, self.ION_IOC_SHARE, s)
        self.handles.append(handle)
        return struct.unpack_from("<i", s, 4)[0]

    def close(self):
        for h in self.handles:
            try:
                fcntl.ioctl(self.fd, self.ION_IOC_FREE, struct.pack("<i", h))
            except OSError:
                pass
        os.close(self.fd)


class Buf:
    """One mplane buffer: index, per-plane (length, mmap). memory = MMAP (driver-allocated, QUERYBUF+mmap)
    or DMABUF (ION-allocated dma-buf fds passed in QBUF, mmap'd through the dma-buf fd)."""

    def __init__(self, fd, buftype, index, memory=V4L2_MEMORY_MMAP, ion=None, sizes=None):
        self.index, self.buftype, self.memory = index, buftype, memory
        self.planes_mem = ctypes.create_string_buffer(SZ_PLANE * 8)
        self.lengths, self.maps, self.dmafds = [], [], []
        if memory == V4L2_MEMORY_MMAP:
            b = ctypes.create_string_buffer(SZ_BUFFER)
            struct.pack_into("<II", b, 0, index, buftype)
            struct.pack_into("<I", b, 60, memory)
            struct.pack_into("<Q", b, 64, ctypes.addressof(self.planes_mem))
            struct.pack_into("<I", b, 72, 8)
            fcntl.ioctl(fd, VIDIOC_QUERYBUF, b)
            self.nplanes = struct.unpack_from("<I", b, 72)[0]
            for i in range(self.nplanes):
                length = struct.unpack_from("<I", self.planes_mem, i * SZ_PLANE + 4)[0]
                off = struct.unpack_from("<I", self.planes_mem, i * SZ_PLANE + 8)[0]
                self.lengths.append(length)
                self.maps.append(mmap.mmap(fd, length, flags=mmap.MAP_SHARED, prot=mmap.PROT_READ | mmap.PROT_WRITE, offset=off))
        else:
            self.nplanes = len(sizes)
            for size in sizes:
                size = (size + 4095) & ~4095
                dfd = ion.alloc(size)
                self.dmafds.append(dfd)
                self.lengths.append(size)
                self.maps.append(mmap.mmap(dfd, size, flags=mmap.MAP_SHARED, prot=mmap.PROT_READ | mmap.PROT_WRITE))

    def qbuf(self, fd, bytesused=None, ts=0):
        b = ctypes.create_string_buffer(SZ_BUFFER)
        struct.pack_into("<II", b, 0, self.index, self.buftype)
        struct.pack_into("<I", b, 16, 1)  # field NONE
        struct.pack_into("<qq", b, 24, ts // 1000000, ts % 1000000)
        struct.pack_into("<I", b, 60, self.memory)
        struct.pack_into("<Q", b, 64, ctypes.addressof(self.planes_mem))
        struct.pack_into("<I", b, 72, self.nplanes)
        if self.buftype == CAP:
            # MTK downstream (mtk_vcodec_dec.c vidioc_vdec_qbuf): v4l2_buffer.reserved carries an optional
            # "general buffer" dma-buf fd for CAPTURE; 0xFFFFFFFF means none. 0 -> dma_buf_get(0) -> EINVAL.
            struct.pack_into("<I", b, 80, 0xFFFFFFFF)
        for i in range(self.nplanes):
            struct.pack_into("<I", self.planes_mem, i * SZ_PLANE, (bytesused or [0] * self.nplanes)[i] if bytesused else 0)
            struct.pack_into("<I", self.planes_mem, i * SZ_PLANE + 4, self.lengths[i])
            if self.memory == V4L2_MEMORY_DMABUF:
                struct.pack_into("<i", self.planes_mem, i * SZ_PLANE + 8, self.dmafds[i])   # union m.fd
            struct.pack_into("<I", self.planes_mem, i * SZ_PLANE + 16, 0)
        fcntl.ioctl(fd, VIDIOC_QBUF, b)

    def close(self):
        for m in self.maps:
            m.close()
        for d in self.dmafds:
            os.close(d)


def dqbuf(fd, buftype):
    planes = ctypes.create_string_buffer(SZ_PLANE * 8)
    b = ctypes.create_string_buffer(SZ_BUFFER)
    struct.pack_into("<I", b, 4, buftype)
    struct.pack_into("<I", b, 60, V4L2_MEMORY_MMAP)
    struct.pack_into("<Q", b, 64, ctypes.addressof(planes))
    struct.pack_into("<I", b, 72, 8)
    fcntl.ioctl(fd, VIDIOC_DQBUF, b)
    index, _, _, flags = struct.unpack_from("<IIII", b, 0)
    sec, usec = struct.unpack_from("<qq", b, 24)
    nplanes = struct.unpack_from("<I", b, 72)[0]
    used = [struct.unpack_from("<I", planes, i * SZ_PLANE)[0] for i in range(min(nplanes, 8))]
    return index, flags, sec * 1000000 + usec, used


# ---------------------------------------------------------------- bitstream splitting
def split_annexb(data):
    """Return the list of NAL units (each including its 3/4-byte start code)."""
    starts = []
    i = 0
    n = len(data)
    while True:
        j = data.find(b"\x00\x00\x01", i)
        if j < 0:
            break
        s = j - 1 if j > 0 and data[j - 1] == 0 else j
        starts.append(s)
        i = j + 3
    return [data[s:(starts[k + 1] if k + 1 < len(starts) else n)] for k, s in enumerate(starts)]


def group_nals(nals, hevc):
    aus, pending = [], bytearray()
    for nal in nals:
        p = nal.find(b"\x00\x00\x01") + 3
        hdr = nal[p]
        if hevc:
            typ = (hdr >> 1) & 0x3F
            vcl = typ < 32
        else:
            typ = hdr & 0x1F
            vcl = typ in (1, 2, 3, 4, 5)
        pending += nal
        if vcl:
            aus.append(bytes(pending))
            pending = bytearray()
    if pending:
        aus.append(bytes(pending))
    return aus


def split_ivf(data):
    if data[:4] != b"DKIF":
        raise SystemExit("not an IVF file")
    hdr_len = struct.unpack_from("<H", data, 6)[0]
    codec = data[8:12].decode()
    w, h = struct.unpack_from("<HH", data, 12)
    frames, off = [], hdr_len
    while off + 12 <= len(data):
        size = struct.unpack_from("<I", data, off)[0]
        frames.append(data[off + 12:off + 12 + size])
        off += 12 + size
    return codec, w, h, frames


# ---------------------------------------------------------------- main
def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("file")
    ap.add_argument("--device", default="/dev/video1")
    ap.add_argument("--codec", help="OUTPUT fourcc override (H264, H265, VP90, VP80, MPG2, MPG4)")
    ap.add_argument("--capture", default="NV12", help="preferred CAPTURE fourcc (NV12, YV12, MM21, M21S, ...); 'driver' keeps the default")
    ap.add_argument("--capture-early", action="store_true", help="also S_FMT CAPTURE with --capture before OUTPUT STREAMON (Codec2 order)")
    ap.add_argument("--s-ctrl", action="append", default=[], metavar="ID=VAL",
                    help="generic VIDIOC_S_CTRL before OUTPUT STREAMON, e.g. 0x00992010=30 (repeatable)")
    ap.add_argument("--width", type=int, default=0, help="coded width hint for OUTPUT S_FMT")
    ap.add_argument("--height", type=int, default=0)
    ap.add_argument("--max-frames", type=int, default=0)
    ap.add_argument("--timeout", type=float, default=10.0, help="overall wall-clock cap in seconds")
    ap.add_argument("--out-bufs", type=int, default=4)
    ap.add_argument("--cap-bufs", type=int, default=0, help="0 = MIN_BUFFERS_FOR_CAPTURE control + 2")
    ap.add_argument("--dump-first", help="write the first decoded frame (raw) to this path (under /tmp only)")
    ap.add_argument("--mtk-frame-size", action="store_true",
                    help="S_CTRL 'Video frame size' twice (width, height) before streaming, like the MTK Codec2 plugin (mtk.vdec.frame.size)")
    ap.add_argument("--mtk-fixed-max", action="store_true", help="also S_CTRL 'Video fixed maximum frame size' (width, height)")
    ap.add_argument("--mtk-decode-mode", type=int, help="S_CTRL 'Video decode mode' value")
    ap.add_argument("--mtk-wait-key-frame", type=int, help="S_CTRL 'Wait key frame' value")
    ap.add_argument("--mtk-log", help="S_EXT_CTRLS 'Video Log' string (passed to kernel mtk_vcodec_set_log; see mtk_vcodec_util.c)")
    ap.add_argument("--no-stream", action="store_true", help="stop after S_FMT/controls (just read Get Video Log)")
    ap.add_argument("--memory", choices=["mmap", "dmabuf"], default="dmabuf",
                    help="V4L2 memory type for both queues. The MTK downstream driver hands buffers to the userspace VCU "
                         "daemon (vpud) as dma-buf fds (vdec_common_if.c: bs_fd/fb_fd = get_mapped_fd(dmabuf)); with MMAP "
                         "buffers planes[].dbuf is NULL -> vpud never sees the bitstream (header parse silently fails) and the "
                         "capture path would deref a NULL dbuf. Default dmabuf = ION-allocated buffers, like the MTK Codec2 plugin.")
    ap.add_argument("--ion-heap-mask", type=lambda s: int(s, 0), default=1 << 10, help="legacy ION heap_id_mask (default 0x400 = ion_mm_heap)")
    ap.add_argument("--ion-flags", type=lambda s: int(s, 0), default=0, help="ION allocation flags (1 = ION_FLAG_CACHED)")
    a = ap.parse_args()
    memory = V4L2_MEMORY_DMABUF if a.memory == "dmabuf" else V4L2_MEMORY_MMAP
    ion = Ion(a.ion_heap_mask, a.ion_flags) if memory == V4L2_MEMORY_DMABUF else None

    data = open(a.file, "rb").read()
    ext = os.path.splitext(a.file)[1].lower()
    if ext == ".ivf" or data[:4] == b"DKIF":
        ivf_codec, iw, ih, aus = split_ivf(data)
        codec = a.codec or {"VP90": "VP90", "VP80": "VP80", "AV01": "AV01"}.get(ivf_codec, ivf_codec)
        w, h = a.width or iw, a.height or ih
    else:
        hevc = ext in (".h265", ".hevc", ".265") or (a.codec == "H265")
        codec = a.codec or ("H265" if hevc else "H264")
        aus = group_nals(split_annexb(data), hevc)
        w, h = a.width or 1920, a.height or 1088
    if a.max_frames:
        aus = aus[:a.max_frames]
    print(f"# {VERSION}  file={a.file} codec={codec} access_units={len(aus)} bytes={len(data)} device={a.device} capture_pref={a.capture} memory={a.memory}"
          + (f" ion_heap_mask={a.ion_heap_mask:#x} ion_flags={a.ion_flags}" if ion else ""))

    fd = os.open(a.device, os.O_RDWR | os.O_NONBLOCK)
    t0 = time.monotonic()
    deadline = t0 + a.timeout
    out_bufs, cap_bufs = [], []
    frames = 0
    first_cap = None
    t_first_frame = t_last_frame = None
    streaming_out = streaming_cap = False
    try:
        print(f"SUBSCRIBE_EVENT: {' '.join(subscribe_events(fd))}")
        max_au = max(len(x) for x in aus)
        f = s_fmt(fd, OUT, fourcc_code(codec), w, h, 1, max(max_au + 65536, 1 << 20))
        print(f"OUTPUT  S_FMT -> {fourcc(f['pix'])} {f['w']}x{f['h']} sizeimage={f['planes'][0][0]}")
        if a.mtk_log:
            print(f"S_EXT_CTRLS Video Log {a.mtk_log!r}: {s_ext_ctrl_string(fd, V4L2_CID_MPEG_MTK_LOG, a.mtk_log)}")
        if a.mtk_frame_size:
            print(f"S_CTRL frame size {w}x{h}: {s_ctrl(fd, V4L2_CID_MPEG_MTK_FRAME_SIZE, w)} / {s_ctrl(fd, V4L2_CID_MPEG_MTK_FRAME_SIZE, h)}")
        if a.mtk_fixed_max:
            print(f"S_CTRL fixed max {w}x{h}: {s_ctrl(fd, V4L2_CID_MPEG_MTK_FIXED_MAX_FRAME_BUFFER, w)} / {s_ctrl(fd, V4L2_CID_MPEG_MTK_FIXED_MAX_FRAME_BUFFER, h)}")
        if a.mtk_decode_mode is not None:
            print(f"S_CTRL decode mode {a.mtk_decode_mode}: {s_ctrl(fd, V4L2_CID_MPEG_MTK_DECODE_MODE, a.mtk_decode_mode)}")
        if a.mtk_wait_key_frame is not None:
            print(f"S_CTRL wait key frame {a.mtk_wait_key_frame}: {s_ctrl(fd, V4L2_CID_MPEG_MTK_SET_WAIT_KEY_FRAME, a.mtk_wait_key_frame)}")
        for spec in a.s_ctrl:
            cid_s, val_s = spec.split("=", 1)
            print(f"S_CTRL {cid_s}={val_s}: {s_ctrl(fd, int(cid_s, 0), int(val_s, 0))}")
        if a.capture_early and a.capture != "driver":
            # S_FMT CAPTURE *before* the header is parsed: the kernel forwards only fb_num_planes to the VCU,
            # but this is the order Codec2 uses, so test whether it influences the VCU's layout choice (UFO or not)
            npl0 = 2 if a.capture in ("NM12", "NM21", "MM21", "MT21") else 1
            try:
                ce = s_fmt(fd, CAP, fourcc_code(a.capture), w, h, npl0)
                print(f"CAPTURE S_FMT (early) {a.capture} -> {fourcc(ce['pix'])} {ce['w']}x{ce['h']} planes={ce['nplanes']}")
            except OSError as e:
                print(f"CAPTURE S_FMT (early) {a.capture} failed: {os.strerror(e.errno)}")
        print(f"Video Log after S_FMT: {get_video_log(fd)!r}")
        if a.no_stream:
            return 0
        n = reqbufs(fd, OUT, a.out_bufs, memory)
        out_size = f["planes"][0][0] or max(max_au + 65536, 1 << 20)
        out_bufs = [Buf(fd, OUT, i, memory, ion, [out_size]) for i in range(n)]
        print(f"OUTPUT  REQBUFS({a.memory}) -> {n} buffers, plane length {out_bufs[0].lengths}"
              + (f" dma-buf fds {[b.dmafds[0] for b in out_bufs]}" if ion else ""))
        free_out = list(range(n))
        next_au = 0
        pts = 0

        def feed_one():
            nonlocal next_au, pts
            if next_au >= len(aus) or not free_out:
                return False
            b = out_bufs[free_out.pop(0)]
            au = aus[next_au]
            b.maps[0].seek(0)
            b.maps[0].write(au)
            b.qbuf(fd, [len(au)], pts)
            next_au += 1
            pts += 33333
            return True

        feed_one()
        feed_one()
        streamon(fd, OUT)
        streaming_out = True
        print(f"OUTPUT  STREAMON ok, {next_au} AU(s) queued; polling G_FMT CAPTURE for the parsed picture size ...")

        cf = None
        t_poll = time.monotonic()
        while time.monotonic() < deadline:
            cf = g_fmt(fd, CAP)
            if (cf["w"], cf["h"]) != (64, 64):
                break
            for ev in dqevents(fd):
                print(f"EVENT {ev[0]} payload={ev[1]} pending={ev[2]} seq={ev[3]} at +{time.monotonic() - t0:.3f}s")
            # keep the output queue fed while the firmware parses
            r, wr, _ = select.select([], [fd], [], 0.02)
            if wr:
                try:
                    idx, flags, _, _ = dqbuf(fd, OUT)
                    free_out.append(idx)
                    feed_one()
                except OSError:
                    pass
            time.sleep(0.005)
        print(f"CAPTURE G_FMT after {time.monotonic() - t_poll:.3f}s -> {fourcc(cf['pix'])} {cf['w']}x{cf['h']} planes={cf['nplanes']} "
              f"sizes={[p[0] for p in cf['planes']]} bpl={[p[1] for p in cf['planes']]} cs={cf['colorspace']}")
        if (cf["w"], cf["h"]) == (64, 64):
            print("!! driver never reported a parsed picture size (still 64x64); giving up")
            print(f"pending events: {dqevents(fd)}")
            print(f"Video Log: {get_video_log(fd)!r}")
            # OUTPUT buffers returned by the driver (header-parse path marks them DONE)
            try:
                while True:
                    idx, flags, _, used = dqbuf(fd, OUT)
                    print(f"OUTPUT DQBUF idx={idx} flags={flags:#x} used={used}")
            except OSError as e:
                print(f"OUTPUT DQBUF -> {os.strerror(e.errno)} (no more returned buffers)")
            return 2

        cf_native = cf
        if a.capture != "driver":
            want = fourcc_code(a.capture)
            npl = 2 if a.capture in ("NM12", "NM21", "MM21", "MT21", "M21S") else 1
            try:
                cf2 = s_fmt(fd, CAP, want, cf["w"], cf["h"], npl)
                print(f"CAPTURE S_FMT {a.capture} -> {fourcc(cf2['pix'])} {cf2['w']}x{cf2['h']} planes={cf2['nplanes']} "
                      f"sizes={[p[0] for p in cf2['planes']]} bpl={[p[1] for p in cf2['planes']]}{'' if cf2['pix'] == want else '  <-- NOT HONOURED'}")
                cf = cf2
            except OSError as e:
                print(f"CAPTURE S_FMT {a.capture} failed: {os.strerror(e.errno)}; keeping {fourcc(cf['pix'])}")
        ncap = a.cap_bufs
        if not ncap:
            ctl = bytearray(SZ_CONTROL)
            struct.pack_into("<I", ctl, 0, V4L2_CID_MIN_BUFFERS_FOR_CAPTURE)
            try:
                fcntl.ioctl(fd, VIDIOC_G_CTRL, ctl)
                ncap = struct.unpack_from("<i", ctl, 4)[0] + 2
                print(f"CAPTURE MIN_BUFFERS_FOR_CAPTURE = {ncap - 2} -> requesting {ncap}")
            except OSError as e:
                ncap = 6
                print(f"CAPTURE G_CTRL MIN_BUFFERS failed ({os.strerror(e.errno)}) -> requesting {ncap}")
        n = reqbufs(fd, CAP, ncap, memory)
        # The driver's queue_setup uses the picinfo frame-buffer size of its *native* (tiled) format, which can be
        # larger than what S_FMT reports for NV12 (1080p: M2CS 3146048 > NV12 3133440 -> QBUF EINVAL). Allocate the max.
        native_sizes = [p[0] for p in cf_native["planes"][:cf_native["nplanes"]]]
        cap_sizes = [max(p[0], native_sizes[i] if i < len(native_sizes) else 0)
                     for i, p in enumerate(cf["planes"][:cf["nplanes"]])] or [cf["w"] * cf["h"] * 3 // 2]
        cap_bufs = [Buf(fd, CAP, i, memory, ion, cap_sizes) for i in range(n)]
        print(f"CAPTURE REQBUFS({a.memory}) -> {n} buffers, planes={cap_bufs[0].nplanes} lengths={cap_bufs[0].lengths}")
        for b in cap_bufs:
            try:
                b.qbuf(fd)
            except OSError as e:
                print(f"!! CAPTURE QBUF idx={b.index} fds={b.dmafds} lengths={b.lengths} failed: {os.strerror(e.errno)}")
                raise
        try:
            streamon(fd, CAP)
        except OSError as e:
            print(f"!! CAPTURE STREAMON failed: {os.strerror(e.errno)}")
            raise
        streaming_cap = True
        print("CAPTURE STREAMON ok; decoding ...")

        eos_sent = False
        last_activity = time.monotonic()
        poller = select.poll()
        poller.register(fd, select.POLLIN | select.POLLOUT | select.POLLPRI | select.POLLERR)
        while time.monotonic() < deadline:
            ev = poller.poll(100)
            if not ev:
                if time.monotonic() - last_activity > 1.5:
                    print("!! no buffer activity for 1.5 s -> stopping")
                    break
                continue
            _, mask = ev[0]
            if mask & select.POLLIN:
                try:
                    idx, flags, ts, used = dqbuf(fd, CAP)
                    last_activity = time.monotonic()
                    if used[0] > 0 or not (flags & V4L2_BUF_FLAG_LAST):
                        frames += 1
                        if t_first_frame is None:
                            t_first_frame = time.monotonic()
                            m = cap_bufs[idx].maps[0]
                            head = m[:64]
                            nz = sum(1 for x in m[:min(used[0] or m.size(), 1 << 16)] if x)
                            first_cap = dict(index=idx, flags=flags, used=used, ts=ts, head=head.hex(), nonzero_in_first_64k=nz)
                            if a.dump_first and a.dump_first.startswith("/tmp/"):
                                # copy now: the buffer is re-queued below and overwritten by the next frame
                                with open(a.dump_first, "wb") as df:
                                    for pi, pm in enumerate(cap_bufs[idx].maps):
                                        df.write(pm[:(used[pi] if pi < len(used) and used[pi] else pm.size())])
                                first_cap["dump"] = a.dump_first
                        t_last_frame = time.monotonic()
                    if flags & V4L2_BUF_FLAG_LAST:
                        print("CAPTURE got V4L2_BUF_FLAG_LAST")
                        break
                    cap_bufs[idx].qbuf(fd)
                except OSError as e:
                    if e.errno != 11:  # EAGAIN
                        print(f"CAPTURE DQBUF error: {os.strerror(e.errno)}")
                        break
            if mask & select.POLLOUT:
                try:
                    idx, flags, _, _ = dqbuf(fd, OUT)
                    free_out.append(idx)
                    last_activity = time.monotonic()
                    if flags & V4L2_BUF_FLAG_ERROR:
                        print(f"OUTPUT buffer {idx} returned with ERROR flag")
                    if not feed_one() and next_au >= len(aus) and not eos_sent:
                        eos_sent = True
                        cmd = bytearray(SZ_DECODER_CMD)
                        struct.pack_into("<II", cmd, 0, 1, 0)  # V4L2_DEC_CMD_STOP
                        try:
                            fcntl.ioctl(fd, VIDIOC_DECODER_CMD, cmd)
                            print(f"all {len(aus)} AUs queued; DECODER_CMD STOP accepted")
                        except OSError as e:
                            print(f"all {len(aus)} AUs queued; DECODER_CMD STOP: {os.strerror(e.errno)} (will drain by idle timeout)")
                except OSError as e:
                    if e.errno != 11:
                        print(f"OUTPUT DQBUF error: {os.strerror(e.errno)}")
            if a.max_frames and frames >= a.max_frames:
                break
        if time.monotonic() >= deadline:
            print("!! overall timeout reached")
    except OSError as e:
        print(f"!! ioctl failure: {e}")
    finally:
        try:
            if streaming_cap:
                streamoff(fd, CAP)
            if streaming_out:
                streamoff(fd, OUT)
        except OSError as e:
            print(f"STREAMOFF error: {e}")
        for b in out_bufs + cap_bufs:
            b.close()
        for t in (CAP, OUT):
            try:
                reqbufs(fd, t, 0, memory)
            except OSError:
                pass
        os.close(fd)
        if ion:
            ion.close()
    dt = (t_last_frame - t_first_frame) if (t_first_frame and t_last_frame and frames > 1) else None
    print(f"RESULT: decoded_frames={frames} of {len(aus)} AUs; wall={time.monotonic() - t0:.3f}s"
          + (f"; first->last frame {dt:.3f}s = {(frames - 1) / dt:.1f} fps (steady-state)" if dt else "")
          + (f"; time-to-first-frame {t_first_frame - t0:.3f}s" if t_first_frame else ""))
    if first_cap:
        print(f"first frame: {first_cap}")
        if a.dump_first and a.dump_first.startswith("/tmp/"):
            pass  # intentionally not implemented beyond /tmp guard; frames are inspected in memory only
    return 0 if frames > 0 else 1


if __name__ == "__main__":
    sys.exit(main())
