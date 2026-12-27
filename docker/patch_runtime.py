#!/usr/bin/env python3
"""Patch only the disposable /workspace copy of the checked-out Kaonashi code.

Does NOT touch the user's Git working tree (/source). Fails closed if source
patterns change unexpectedly. Program IDs always derive from the same keypair.
"""

from pathlib import Path
import os
import re
import sys

ROOT = Path(os.environ.get('KAONASHI_WORKSPACE', '/workspace'))
CONTRACT = ROOT / 'kaonashi-smart-contract'
API = ROOT / 'kaonashi-api'


def replace_once(path: Path, old: str, new: str) -> None:
    content = path.read_text()
    count = content.count(old)
    if count == 0 and new in content:
        return  # already patched
    if count != 1:
        raise SystemExit(f'Expected exactly one occurrence in {path} (got {count}): {old[:100]!r}')
    path.write_text(content.replace(old, new, 1))


def replace_regex(path: Path, pattern: str, replacement: str) -> None:
    content = path.read_text()
    new_content, count = re.subn(pattern, replacement, content, count=1)
    if count != 1:
        raise SystemExit(f'Expected one Program ID declaration in {path}, got {count}')
    if new_content != content:
        path.write_text(new_content)


def main():
    program_id = sys.argv[1]
    enable_150 = sys.argv[2] == '1'
    if not re.fullmatch(r'[1-9A-HJ-NP-Za-km-z]{32,44}', program_id):
        raise SystemExit('Invalid Solana Program ID')

    replace_regex(CONTRACT / 'Anchor.toml',
                  r'(projeto_kaonashi\s*=\s*")[^"]+("\s*)',
                  lambda m: m.group(1) + program_id + m.group(2))
    replace_regex(CONTRACT / 'programs/projeto-kaonashi/src/lib.rs',
                  r'declare_id!\("[^"]+"\);',
                  f'declare_id!("{program_id}");')
    replace_regex(CONTRACT / 'zk-client/src/solana_client.rs',
                  r'(pub const PROGRAM_ID: &str = ")[^"]+(";)',
                  lambda m: m.group(1) + program_id + m.group(2))
    print('Synchronized Program ID in Anchor.toml, declare_id! and zk-client:', program_id)

    if not enable_150:
        return
    lib = CONTRACT / 'programs/projeto-kaonashi/src/lib.rs'
    rollups = CONTRACT / 'programs/projeto-kaonashi/src/rollups.rs'
    test_vote = API / 'src/bin/submit_test_vote.rs'

    replace_once(lib,
                 'pub mod groth16_verifying_key_100;',
                 'pub mod groth16_verifying_key_100;\npub mod groth16_verifying_key_150;')
    replace_once(rollups,
                 'groth16_verifying_key_100::VERIFYING_KEY as VERIFYING_KEY_100,',
                 'groth16_verifying_key_100::VERIFYING_KEY as VERIFYING_KEY_100,\n'
                 '    groth16_verifying_key_150::VERIFYING_KEY as VERIFYING_KEY_150,')
    replace_once(rollups,
                 'batch_size == 2 || batch_size == 10 || batch_size == 50 || batch_size == 100,',
                 'batch_size == 2 || batch_size == 10 || batch_size == 50 || batch_size == 100 || batch_size == 150,')
    replace_once(rollups,
                 '100 => &VERIFYING_KEY_100,',
                 '100 => &VERIFYING_KEY_100,\n        150 => &VERIFYING_KEY_150,')
    replace_once(test_vote,
                 'if !matches!(batch_size, 10 | 50 | 100) {',
                 'if !matches!(batch_size, 10 | 50 | 100 | 150) {')
    replace_once(test_vote,
                 'This test currently supports 10, 50 or 100.',
                 'This test currently supports 10, 50, 100 or 150.')
    print('Enabled experimental on-chain batch size 150 in disposable build sources')


if __name__ == '__main__':
    main()
