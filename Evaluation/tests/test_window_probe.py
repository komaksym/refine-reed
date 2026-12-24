import importlib.util
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
PROBE_PATH = REPO_ROOT / "scripts" / "window-probe.py"
SPEC = importlib.util.spec_from_file_location("window_probe", PROBE_PATH)
window_probe = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(window_probe)


def make_window(pid=100, layer=0, onscreen=True, alpha=1.0, bounds=None, number=1):
    if bounds is None:
        bounds = {"X": 560, "Y": 172, "Width": 800, "Height": 735}
    return {
        "kCGWindowOwnerPID": pid,
        "kCGWindowLayer": layer,
        "kCGWindowIsOnscreen": onscreen,
        "kCGWindowAlpha": alpha,
        "kCGWindowBounds": bounds,
        "kCGWindowNumber": number,
    }


class WindowProbeSelectionTest(unittest.TestCase):
    def test_selects_on_screen_layer_zero_window_meeting_minimum_size(self):
        window = window_probe.find_window([make_window()], 100, 700, 500)

        self.assertIsNotNone(window)
        self.assertEqual(window["width"], 800)
        self.assertEqual(window["height"], 735)
        self.assertEqual(
            window_probe.format_window(100, window),
            "pid=100 layer=0 on_screen=true window_id=1 x=560 y=172 width=800 height=735",
        )

    def test_accepts_exact_minimum_dimensions(self):
        bounds = {"X": 0, "Y": 0, "Width": 700, "Height": 500}
        window = window_probe.find_window([make_window(bounds=bounds)], 100, 700, 500)

        self.assertIsNotNone(window)
        self.assertEqual(window["width"], 700)
        self.assertEqual(window["height"], 500)

    def test_rejects_window_below_minimum_dimensions(self):
        narrow = {"X": 0, "Y": 0, "Width": 699, "Height": 735}
        short = {"X": 0, "Y": 0, "Width": 800, "Height": 499}

        self.assertIsNone(window_probe.find_window([make_window(bounds=narrow)], 100, 700, 500))
        self.assertIsNone(window_probe.find_window([make_window(bounds=short)], 100, 700, 500))

    def test_rejects_wrong_pid_layer_hidden_and_transparent_windows(self):
        invalid = [
            make_window(pid=200),
            make_window(layer=3),
            make_window(onscreen=False),
            make_window(alpha=0),
        ]

        for window in invalid:
            with self.subTest(window=window):
                self.assertIsNone(window_probe.find_window([window], 100, 700, 500))

    def test_chooses_largest_qualifying_window(self):
        smaller = make_window(bounds={"X": 1, "Y": 2, "Width": 720, "Height": 600}, number=7)
        larger = make_window(bounds={"X": 3, "Y": 4, "Width": 900, "Height": 700}, number=8)

        window = window_probe.find_window([smaller, larger], 100, 700, 500)

        self.assertIsNotNone(window)
        self.assertEqual(window["window_id"], 8)
        self.assertEqual(window["width"], 900)
        self.assertEqual(window["height"], 700)

    def test_ignores_malformed_bounds(self):
        malformed = make_window(bounds={"X": 10, "Width": 900, "Height": 700})

        self.assertIsNone(window_probe.find_window([malformed], 100, 700, 500))


if __name__ == "__main__":
    unittest.main()
