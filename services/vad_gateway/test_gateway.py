import unittest

from gateway import PCMWindows


class PCMWindowsTests(unittest.TestCase):
    def test_reassembles_windows_across_websocket_frames(self):
        windows = PCMWindows()
        self.assertEqual(list(windows.feed(b"a" * 640)), [])
        self.assertEqual(list(windows.feed(b"b" * 640)), [b"a" * 640 + b"b" * 384])
        self.assertEqual(list(windows.feed(b"c" * 768)), [b"b" * 256 + b"c" * 768])

    def test_rejects_incomplete_sample(self):
        with self.assertRaises(ValueError):
            list(PCMWindows().feed(b"a"))
