#!/usr/bin/env python3
"""Generate minimal .tbd stubs from undefined symbols of our own objects.

Input is a text file containing `nm` output for the partial-linked
shell+runtime object (and, at finale time, optionally the game objects
and registration unit concatenated).  Typical producers:

    llvm-nm -u partial.o > undefined.txt        # Mach-O, names with _
    nm -m partial.o | grep undefined >> undefined.txt
    llvm-nm --undefined-only --format=posix partial.o > undefined.txt

Accepted line shapes (anything else is ignored):
    _malloc
                     U _malloc
    partial.o: _malloc U
                     (undefined) external _malloc (from libSystem)
                     (undefined) weak external _MTLCreateSystemDefaultDevice

Output is a stub sysroot tree of .tbd (tapi v4) files grouped by known
install name, e.g.:

    <out>/usr/lib/libSystem.B.tbd
    <out>/usr/lib/libc++.1.tbd
    <out>/usr/lib/swift/libswiftCore.tbd
    <out>/System/Library/Frameworks/Metal.framework/Metal.tbd

No Apple SDK content is copied: every symbol listed comes from the
input file (our own objects' undefined symbols) and every install name
is a well-known system path written out below.  Symbols that cannot be
classified are NOT guessed into a library; they are listed in
<out>/unknown-symbols.txt and, with --strict, make the tool exit 2.
Use --map overrides.json ({"_symbol": "/install/name", ...}) to pin
symbols the heuristics miss; overrides always win.

Classification is heuristic and must be spike-verified against a real
partial link (see docs/FINALE_WINDOWS.md): ObjC class symbols are
routed by class-name prefix, Swift symbols by mangled module name, and
C symbols by known prefix/exact-name tables.  A wrong grouping still
links (the stub satisfies the symbol) but records the wrong library in
the final binary's load commands, which fails at launch -- so treat
unknown-symbols.txt and the printed grouping summary as review output,
not noise.
"""

import argparse
import json
import re
import sys
from collections import defaultdict
from pathlib import Path

# ---------------------------------------------------------------------------
# Known install names.  Frameworks: runtime list from cmake/ios.cmake in
# the Paint Splash patch (Metal, Foundation, QuartzCore, CoreGraphics,
# IOSurface, UIKit, VideoToolbox, CoreMedia, AVFoundation) plus the
# shell list from tools/package-shell-ipa.sh (SwiftUI, GameController,
# MetalKit, UniformTypeIdentifiers, Combine, SafariServices, CoreHaptics)
# plus CoreFoundation/AudioToolbox/CoreAudio, which SDL3 commonly pulls.
# ---------------------------------------------------------------------------

def framework(name):
    return f"/System/Library/Frameworks/{name}.framework/{name}"


FRAMEWORKS = [
    "AVFoundation", "AudioToolbox", "Combine", "CoreAudio",
    "CoreFoundation", "CoreGraphics", "CoreHaptics", "CoreMedia",
    "Foundation", "GameController", "IOSurface", "Metal", "MetalKit",
    "QuartzCore", "SafariServices", "SwiftUI", "UIKit",
    "UniformTypeIdentifiers", "VideoToolbox",
]

LIBSYSTEM = "/usr/lib/libSystem.B.dylib"
LIBCXX = "/usr/lib/libc++.1.dylib"
LIBCXXABI = "/usr/lib/libc++abi.dylib"
LIBOBJC = "/usr/lib/libobjc.A.dylib"
LIBSWIFT_CORE = "/usr/lib/swift/libswiftCore.dylib"

# Swift mangled module -> install name.  Mangling: $s<len><Module>...
# e.g. $s7SwiftUI... , $ss... is the standard library (module "s").
SWIFT_MODULES = {
    "s": LIBSWIFT_CORE,
    "Swift": LIBSWIFT_CORE,
    "Foundation": "/usr/lib/swift/libswiftFoundation.dylib",
    "Dispatch": "/usr/lib/swift/libswiftDispatch.dylib",
    "ObjectiveC": "/usr/lib/swift/libswiftObjectiveC.dylib",
    "Metal": "/usr/lib/swift/libswiftMetal.dylib",
    "UIKit": "/usr/lib/swift/libswiftUIKit.dylib",
    "SwiftUI": framework("SwiftUI"),
    "Combine": framework("Combine"),
    "GameController": framework("GameController"),
    "MetalKit": framework("MetalKit"),
    "AVFoundation": framework("AVFoundation"),
    "CoreGraphics": framework("CoreGraphics"),
    "QuartzCore": framework("QuartzCore"),
    "UniformTypeIdentifiers": framework("UniformTypeIdentifiers"),
    "SafariServices": framework("SafariServices"),
    "CoreHaptics": framework("CoreHaptics"),
}

# ObjC class-name prefix -> framework.  Longest prefix wins.
OBJC_CLASS_PREFIXES = [
    ("MTK", "MetalKit"), ("MTL", "Metal"),
    ("CAMetal", "QuartzCore"), ("CA", "QuartzCore"),
    ("GC", "GameController"), ("CHH", "CoreHaptics"), ("CH", "CoreHaptics"),
    ("AV", "AVFoundation"), ("SF", "SafariServices"),
    ("UT", "UniformTypeIdentifiers"),
    ("UI", "UIKit"), ("NS", "Foundation"),
]

# C symbol prefix -> install name.  Checked longest-first within the
# table order below; keep specific prefixes above generic ones.
C_PREFIXES = [
    ("_MTL", framework("Metal")),
    ("_CG", framework("CoreGraphics")),
    ("_CA", framework("QuartzCore")),
    ("_CF", framework("CoreFoundation")),
    ("_CM", framework("CoreMedia")),
    ("_VT", framework("VideoToolbox")),
    ("_IOSurface", framework("IOSurface")),
    ("_GC", framework("GameController")),
    ("_CH", framework("CoreHaptics")),
    ("_AV", framework("AVFoundation")),
    ("_Audio", framework("AudioToolbox")),
    ("_objc_", LIBOBJC),
    ("_swift_", LIBSWIFT_CORE),
    ("__ZNSt", LIBCXX), ("__ZSt", LIBCXX), ("__ZTISt", LIBCXX),
    ("__ZTVSt", LIBCXX), ("__ZTSSt", LIBCXX),
    ("__cxa_", LIBCXXABI), ("__gxx_", LIBCXXABI),
    ("_pthread_", LIBSYSTEM), ("_dispatch_", LIBSYSTEM),
    ("_mach_", LIBSYSTEM), ("_vm_", LIBSYSTEM), ("_os_", LIBSYSTEM),
    ("_xpc_", LIBSYSTEM), ("_asl_", LIBSYSTEM), ("_sysctl", LIBSYSTEM),
    ("_kqueue", LIBSYSTEM), ("_kevent", LIBSYSTEM),
    ("_arc4random", LIBSYSTEM), ("_getentropy", LIBSYSTEM),
    ("_clock_", LIBSYSTEM), ("_gettimeofday", LIBSYSTEM),
    ("_nanosleep", LIBSYSTEM), ("_usleep", LIBSYSTEM),
    ("_sem_", LIBSYSTEM), ("_dlopen", LIBSYSTEM), ("_dlsym", LIBSYSTEM),
    ("_dlclose", LIBSYSTEM), ("_dlerror", LIBSYSTEM),
    ("_NSLog", framework("Foundation")),
    ("_NS", framework("Foundation")),
]

# Exact libSystem (libc/libm/libpthread/libdispatch) names commonly
# referenced by the runtime, SDL3, MoltenVK, glslang and libarchive.
LIBSYSTEM_EXACT = {
    "_malloc", "_calloc", "_realloc", "_free", "_posix_memalign",
    "_aligned_alloc", "_memcpy", "_memmove", "_memset", "_memcmp",
    "_memchr", "_strlen", "_strcpy", "_strncpy", "_strcat", "_strcmp",
    "_strncmp", "_strchr", "_strrchr", "_strstr", "_strdup", "_strndup",
    "_strerror", "_strtol", "_strtoll", "_strtoul", "_strtod", "_atoi",
    "_atof", "_printf", "_fprintf", "_sprintf", "_snprintf", "_vprintf",
    "_vfprintf", "_vsnprintf", "_puts", "_putchar", "_fputs", "_fputc",
    "_fopen", "_fclose", "_fread", "_fwrite", "_fseek", "_ftell",
    "_fflush", "_feof", "_ferror", "_remove", "_rename", "_tmpfile",
    "_open", "_close", "_read", "_write", "_lseek", "_access", "_stat",
    "_fstat", "_mkdir", "_rmdir", "_unlink", "_getcwd", "_chdir",
    "_opendir", "_readdir", "_closedir", "_realpath", "_mmap", "_munmap",
    "_mprotect", "_madvise", "_getpagesize", "_sysconf", "_getenv",
    "_setenv", "_unsetenv", "_exit", "_exit_", "__exit", "_abort",
    "_atexit", "_signal", "_sigaction", "_raise", "_getpid", "_kill",
    "_fork", "_execv", "_waitpid", "_usleep", "_sleep", "_time",
    "_localtime", "_gmtime", "_mktime", "_strftime", "_rand", "_srand",
    "_qsort", "_bsearch", "_abs", "_labs", "_div", "_sin", "_cos",
    "_tan", "_asin", "_acos", "_atan", "_atan2", "_sinh", "_cosh",
    "_tanh", "_exp", "_log", "_log2", "_log10", "_pow", "_sqrt",
    "_cbrt", "_hypot", "_floor", "_ceil", "_round", "_trunc", "_fmod",
    "_fmin", "_fmax", "_fabs", "_ldexp", "_frexp", "_modf", "_isnan",
    "_isinf", "_finite", "_pthread_create", "_pthread_join",
    "_pthread_self", "_pthread_exit", "_pthread_mutex_init",
    "_pthread_mutex_lock", "_pthread_mutex_unlock",
    "_pthread_mutex_destroy", "_pthread_cond_init", "_pthread_cond_wait",
    "_pthread_cond_signal", "_pthread_cond_broadcast",
    "_pthread_cond_destroy", "_pthread_key_create",
    "_pthread_setspecific", "_pthread_getspecific",
    "_pthread_setname_np", "_pthread_mach_thread_np",
    "_pthread_set_qos_class_self_np", "_backtrace",
    "_backtrace_symbols_fd", "_dladdr", "_getrusage", "_getrlimit",
    "_setrlimit", "_ioctl", "_fcntl", "_poll", "_select", "_socket",
    "_bind", "_listen", "_accept", "_connect", "_send", "_recv",
    "_sendto", "_recvfrom", "_setsockopt", "_getsockopt", "_shutdown",
    "_getaddrinfo", "_freeaddrinfo", "_gai_strerror", "_inet_pton",
    "_inet_ntop", "_htons", "_ntohs", "_htonl", "_ntohl",
    "___errno", "___stack_chk_fail", "___stack_chk_guard",
    "___chkstk_darwin", "___bzero", "___memcpy_chk", "___memset_chk",
    "___snprintf_chk", "___sprintf_chk", "___strcpy_chk",
    "___strcat_chk", "_bzero", "_bcopy", "_bcmp", "_index", "_rindex",
    "_getprogname", "_progname", "___progname", "_environ",
    "___NSGetEnviron", "_NSGetExecutablePath", "_mach_task_self_",
    "_mach_host_self", "_task_info", "_thread_info", "_host_statistics64",
    "_vm_allocate", "_vm_deallocate", "_vm_protect", "_mach_port_deallocate",
    "_mach_timebase_info", "_mach_absolute_time", "_os_proc_available_memory",
    "_os_log_create", "_os_log_with_type", "_os_signpost_enabled",
    "_dispatch_async", "_dispatch_sync", "_dispatch_once",
    "_dispatch_queue_create", "_dispatch_get_main_queue",
    "_dispatch_semaphore_create", "_dispatch_semaphore_wait",
    "_dispatch_semaphore_signal", "_dispatch_release", "_dispatch_retain",
    "_Block_copy", "_Block_release", "__NSConcreteGlobalBlock",
    "__NSConcreteStackBlock", "_objc_retain", "_objc_release",
    "_objc_autorelease", "_objc_msgSend", "_objc_msgSendSuper2",
    "_objc_alloc", "_objc_opt_class", "_objc_opt_isKindOfClass",
    "_objc_storeStrong", "_objc_retainAutoreleasedReturnValue",
    "_objc_retainAutoreleaseReturnValue", "_objc_unsafeClaimAutoreleasedReturnValue",
}

# Symbols that must never be stubbed: they are ours (bridge, recomp
# table, game functions/imports) or provided by the link itself.  If
# they show up as undefined, the partial link is incomplete -- report
# them separately instead of inventing a system library for them.
OURS_PREFIXES = ("_ps_ios_", "_f_", "_imp_", "_g_recomp_")
OURS_EXACT = {"_main", "_mh_execute_header", "__mh_execute_header"}


def parse_nm(text):
    """Yield (symbol, weak) from nm output in any accepted shape."""
    seen = {}
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.endswith(":") and " " not in line:
            continue  # archive/member header, e.g. "partial.o:"
        weak = "weak" in line
        # Mach-O nm -m: "(undefined) [weak] external _sym (from libX)"
        m = re.search(r"\(undefined\)\s+(?:weak\s+)?external\s+(\S+)", line)
        if m:
            sym = m.group(1)
        else:
            tokens = line.split()
            # Drop a leading "file.o:" token (posix format).
            if tokens and tokens[0].endswith(":") and len(tokens) > 1:
                tokens = tokens[1:]
            # Shapes: "_sym" | "U _sym" | "_sym U" | "addr U _sym"
            cand = [t for t in tokens if t.startswith("_") or t.startswith("$")]
            if not cand:
                continue
            sym = cand[-1]
            # A defined symbol line ("0000 T _sym") is not undefined;
            # only accept bare names or U/w type markers.
            types = [t for t in tokens if len(t) == 1 and t.isalpha()]
            if types and not any(t in "Uuw" for t in types):
                continue
            if any(t == "w" for t in types):
                weak = True
        sym = sym.strip(",")
        if sym:
            seen[sym] = seen.get(sym, False) or weak
    return sorted(seen.items())


def classify(sym, overrides):
    """Return (install_name, kind, name) or (None, reason, sym).

    kind is one of: symbols, weak-symbols, objc-classes, objc-ivars.
    """
    if sym in overrides:
        return overrides[sym], "symbols", sym
    if sym in OURS_EXACT or sym.startswith(OURS_PREFIXES):
        return None, "ours", sym

    # ObjC class / metaclass / ivar references belong to the framework
    # defining the class, routed by class-name prefix.
    for marker, kind in (("_OBJC_CLASS_$_", "objc-classes"),
                         ("_OBJC_METACLASS_$_", "objc-classes"),
                         ("_OBJC_IVAR_$_", "objc-ivars")):
        if sym.startswith(marker):
            rest = sym[len(marker):]
            cls = rest.split(".")[0]
            for prefix, fw in sorted(OBJC_CLASS_PREFIXES,
                                     key=lambda p: -len(p[0])):
                if cls.startswith(prefix):
                    return framework(fw), kind, rest
            return None, "unknown-objc-class", sym

    # Swift mangling: _$s<len><Module>... or $s<len><Module>...
    m = re.match(r"^_?\$s(\d+)([A-Za-z_][A-Za-z0-9_]*)", sym)
    if m:
        module = m.group(2)[: int(m.group(1))]
        if module in SWIFT_MODULES:
            return SWIFT_MODULES[module], "symbols", sym
        return None, f"unknown-swift-module:{module}", sym
    if sym.startswith(("_$s", "$s", "_$S", "$S")):
        # Standard-library shorthand ($ss = Swift module).
        return LIBSWIFT_CORE, "symbols", sym

    if sym in LIBSYSTEM_EXACT:
        # _objc_* exact names live in libobjc, not libSystem.
        if sym.startswith("_objc_") or sym.startswith("__NSConcrete"):
            return LIBOBJC, "symbols", sym
        return LIBSYSTEM, "symbols", sym

    for prefix, install in C_PREFIXES:
        if sym.startswith(prefix):
            return install, "symbols", sym

    # C++ mangled names not caught above are libc++ by default in
    # practice (std:: and ABI helpers); project symbols are already
    # filtered, and a wrong guess here is visible in the summary.
    if sym.startswith("__Z"):
        return LIBCXX, "symbols", sym

    return None, "unknown", sym


def tbd_path(out, install_name):
    """Map an install name to its .tbd path inside the stub sysroot."""
    rel = install_name.lstrip("/")
    if rel.endswith(".dylib"):
        rel = rel[: -len(".dylib")] + ".tbd"
    elif ".framework/" in rel:
        rel = rel + ".tbd"
    else:
        rel = rel + ".tbd"
    return out / rel


def yaml_quote(s):
    return "'" + s.replace("'", "''") + "'"


def write_tbd(path, install_name, target, groups):
    path.parent.mkdir(parents=True, exist_ok=True)
    lines = [
        "--- !tapi-tbd",
        "tbd-version: 4",
        f"targets: [ {target} ]",
        f"install-name: {yaml_quote(install_name)}",
        "exports:",
        f"  - targets: [ {target} ]",
    ]
    for kind in ("symbols", "weak-symbols", "objc-classes", "objc-ivars"):
        names = sorted(set(groups.get(kind, [])))
        if names:
            joined = ", ".join(yaml_quote(n) for n in names)
            lines.append(f"    {kind}: [ {joined} ]")
    lines.append("...")
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("nm_output", help="nm output file, or - for stdin")
    ap.add_argument("--out", required=True, help="stub sysroot output dir")
    ap.add_argument("--target", default="arm64-ios",
                    help="tapi target (default: arm64-ios)")
    ap.add_argument("--map", dest="map_file",
                    help="JSON file {symbol: install-name} overrides")
    ap.add_argument("--strict", action="store_true",
                    help="exit 2 if any symbol is unclassified")
    args = ap.parse_args(argv)

    text = (sys.stdin.read() if args.nm_output == "-"
            else Path(args.nm_output).read_text(encoding="utf-8",
                                                 errors="replace"))
    overrides = {}
    if args.map_file:
        overrides = json.loads(Path(args.map_file).read_text(encoding="utf-8"))

    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)

    grouped = defaultdict(lambda: defaultdict(list))
    unknown, ours = [], []
    for sym, weak in parse_nm(text):
        install, kind, name = classify(sym, overrides)
        if install is None:
            (ours if kind == "ours" else unknown).append((sym, kind))
            continue
        if weak and kind == "symbols":
            kind = "weak-symbols"
        grouped[install][kind].append(name)

    manifest = {}
    for install in sorted(grouped):
        path = tbd_path(out, install)
        write_tbd(path, install, args.target, grouped[install])
        counts = {k: len(set(v)) for k, v in sorted(grouped[install].items())}
        manifest[install] = {"tbd": str(path.relative_to(out)), **counts}
        print(f"{install}: {counts} -> {path.relative_to(out)}")

    (out / "manifest.json").write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    if unknown:
        (out / "unknown-symbols.txt").write_text(
            "".join(f"{s}\t{why}\n" for s, why in unknown), encoding="utf-8")
        print(f"WARNING: {len(unknown)} unclassified symbol(s) in "
              f"{out / 'unknown-symbols.txt'} -- pin them with --map, "
              "do not guess.", file=sys.stderr)
    if ours:
        (out / "our-undefined-symbols.txt").write_text(
            "".join(f"{s}\t{why}\n" for s, why in ours), encoding="utf-8")
        print(f"NOTE: {len(ours)} undefined symbol(s) are ours "
              f"(ps_ios_*/recomp/game) in {out / 'our-undefined-symbols.txt'}; "
              "they must be satisfied by the partial/game objects, "
              "never stubbed.", file=sys.stderr)
    if unknown and args.strict:
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
