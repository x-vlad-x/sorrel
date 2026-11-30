#!/usr/bin/env python3
"""profile_native_summary.py — summarise native stacks of a Gecko profile (tools/diag/profile_dump.js).

Usage: profile_native_summary.py PROFILE.json OBJDIR_DIST_BIN [--threads Renderer,WRRenderBackend]
                                 [--libcache DIR] [--top 30]
Run on the workstation. Our own libraries (libxul.so, sorrel, ...) are symbolicated with
llvm-symbolizer from OBJDIR_DIST_BIN (unstripped, same build as on the phone). Other libraries
(libhybris, Android vendor GL/EGL blobs, libc) are copied from the phone once into --libcache
(default $SORREL_WORK/symcache; proprietary blobs stay outside the repo) and resolved to the
nearest exported dynamic symbol (llvm-nm -D), i.e. "lib!symbol+off" (approximate for stripped code).
Samples are weighted by threadCPUDelta, so idle waits do not count.
"""
import argparse, bisect, collections, json, os, shutil, subprocess, sys

ap = argparse.ArgumentParser()
ap.add_argument("profile")
ap.add_argument("distbin")
ap.add_argument("--threads", default="Renderer,WRRenderBackend#0,Compositor,GeckoMain")
def work_dir():
    """SORREL_WORK as chosen by build/scripts/work-dir.sh."""
    env = os.environ.get("SORREL_WORK") or os.environ.get("FURIFOX_WORK")
    if env:
        return env
    new, old = os.path.expanduser("~/sorrel-work"), os.path.expanduser("~/furifox-work")
    return old if not os.path.isdir(new) and os.path.isdir(old) else new


ap.add_argument("--libcache", default=os.path.join(work_dir(), "symcache"))
ap.add_argument("--top", type=int, default=30)
ap.add_argument("--host", default="furios")
ap.add_argument("--paths", default="", help="print the heaviest full stacks whose leaf contains this text")
a = ap.parse_args()

prof = json.load(open(a.profile))
libs = sorted(prof["libs"], key=lambda l: l["start"])
starts = [l["start"] for l in libs]
SYMBOLIZER = shutil.which("llvm-symbolizer") or os.path.expanduser("~/.mozbuild/clang/bin/llvm-symbolizer")
NM = shutil.which("llvm-nm") or os.path.expanduser("~/.mozbuild/clang/bin/llvm-nm")
os.makedirs(a.libcache, exist_ok=True)

def lib_of(addr):
    i = bisect.bisect_right(starts, addr) - 1
    if i >= 0 and addr < libs[i]["end"]:
        return libs[i]
    return None

_nm = {}
def nm_table(lib):
    """Sorted (addr, name) of defined dynamic symbols of a phone library (cached locally)."""
    path = lib["path"]
    if path in _nm:
        return _nm[path]
    local = os.path.join(a.libcache, path.strip("/").replace("/", "__"))
    if not os.path.exists(local):
        subprocess.run(["scp", "-q", "-o", "BatchMode=yes", f"{a.host}:{path}", local], check=False)
    table = []
    if os.path.exists(local):
        out = subprocess.run([NM, "-D", "--defined-only", local], capture_output=True, text=True).stdout
        for line in out.splitlines():
            parts = line.split()
            if len(parts) >= 3 and parts[1].lower() in ("t", "w"):
                try:
                    table.append((int(parts[0], 16), parts[2]))
                except ValueError:
                    pass
    table.sort()
    _nm[path] = table
    return table

def own_path(lib):
    cand = os.path.join(a.distbin, lib["name"])
    return cand if os.path.exists(cand) else None

def symbolicate(addrs):
    """addr -> 'lib!function'"""
    res = {}
    by_lib = collections.defaultdict(list)
    for addr in addrs:
        lib = lib_of(addr)
        if not lib:
            res[addr] = f"?{addr:#x}"
            continue
        by_lib[id(lib)].append((addr, lib))
    for items in by_lib.values():
        lib = items[0][1]
        own = own_path(lib)
        if own:
            offs = [addr - lib["start"] + lib["offset"] for addr, _ in items]
            inp = "\n".join(f"{o:#x}" for o in offs) + "\n"
            out = subprocess.run([SYMBOLIZER, "--obj", own, "--functions=short", "--no-inlines",
                                  "--demangle"], input=inp, capture_output=True, text=True).stdout
            blocks = [b.split("\n")[0] for b in out.strip().split("\n\n")]
            for (addr, _), fn in zip(items, blocks):
                res[addr] = f"{lib['name']}!{fn}"
        else:
            table = nm_table(lib)
            keys = [t[0] for t in table]
            for addr, _ in items:
                off = addr - lib["start"] + lib["offset"]
                j = bisect.bisect_right(keys, off) - 1
                res[addr] = (f"{lib['name']}!{table[j][1]}+{off - table[j][0]:#x}" if j >= 0
                             else f"{lib['name']}+{off:#x}")
    return res

want = set(a.threads.split(","))
for t in prof["threads"]:
    if t["name"] not in want:
        continue
    s, ST, FT, SA = t["stringTable"], t["stackTable"], t["frameTable"], t["samples"]
    iS, iP, iF = SA["schema"]["stack"], ST["schema"]["prefix"], ST["schema"]["frame"]
    iC = SA["schema"].get("threadCPUDelta")
    iL = FT["schema"]["location"]
    # collect native addresses
    addrs = set()
    for fr in FT["data"]:
        name = s[fr[iL]]
        if name.startswith("0x"):
            addrs.add(int(name, 16))
    sym = symbolicate(sorted(addrs))
    def fname(fi, leaf):
        name = s[FT["data"][fi][iL]]
        if name.startswith("0x"):
            addr = int(name, 16)
            # return addresses point after the call: symbolicate addr-1 for non-leaf frames
            return sym.get(addr) if leaf else (sym.get(addr) or name)
        return name
    incl, selff, total = collections.Counter(), collections.Counter(), 0
    paths = collections.Counter()
    for row in SA["data"]:
        st = row[iS]
        if st is None:
            continue
        w = row[iC] if iC is not None and len(row) > iC and row[iC] is not None else 1
        total += w
        seen, leaf = set(), True
        chain = []
        while st is not None:
            n = fname(ST["data"][st][iF], leaf)
            chain.append(n)
            if leaf:
                selff[n] += w
                leaf = False
            if n not in seen:
                incl[n] += w
                seen.add(n)
            st = ST["data"][st][iP]
        if a.paths and a.paths in chain[0]:
            paths[" <- ".join(chain[:18])] += w
    print(f"===== {t['name']}  (cpu weight {total})")
    if a.paths:
        for pth, w in paths.most_common(6):
            print(f"  {100 * w / max(total, 1):5.1f}%  {pth}\n")
        continue
    print("  -- self")
    for n, w in selff.most_common(a.top):
        print(f"  {100 * w / max(total, 1):5.1f}%  {n}")
    print("  -- inclusive")
    for n, w in incl.most_common(a.top):
        print(f"  {100 * w / max(total, 1):5.1f}%  {n}")
