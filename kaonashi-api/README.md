
BenchMark Notes


cd  $PROJect/kaonashi/kaonashi-api

Off-chain benchmarks
Merkle tree construction, proof generation, and proof verification:

cargo bench --bench merkle

The off-chain suite, which also benchmarks Groth16 proof generation and verification:
cargo bench --bench offchain


You can run just one group with a Criterion filter:

cargo bench --bench offchain -- merkle
cargo bench --bench offchain -- groth16

`python3 benchmark_groth16.py` generates any missing proving keys for batch
sizes `2, 10, 25, 50, 75, 100, 200` and runs the Groth16 benchmark group.
Setup is outside the measurement and can take a long time. The benchmark
measures proof generation and verification, not trusted setup; proof-generation
measurements run for about 30 seconds per case. Results are saved under
`target/criterion/`.

cargo bench --bench merkle -- benchmarks Merkle
cargo bench --bench offchain -- groth16 -- benchmarks Groth16

cargo bench --bench offchain -- "groth16/batch_100"

Note: the current offchain benchmarkoffchain.rs may only enables batch size 10. check this

change batch size - runthe APi with the configured number
cd kaonashi-api
KAONASHI_BATCH_SIZE=2 cargo run --bin main