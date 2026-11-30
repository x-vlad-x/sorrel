#!/usr/bin/env python3
"""perf_fold.py — offline summary of `perf script` output from the phone (tools/diag/perf_page.sh).

Usage: perf_fold.py SCRIPT.txt[.gz] --kallsyms KALLSYMS --distbin OBJDIR/dist/bin
                    [--pid PID] [--threads A,B] [--top 25] [--paths LEAF] [--by-process]
Input is `perf script -F comm,pid,tid,period,ip,sym,dsoff` (with call chains). Frames are
symbolicated here, not on the phone (perf on the phone's 4.19 kernel reads /proc/kcore for kernel
symbols and can hang unkillably):
  * kernel addresses   -> nearest symbol in a copy of /proc/kallsyms
  * our libraries      -> llvm-symbolizer on the unstripped objdir copy (same build id as the phone)
  * other libraries    -> the symbol perf printed, else "lib+0xoff"
Weights are the sample period (cycles), so idle time does not count.
"""
import argparse, bisect, collections, gzip, os, re, shutil, subprocess, sys

ap = argparse.ArgumentParser()
ap.add_argument("script")
ap.add_argument("--kallsyms", required=True)
ap.add_argument("--distbin", required=True)
ap.add_argument("--pid", type=int, default=0, help="only this process (all its threads)")
ap.add_argument("--threads", default="", help="comma list of thread names (default: all)")
ap.add_argument("--top", type=int, default=25)
ap.add_argument("--paths", default="", help="print heaviest stacks whose leaf contains this text")
ap.add_argument("--match", default="", help="per thread: share of samples whose stack has a frame containing this text (| separates alternatives)")
ap.add_argument("--by-process", action="store_true", help="print CPU by process and thread only")
a = ap.parse_args()

SYMBOLIZER = shutil.which("llvm-symbolizer") or os.path.expanduser("~/.mozbuild/clang/bin/llvm-symbolizer")
READELF = shutil.which("llvm-readelf") or os.path.expanduser("~/.mozbuild/clang/bin/llvm-readelf")

# ---- kallsyms
ks = []
for line in open(a.kallsyms, errors="replace"):
    p = line.split()
    if len(p) >= 3 and p[1].lower() in ("t", "w"):
        ks.append((int(p[0], 16), p[2]))
ks.sort()
ks_addr = [k[0] for k in ks]
def ksym(addr):
    i = bisect.bisect_right(ks_addr, addr) - 1
    return f"[k] {ks[i][1]}" if i >= 0 and ks[i][0] else f"[k] {addr:#x}"

# ---- parse
HDR = re.compile(r"^(\S.*?)\s+(\d+)/(\d+)\s+(\d+)\s*$")
FR = re.compile(r"^\s+([0-9a-f]+)\s+(.*?)\s+\((.*?)\)\s*$")
op = gzip.open if a.script.endswith(".gz") else open
samples = []          # (pid, tid, comm, period, [(addr, sym, dso, off)])
cur = None
with op(a.script, "rt", errors="replace") as f:
    for line in f:
        m = HDR.match(line)
        if m:
            cur = (int(m.group(2)), int(m.group(3)), m.group(1).strip(), int(m.group(4)), [])
            samples.append(cur)
            continue
        m = FR.match(line)
        if m and cur is not None:
            addr = int(m.group(1), 16)
            loc = m.group(3)
            dso, off = loc, None
            mm = re.match(r"^(.*)\+0x([0-9a-f]+)$", loc)
            if mm:
                dso, off = mm.group(1), int(mm.group(2), 16)
            cur[4].append((addr, m.group(2), dso, off))

proc_name = {}
for pid, tid, comm, _, _ in samples:
    if pid == tid:
        proc_name[pid] = comm

if a.by_process:
    byp, byt = collections.Counter(), collections.Counter()
    tot = sum(s[3] for s in samples)
    for pid, tid, comm, per, _ in samples:
        byp[(pid, proc_name.get(pid, comm))] += per
        byt[(pid, comm)] += per
    print(f"total period {tot}")
    for (pid, n), w in byp.most_common(a.top):
        print(f"{100 * w / tot:6.2f}%  {n} [{pid}]")
        for (p2, t), w2 in byt.most_common():
            if p2 == pid and w2 / tot > 0.002:
                print(f"         {100 * w2 / tot:6.2f}%  {t}")
    sys.exit(0)

# ---- symbolicate our libraries
def vaddr_map(path):
    """[(p_offset, p_vaddr, p_filesz)] of PT_LOAD segments."""
    out = subprocess.run([READELF, "-lW", path], capture_output=True, text=True).stdout
    segs = []
    for line in out.splitlines():
        p = line.split()
        if p and p[0] == "LOAD":
            segs.append((int(p[1], 16), int(p[2], 16), int(p[4], 16)))
    return segs

NM = shutil.which("llvm-nm") or os.path.expanduser("~/.mozbuild/clang/bin/llvm-nm")
def nm_table_local(path):
    """(sorted addrs, names) of function symbols from .symtab (demangled)."""
    out = subprocess.run([NM, "-n", "-C", "--defined-only", path], capture_output=True, text=True).stdout
    addrs, names = [], []
    for line in out.splitlines():
        p = line.split(" ", 2)
        if len(p) == 3 and p[1] in ("t", "T", "W", "w"):
            try:
                addrs.append(int(p[0], 16)); names.append(p[2])
            except ValueError:
                pass
    return addrs, names

own = {}
for s in samples:
    for addr, sym, dso, off in s[4]:
        if off is not None and (dso.startswith("/usr/lib/furifox/") or "/furifox-test/" in dso):
            cand = os.path.join(a.distbin, os.path.basename(dso))
            if os.path.exists(cand):
                own.setdefault(dso, [cand, set()])[1].add(off)
resolved = {}
for dso, (path, offs) in own.items():
    segs = vaddr_map(path)
    offs = sorted(offs)
    def to_va(o):
        for po, pv, fs in segs:
            if po <= o < po + fs:
                return o - po + pv
        return o
    inp = "".join(f"{to_va(o):#x}\n" for o in offs)
    out = subprocess.run([SYMBOLIZER, "--obj", path, "--functions=short", "--no-inlines", "--demangle"],
                         input=inp, capture_output=True, text=True).stdout
    blocks = [b.split("\n")[0] for b in out.strip().split("\n\n")]
    base = os.path.basename(dso)
    nm = None
    for o, fn in zip(offs, blocks):
        if fn == "??":
            # symbol store copies have no DWARF; llvm-symbolizer then gives up -> use .symtab
            if nm is None:
                nm = nm_table_local(path)
            j = bisect.bisect_right(nm[0], to_va(o)) - 1
            fn = nm[1][j] if j >= 0 else "??"
        resolved[(dso, o)] = f"{base}!{fn}"

def name(fr):
    addr, sym, dso, off = fr
    if addr >= 0xffffff0000000000:
        return ksym(addr)
    if (dso, off) in resolved:
        return resolved[(dso, off)]
    base = os.path.basename(dso)
    if sym and sym != "[unknown]":
        return f"{base}!{sym}"
    return f"{base}+{off:#x}" if off is not None else f"?{addr:#x}"

want = set(filter(None, a.threads.split(",")))
by_thread = collections.defaultdict(list)
for s in samples:
    if a.pid and s[0] != a.pid:
        continue
    if want and s[2] not in want:
        continue
    by_thread[s[2]].append(s)

grand = sum(s[3] for v in by_thread.values() for s in v)
if a.match:
    alts = a.match.split("|")
    hit_all = 0
    for t, ss in sorted(by_thread.items(), key=lambda kv: -sum(s[3] for s in kv[1])):
        tot = sum(s[3] for s in ss)
        hit = sum(s[3] for s in ss if any(x in name(fr) for fr in s[4] for x in alts))
        hit_all += hit
        if hit:
            print(f"{t:20s} {100 * hit / tot:5.1f}% of thread  {100 * hit / grand:5.2f}% of selected")
    print(f"{'TOTAL':20s} {'':16s} {100 * hit_all / grand:5.2f}% of selected")
    sys.exit(0)
for t, ss in sorted(by_thread.items(), key=lambda kv: -sum(s[3] for s in kv[1])):
    tot = sum(s[3] for s in ss)
    if tot / max(grand, 1) < 0.01:
        continue
    selff, incl, paths, dsos = collections.Counter(), collections.Counter(), collections.Counter(), collections.Counter()
    for s in ss:
        chain = [name(fr) for fr in s[4]] or ["?"]
        selff[chain[0]] += s[3]
        leafdso = chain[0].split("!")[0].split("+")[0]
        dsos["kernel" if chain[0].startswith("[k]") else leafdso] += s[3]
        for n in set(chain):
            incl[n] += s[3]
        if a.paths and a.paths in chain[0]:
            paths[" <- ".join(chain[:16])] += s[3]
    print(f"===== {t}  ({100 * tot / max(grand, 1):.1f}% of selected, {len(ss)} samples)")
    if a.paths:
        for p, w in paths.most_common(5):
            print(f"  {100 * w / tot:5.1f}%  {p}\n")
        continue
    print("  -- self by DSO: " + ", ".join(f"{d} {100 * w / tot:.0f}%" for d, w in dsos.most_common(6)))
    print("  -- self")
    for n, w in selff.most_common(a.top):
        print(f"  {100 * w / tot:5.1f}%  {n}")
    print("  -- inclusive")
    for n, w in incl.most_common(a.top):
        print(f"  {100 * w / tot:5.1f}%  {n}")
