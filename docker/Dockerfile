# Known compatible Anchor/Solana toolchain for the Kaonashi Groth16 branch.
# Linux/amd64 benchmark host required. Build once on that host.
FROM solanafoundation/anchor:v0.32.1

USER root
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

RUN echo "=== Rust toolchain diagnostics ===" && \
    which cargo && \
    which rustc && \
    cargo --version && \
    rustc --version && \
    rustup show && \
    rustup which cargo && \
    rustup run 1.89.0 cargo --version

RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates curl jq git rsync procps coreutils \
      build-essential pkg-config libssl-dev clang libclang-dev \
      cmake protobuf-compiler libudev-dev \
      python3 python3-matplotlib \
    && rm -rf /var/lib/apt/lists/*

# Anchor 0.32.x requires Rust >=1.89 for IDL builds. Project pins 1.89.0.
RUN rustup toolchain install 1.89.0 --profile minimal && rustup default 1.89.0

ENV CARGO_INCREMENTAL=0 \
    CARGO_BUILD_JOBS=2 \
    RUST_BACKTRACE=1 \
    HOME=/root

WORKDIR /workspace
CMD ["bash", "/source/docker/run_all.sh"]
