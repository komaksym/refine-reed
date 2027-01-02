import unittest
class FailProbe(unittest.TestCase):
    def test_deliberate_failure(self):
        self.fail("deliberate CI gate failure probe")
