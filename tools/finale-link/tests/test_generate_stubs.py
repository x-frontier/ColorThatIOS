#!/usr/bin/env python3
"""Synthetic tests for generate_stubs.py.  Run: python3 -m unittest discover
from tools/finale-link, or python3 tests/test_generate_stubs.py."""

import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import generate_stubs as gs  # noqa: E402

SYNTHETIC_NM = """\
partial.o:
                 U _malloc
                 U _pthread_create
                 U __ZNSt3__16vectorIiNS_9allocatorIiEEEC1Ev
                 U __cxa_throw
                 U _objc_msgSend
                 U _OBJC_CLASS_$_NSString
                 U _OBJC_CLASS_$_UIViewController
                 U _OBJC_CLASS_$_MTLDevice
                 U _OBJC_IVAR_$_UIView._frame
                 (undefined) external _MTLCreateSystemDefaultDevice (from Metal)
                 (undefined) weak external _GCControllerDidConnectNotification
                 U _CGContextFillRect
                 U _VTDecompressionSessionCreate
                 U _CMTimeMake
                 U _IOSurfaceCreate
                 U _$s7SwiftUI4ViewPAAE4bodyQrvg
                 U _$ss5print_9separator10terminatoryypd_S2StF
                 U _swift_retain
                 U _ps_ios_start
                 U _f_0200ABCD
                 U _g_recomp_funcs
                 U _totally_unknown_symbol_xyz
0000000100003f50 T _defined_symbol_must_be_ignored
"""


class ParseTest(unittest.TestCase):
    def test_shapes_and_weak(self):
        syms = dict(gs.parse_nm(SYNTHETIC_NM))
        self.assertIn("_malloc", syms)
        self.assertTrue(syms["_GCControllerDidConnectNotification"])
        self.assertFalse(syms["_malloc"])
        self.assertNotIn("_defined_symbol_must_be_ignored", syms)

    def test_posix_and_bare(self):
        syms = dict(gs.parse_nm("partial.o: _free U\n_memcpy\n"))
        self.assertEqual(set(syms), {"_free", "_memcpy"})


class ClassifyTest(unittest.TestCase):
    def check(self, sym, install_part, kind="symbols"):
        install, got_kind, _ = gs.classify(sym, {})
        self.assertIsNotNone(install, sym)
        self.assertIn(install_part, install)
        self.assertEqual(got_kind, kind)

    def test_grouping(self):
        self.check("_malloc", "libSystem")
        self.check("__ZNSt3__16vectorIiEEEC1Ev", "libc++.1")
        self.check("__cxa_throw", "libc++abi")
        self.check("_objc_msgSend", "libobjc")
        self.check("_OBJC_CLASS_$_NSString", "Foundation", "objc-classes")
        self.check("_OBJC_CLASS_$_UIViewController", "UIKit", "objc-classes")
        self.check("_OBJC_IVAR_$_UIView._frame", "UIKit", "objc-ivars")
        self.check("_MTLCreateSystemDefaultDevice", "Metal.framework")
        self.check("_CGContextFillRect", "CoreGraphics")
        self.check("_VTDecompressionSessionCreate", "VideoToolbox")
        self.check("_CMTimeMake", "CoreMedia")
        self.check("_IOSurfaceCreate", "IOSurface")
        self.check("_$s7SwiftUI4ViewPAAE4bodyQrvg", "SwiftUI")
        self.check("_$ss5print_9separator10terminatoryypd_S2StF",
                   "libswiftCore")
        self.check("_swift_retain", "libswiftCore")

    def test_ours_and_unknown_not_stubbed(self):
        for sym in ("_ps_ios_start", "_f_0200ABCD", "_g_recomp_funcs"):
            install, kind, _ = gs.classify(sym, {})
            self.assertIsNone(install, sym)
            self.assertEqual(kind, "ours")
        install, kind, _ = gs.classify("_totally_unknown_symbol_xyz", {})
        self.assertIsNone(install)
        self.assertEqual(kind, "unknown")

    def test_override_wins(self):
        install, _, _ = gs.classify(
            "_totally_unknown_symbol_xyz",
            {"_totally_unknown_symbol_xyz": "/usr/lib/libSystem.B.dylib"})
        self.assertEqual(install, "/usr/lib/libSystem.B.dylib")


class EndToEndTest(unittest.TestCase):
    def test_writes_tbd_tree_and_reports(self):
        with tempfile.TemporaryDirectory() as td:
            td = Path(td)
            nm = td / "undefined.txt"
            nm.write_text(SYNTHETIC_NM)
            out = td / "stubs"
            self.assertEqual(gs.main([str(nm), "--out", str(out)]), 0)

            metal = out / "System/Library/Frameworks/Metal.framework/Metal.tbd"
            self.assertTrue(metal.exists())
            body = metal.read_text()
            self.assertIn("tbd-version: 4", body)
            self.assertIn("install-name: '/System/Library/Frameworks/"
                          "Metal.framework/Metal'", body)
            self.assertIn("'_MTLCreateSystemDefaultDevice'", body)
            self.assertIn("objc-classes: [ 'MTLDevice' ]", body)

            gc = (out / "System/Library/Frameworks/GameController.framework"
                  / "GameController.tbd").read_text()
            self.assertIn("weak-symbols:", gc)

            self.assertTrue((out / "usr/lib/libSystem.B.tbd").exists())
            self.assertTrue((out / "usr/lib/libc++.1.tbd").exists())
            self.assertTrue((out / "usr/lib/swift/libswiftCore.tbd").exists())

            unknown = (out / "unknown-symbols.txt").read_text()
            self.assertIn("_totally_unknown_symbol_xyz", unknown)
            ours = (out / "our-undefined-symbols.txt").read_text()
            self.assertIn("_ps_ios_start", ours)
            self.assertIn("_f_0200ABCD", ours)

            manifest = json.loads((out / "manifest.json").read_text())
            self.assertIn("/usr/lib/libSystem.B.dylib", manifest)

            # --strict fails while unknowns remain.
            self.assertEqual(
                gs.main([str(nm), "--out", str(out), "--strict"]), 2)


if __name__ == "__main__":
    unittest.main()
