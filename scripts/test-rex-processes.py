"""Exercise the readopt preflight with a controlled /proc view."""

import os
import runpy
import sys
import unittest
from pathlib import Path
from unittest.mock import patch


class ReadoptTest(unittest.TestCase):
    def check(self, ppid):
        checker = Path(__file__).parent / 'lib/check-rex-processes.py'
        argv = [str(checker), 'agents', '2099-01-01T00:00:00Z', '', '600', 'root']
        # Field 4 is ppid, field 22 is starttime. Only the restored shell is new.
        files = {
            'agents/coord/block': b'root',
            '/proc/600/stat': b'600 (zsh) S ' + b'0 ' * 18 + b'999999999999',
            '/proc/600/environ': b'REX_BLOCK=root\0',
            '/proc/403/stat': f'403 (old ) service) S {ppid} 1 1 34816 '.encode() + b'0 ' * 15,
            '/proc/200/stat': b'200 (pi) S 1 ' + b'0 ' * 18,
            '/proc/200/environ': b'REX_BLOCK=root\0',
            '/proc/300/stat': b'300 (sudo) S 299 ' + b'0 ' * 18,
            '/proc/403/status': f'Uid:\t{os.getuid()}\n'.encode(),
        }

        def read_bytes(path):
            if str(path) in ('/proc/403/environ', '/proc/300/environ'):
                raise PermissionError
            if path.parent.name == '299':
                raise FileNotFoundError
            return files[str(path)]

        entries = {'agents': ['coord'], '/proc': ['403', '600']}
        with patch.object(sys, 'argv', argv), patch.object(Path, 'read_bytes', read_bytes), \
                patch.object(Path, 'iterdir', lambda p: (p / n for n in entries[str(p)])):
            runpy.run_path(str(checker))

    def test_unreadable_child_of_init_allows_readopt_even_with_terminal(self):
        self.check(1)

    def test_unreadable_child_of_recorded_block_blocks_readopt(self):
        with self.assertRaisesRegex(SystemExit, r'403.*old \) service.*recorded block'):
            self.check(200)

    def test_missing_ancestor_blocks_readopt(self):
        with self.assertRaisesRegex(SystemExit, r'403.*299'):
            self.check(300)


if __name__ == '__main__':
    unittest.main()
