"""Exercise the readopt preflight with a controlled /proc view."""

import os
import runpy
import sys
import unittest
from pathlib import Path
from unittest.mock import patch


class ReadoptTest(unittest.TestCase):
    def check(self, tty_nr):
        checker = Path(__file__).parent / 'lib/check-rex-processes.py'
        argv = [str(checker), 'agents', '2099-01-01T00:00:00Z', '', '600', 'root']
        # Field 7 is tty_nr, field 22 is starttime. Only the restored shell is new.
        files = {
            'agents/coord/block': b'root',
            '/proc/600/stat': b'600 (zsh) S ' + b'0 ' * 18 + b'999999999999',
            '/proc/600/environ': b'REX_BLOCK=root\0',
            '/proc/403/stat': f'403 (old ) service) S 1 1 1 {tty_nr} '.encode() + b'0 ' * 15,
            '/proc/403/status': f'Uid:\t{os.getuid()}\n'.encode(),
        }

        def read_bytes(path):
            if str(path) == '/proc/403/environ':
                raise PermissionError
            return files[str(path)]

        entries = {'agents': ['coord'], '/proc': ['403', '600']}
        with patch.object(sys, 'argv', argv), patch.object(Path, 'read_bytes', read_bytes), \
                patch.object(Path, 'iterdir', lambda p: (p / n for n in entries[str(p)])):
            runpy.run_path(str(checker))

    def test_unreadable_service_without_terminal_allows_readopt(self):
        self.check(0)

    def test_unreadable_terminal_process_blocks_readopt_and_identifies_process(self):
        with self.assertRaisesRegex(SystemExit, r'403.*old \) service'):
            self.check(34816)


if __name__ == '__main__':
    unittest.main()
