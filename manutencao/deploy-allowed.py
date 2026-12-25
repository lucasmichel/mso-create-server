#!/usr/bin/env python3
"""Read-only fail-closed gate; run AFTER acquiring the publisher lock."""
import os
from pathlib import Path
import stat
import sys

GATE = Path('/var/lib/mso-maintenance-gate')
MARKER = 'reboot-pending.json'


def check_gate(directory=GATE, owner=0):
    info = directory.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != owner or info.st_mode & 0o022:
        raise ValueError('diretório de manutenção inválido')
    try:
        (directory / MARKER).lstat()
    except FileNotFoundError:
        return
    raise ValueError('reboot de manutenção pendente de validação')


if __name__ == '__main__':
    try:
        if len(sys.argv) != 1:
            raise ValueError('argumentos não permitidos')
        check_gate()
    except (ValueError, OSError):
        print('MSO_DEPLOY_INHIBITED: gate ausente, inseguro ou reboot pendente.', file=sys.stderr)
        sys.exit(1)
