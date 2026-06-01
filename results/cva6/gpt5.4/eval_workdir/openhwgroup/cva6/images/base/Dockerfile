FROM ubuntu:22.04



USER root

ENV DEBIAN_FRONTEND=noninteractive
ENV MAMBA_ROOT_PREFIX=/opt/micromamba
ENV NUM_JOBS=4
ENV MAKEFLAGS=-j4

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
      autoconf \
      automake \
      bison \
      build-essential \
      ca-certificates \
      cmake \
      curl \
      device-tree-compiler \
      file \
      flex \
      g++ \
      gawk \
      git \
      help2man \
      jq \
      less \
      libboost-dev \
      libboost-filesystem-dev \
      libboost-iostreams-dev \
      libboost-program-options-dev \
      libboost-regex-dev \
      libboost-serialization-dev \
      libboost-system-dev \
      libboost-thread-dev \
      libelf-dev \
      libfl-dev \
      libfl2 \
      libtool \
      libyaml-cpp-dev \
      make \
      ninja-build \
      patch \
      pkg-config \
      procps \
      python3 \
      python3-dev \
      python3-pip \
      python3-setuptools \
      python3-wheel \
      rsync \
      tmux \
      unzip \
      xz-utils \
      zlib1g-dev && \
    rm -rf /var/lib/apt/lists/*

RUN printf '#!/bin/bash\necho 4\n' > /usr/local/bin/nproc && \
    chmod +x /usr/local/bin/nproc

RUN curl -Ls https://micro.mamba.pm/api/micromamba/linux-64/latest | \
      tar -xvj -C /usr/local/bin --strip-components=1 bin/micromamba && \
    /usr/local/bin/micromamba create -y -n cva6 -c conda-forge python=3.10 pip && \
    /usr/local/bin/micromamba clean --all --yes

RUN printf '%s\n' \
  'export MAMBA_ROOT_PREFIX=/opt/micromamba' \
  'eval "$(/usr/local/bin/micromamba shell hook --shell=bash)"' \
  'if [[ "${CONDA_DEFAULT_ENV:-}" != "cva6" ]]; then' \
  '  micromamba activate cva6' \
  'fi' \
  > /etc/cva6_bash_env
ENV BASH_ENV=/etc/cva6_bash_env
RUN echo 'source /etc/cva6_bash_env' >> /root/.bashrc

RUN git clone https://github.com/openhwgroup/cva6.git /home/cva6
WORKDIR /home/cva6

RUN ln -sf /bin/bash /bin/sh

RUN bash -lc 'set -euo pipefail && \
    cd /home/cva6 && \
    git checkout v5.2.0 && \
    export VERILATOR_INSTALL_DIR=/tools/verilator-v5.008 && \
    export VERILATOR_BUILD_DIR=/tmp/verilator-build-v5.008 && \
    bash verif/regress/install-verilator.sh && \
    rm -rf "$VERILATOR_BUILD_DIR" && \
    if [ -d /tools/verilator-v5.008/share/verilator/include ]; then \
      ln -sfn /tools/verilator-v5.008/share/verilator/include /tools/verilator-v5.008/include; \
    fi'

RUN set -e && \
    work_dir="$(mktemp -d /tmp/verilator-v5018-XXXXXX)" && \
    git clone --depth 1 --branch v5.018 https://github.com/verilator/verilator.git "$work_dir/src" && \
    cd "$work_dir/src" && \
    git apply /home/cva6/verif/regress/verilator-v5.patch || true && \
    autoconf && \
    ./configure --prefix=/tools/verilator-v5.018 && \
    make -j4 && \
    make install && \
    if [ -d /tools/verilator-v5.018/share/verilator/include ]; then \
      ln -sfn /tools/verilator-v5.018/share/verilator/include /tools/verilator-v5.018/include; \
    fi && \
    rm -rf "$work_dir"

RUN ln -sfn /tools/verilator-v5.008 /tools/verilator && \
    bash -lc 'set -euo pipefail; \
      default_branch="$(git symbolic-ref --short refs/remotes/origin/HEAD | sed "s@^origin/@@")"; \
      git -C /home/cva6 checkout "$default_branch"; \
      git -C /home/cva6 reset --hard; \
      git -C /home/cva6 clean -fdx'

RUN cat > /tools/cva6_tool_manifest.txt <<'EOF'
CVA6 base image tool manifest
=============================

Preinstalled Verilator versions:
- /tools/verilator-v5.008
- /tools/verilator-v5.018

Default Verilator symlink:
- /tools/verilator -> /tools/verilator-v5.008

Dynamic tools installed during prepare stage:
- /tools/riscv (xPack riscv-none-elf toolchain)
- /tools/spike or /tools/riscv (depending on repo's Spike install script)

Environment defaults:
- NUM_JOBS=4
- /etc/cva6_tools_path.sh
EOF

RUN cat > /etc/cva6_tools_path.sh <<'EOF'
export NUM_JOBS="${NUM_JOBS:-4}"
export RISCV="${RISCV:-/tools/riscv}"
export CV_SW_PREFIX="${CV_SW_PREFIX:-riscv-none-elf-}"
export VERILATOR_INSTALL_DIR="${VERILATOR_INSTALL_DIR:-/tools/verilator}"
export VERILATOR_ROOT="${VERILATOR_ROOT:-${VERILATOR_INSTALL_DIR}}"
export VERILATOR_BIN="${VERILATOR_BIN:-${VERILATOR_INSTALL_DIR}/bin/verilator_bin}"
export SPIKE_INSTALL_DIR="${SPIKE_INSTALL_DIR:-/tools/spike}"
export SPIKE_PATH="${SPIKE_PATH:-${SPIKE_INSTALL_DIR}/bin}"

for d in "${VERILATOR_INSTALL_DIR}/bin" "${RISCV}/bin" "${SPIKE_INSTALL_DIR}/bin"; do
  if [[ -d "$d" ]]; then
    export PATH="$d:$PATH"
  fi
done

for d in "${SPIKE_INSTALL_DIR}/lib" "${RISCV}/lib"; do
  if [[ -d "$d" ]]; then
    export LIBRARY_PATH="$d${LIBRARY_PATH:+:$LIBRARY_PATH}"
    export LD_LIBRARY_PATH="$d${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
  fi
done

if [[ -d "${VERILATOR_ROOT}/include" ]]; then
  export C_INCLUDE_PATH="${VERILATOR_ROOT}/include:${VERILATOR_ROOT}/include/vltstd${C_INCLUDE_PATH:+:$C_INCLUDE_PATH}"
  export CPLUS_INCLUDE_PATH="${VERILATOR_ROOT}/include:${VERILATOR_ROOT}/include/vltstd${CPLUS_INCLUDE_PATH:+:$CPLUS_INCLUDE_PATH}"
fi
EOF

RUN grep -q "/etc/cva6_tools_path.sh" /etc/cva6_bash_env || \
    echo 'source /etc/cva6_tools_path.sh' >> /etc/cva6_bash_env



CMD ["/bin/bash"]
