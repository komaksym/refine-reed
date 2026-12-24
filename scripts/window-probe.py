#!/usr/bin/env python3
"""Find an on-screen layer-0 CoreGraphics window owned by a PID."""

import argparse
import ctypes
import plistlib
import sys

ON_SCREEN_ONLY = 1 << 0
EXCLUDE_DESKTOP_ELEMENTS = 1 << 4
WINDOW_LIST_OPTIONS = ON_SCREEN_ONLY | EXCLUDE_DESKTOP_ELEMENTS
XML_PROPERTY_LIST_FORMAT = 100


def load_windows():
    core_graphics = ctypes.CDLL(
        "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics"
    )
    core_foundation = ctypes.CDLL(
        "/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation"
    )

    core_graphics.CGWindowListCopyWindowInfo.argtypes = [ctypes.c_uint32, ctypes.c_uint32]
    core_graphics.CGWindowListCopyWindowInfo.restype = ctypes.c_void_p

    core_foundation.CFPropertyListCreateData.argtypes = [
        ctypes.c_void_p,
        ctypes.c_void_p,
        ctypes.c_long,
        ctypes.c_ulong,
        ctypes.c_void_p,
    ]
    core_foundation.CFPropertyListCreateData.restype = ctypes.c_void_p
    core_foundation.CFDataGetLength.argtypes = [ctypes.c_void_p]
    core_foundation.CFDataGetLength.restype = ctypes.c_long
    core_foundation.CFDataGetBytePtr.argtypes = [ctypes.c_void_p]
    core_foundation.CFDataGetBytePtr.restype = ctypes.POINTER(ctypes.c_ubyte)
    core_foundation.CFRelease.argtypes = [ctypes.c_void_p]

    array = core_graphics.CGWindowListCopyWindowInfo(WINDOW_LIST_OPTIONS, 0)
    if not array:
        raise RuntimeError("CGWindowListCopyWindowInfo returned no window list")
    data = core_foundation.CFPropertyListCreateData(
        None, array, XML_PROPERTY_LIST_FORMAT, 0, None
    )
    core_foundation.CFRelease(array)
    if not data:
        raise RuntimeError("could not serialize CoreGraphics window list")
    try:
        length = core_foundation.CFDataGetLength(data)
        pointer = core_foundation.CFDataGetBytePtr(data)
        raw = ctypes.string_at(pointer, length)
    finally:
        core_foundation.CFRelease(data)
    windows = plistlib.loads(raw)
    if not isinstance(windows, list):
        raise RuntimeError("CoreGraphics window list was not an array")
    return windows


def find_window(windows, pid, min_width, min_height):
    matches = []
    for window in windows:
        if not isinstance(window, dict):
            continue
        if window.get("kCGWindowOwnerPID") != pid:
            continue
        if window.get("kCGWindowLayer") != 0:
            continue
        if window.get("kCGWindowIsOnscreen") is not True:
            continue
        alpha = window.get("kCGWindowAlpha", 0)
        if not isinstance(alpha, (int, float)) or alpha <= 0:
            continue
        bounds = window.get("kCGWindowBounds")
        if not isinstance(bounds, dict):
            continue
        try:
            x = float(bounds["X"])
            y = float(bounds["Y"])
            width = float(bounds["Width"])
            height = float(bounds["Height"])
        except (KeyError, TypeError, ValueError):
            continue
        if width < min_width or height < min_height:
            continue
        matches.append(
            {
                "window_id": window.get("kCGWindowNumber"),
                "x": x,
                "y": y,
                "width": width,
                "height": height,
            }
        )
    if not matches:
        return None
    return max(matches, key=lambda item: (item["width"] * item["height"], item["window_id"] or 0))


def format_number(value):
    rounded = round(float(value), 2)
    if rounded.is_integer():
        return str(int(rounded))
    return "{:.2f}".format(rounded)


def format_window(pid, window):
    return "pid={} layer=0 on_screen=true window_id={} x={} y={} width={} height={}".format(
        pid,
        window["window_id"],
        format_number(window["x"]),
        format_number(window["y"]),
        format_number(window["width"]),
        format_number(window["height"]),
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pid", type=int)
    parser.add_argument("--min-width", type=float, default=700.0)
    parser.add_argument("--min-height", type=float, default=500.0)
    args = parser.parse_args()

    try:
        windows = load_windows()
    except Exception as error:
        print("window-probe: failed to read CoreGraphics windows: {}".format(error), file=sys.stderr)
        return 2

    window = find_window(windows, args.pid, args.min_width, args.min_height)
    if window is None:
        print(
            "window-probe: no on-screen layer-0 window for pid {} meeting {}x{}".format(
                args.pid, format_number(args.min_width), format_number(args.min_height)
            ),
            file=sys.stderr,
        )
        return 1
    print(format_window(args.pid, window))
    return 0


if __name__ == "__main__":
    sys.exit(main())
