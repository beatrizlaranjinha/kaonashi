#!/usr/bin/env python3
"""Summaries and plots from actual CSV/Criterion data (never hard-coded results)."""

import csv
import json
from pathlib import Path
import statistics
import sys

import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt

RUN = Path(sys.argv[1])
RUN.mkdir(parents=True, exist_ok=True)
RESULTS = Path('/results')

# Do not mix stale Criterion results from prior runs into this run's CSV.
successful_offchain = set()
status_file = RUN / 'status.tsv'
if status_file.is_file():
    with status_file.open(newline='') as status_fp:
        for row in csv.DictReader(status_fp, delimiter='\t'):
            name = row.get('step', '')
            if row.get('status') == 'OK' and name.startswith('groth16_offchain_'):
                try:
                    successful_offchain.add(int(name.rsplit('_', 1)[-1]))
                except ValueError:
                    pass

criterion_rows = []
for path in sorted((RESULTS / 'criterion').glob('groth16/batch_*/*/new/estimates.json')):
    try:
        estimate = json.loads(path.read_text())
        median = estimate['median']['point_estimate'] / 1e9  # Criterion ns to seconds
        batch = int(path.parts[-4].split('_')[-1])
        if batch not in successful_offchain:
            continue
        op = path.parts[-3]
        criterion_rows.append({'batch_size': batch, 'operation': op, 'median_s': f'{median:.9f}'})
    except (OSError, KeyError, ValueError, TypeError, IndexError) as err:
        print(f'Warning: skipping {path}: {err}', file=sys.stderr)
if criterion_rows:
    with (RUN / 'groth16_criterion_medians.csv').open('w', newline='') as f:
        writer = csv.DictWriter(f, fieldnames=['batch_size','operation','median_s'])
        writer.writeheader(); writer.writerows(criterion_rows)
    print('Written:', RUN / 'groth16_criterion_medians.csv')

    # Plot actual Criterion medians; unlike the repository's existing
    # plot_groth16.py, these values are not hard-coded.
    generation = sorted(
        (int(r['batch_size']), float(r['median_s']))
        for r in criterion_rows if r['operation'] == 'proof_generation'
    )
    if generation:
        figs = RUN / 'figures'
        figs.mkdir(parents=True, exist_ok=True)
        fig, ax = plt.subplots(figsize=(7, 4.5))
        xs, ys = zip(*generation)
        ax.plot(xs, ys, marker='o')
        ax.set(title='Groth16 proof generation (Criterion median)',
               xlabel='Batch size (votes)', ylabel='Median time (s)')
        ax.set_xticks(xs)
        ax.grid(True, axis='y', alpha=.2)
        fig.tight_layout()
        fig.savefig(figs / 'groth16_proof_generation.png', dpi=180)
        fig.savefig(figs / 'groth16_proof_generation.pdf')
        plt.close(fig)

onchain = RESULTS / 'benchmarks/onchain.csv'
rows = []
if onchain.is_file():
    with onchain.open(newline='') as f:
        rows = list(csv.DictReader(f))

if rows:
    fields = [
        ('send_to_confirmed_latency_ms', 'On-chain send-to-confirmed latency', 'ms'),
        ('compute_units', 'On-chain compute units per rollup', 'CU'),
        ('fee_lamports', 'On-chain transaction fees', 'lamports'),
        ('throughput_votes_s', 'Effective votes per second', 'votes/s'),
        ('cu_per_vote', 'Compute units per vote', 'CU/vote'),
        ('fee_per_vote_lamports', 'Fee per vote', 'lamports/vote'),
    ]
    by_batch = {}
    for row in rows:
        try:
            size = int(row['batch_size'])
            by_batch.setdefault(size, []).append(row)
        except (KeyError, ValueError, TypeError):
            continue
    summary = []
    for size, data in sorted(by_batch.items()):
        record = {'batch_size': size, 'samples': len(data)}
        for field, _, _ in fields:
            values = [float(row[field]) for row in data if row.get(field)]
            if values:
                record[field + '_median'] = f'{statistics.median(values):.9f}'
        summary.append(record)
    if summary:
        fieldnames = ['batch_size','samples'] + [field+'_median' for field,_,_ in fields]
        with (RUN / 'onchain_summary.csv').open('w', newline='') as f:
            writer=csv.DictWriter(f, fieldnames=fieldnames)
            writer.writeheader(); writer.writerows(summary)
        figs = RUN / 'figures'
        figs.mkdir(parents=True, exist_ok=True)
        for field, title, unit in fields:
            xs, ys = [], []
            for row in summary:
                value=row.get(field+'_median')
                if value is not None:
                    xs.append(row['batch_size']); ys.append(float(value))
            if not xs: continue
            fig, ax = plt.subplots(figsize=(7,4.5))
            ax.plot(xs, ys, marker='o')
            ax.set(title=title, xlabel='Batch size (votes)', ylabel=unit)
            ax.set_xticks(xs)
            ax.grid(True, axis='y', alpha=.2)
            fig.tight_layout()
            fig.savefig(figs / f'{field}.png', dpi=180)
            fig.savefig(figs / f'{field}.pdf')
            plt.close(fig)
        print('Written:', RUN / 'onchain_summary.csv', 'and plots in', figs)
else:
    print('No on-chain CSV to summarize (off-chain-only run or no successful localnet measurements).')
