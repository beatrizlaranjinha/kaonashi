#!/usr/bin/env python3
"""Generate missing Groth16 setups and run the supported-size benchmarks."""

import subprocess
from pathlib import Path


API_DIR = Path(__file__).resolve().parent
BATCH_SIZES = (2, 10, 25, 50, 75, 100, 200)


def main() -> None:
    for batch_size in BATCH_SIZES:
        proving_key = API_DIR / "data" / "groth16" / f"batch{batch_size}_proving_key.bin"
        if proving_key.exists():
            print(f"Using existing proving key: {proving_key}", flush=True)
            continue

        print(f"Generating Groth16 setup for batch size {batch_size}", flush=True)
        subprocess.run(
            [
                "cargo",
                "run",
                "--release",
                "--bin",
                "generate_groth16_setup",
                "--",
                str(batch_size),
            ],
            cwd=API_DIR,
            check=True,
        )

    print("Running Groth16 Criterion benchmarks for all supported sizes", flush=True)
    subprocess.run(
        ["cargo", "bench", "--bench", "offchain", "--", "groth16"],
        cwd=API_DIR,
        check=True,
    )


if __name__ == "__main__":
    main()
