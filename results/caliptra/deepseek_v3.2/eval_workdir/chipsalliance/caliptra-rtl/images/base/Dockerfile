FROM ubuntu:22.04



USER root

ENV DEBIAN_FRONTEND=noninteractive
ENV MAMBA_ROOT_PREFIX=/opt/micromamba
ENV NUM_JOBS=4
ENV MAKEFLAGS=-j4

COPY install-verilator-version /usr/local/bin/install-verilator-version
COPY install-caliptra-riscv-toolchain /usr/local/bin/install-caliptra-riscv-toolchain

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
      autoconf \
      automake \
      bison \
      build-essential \
      ca-certificates \
      ccache \
      curl \
      file \
      flex \
      g++ \
      git \
      help2man \
      jq \
      less \
      libfl-dev \
      libfl2 \
      make \
      numactl \
      patch \
      perl \
      perl-doc \
      pkg-config \
      procps \
      python3 \
      tmux \
      wget \
      xz-utils \
      zlib1g \
      zlib1g-dev && \
    rm -rf /var/lib/apt/lists/*

RUN chmod +x /usr/local/bin/install-verilator-version \
             /usr/local/bin/install-caliptra-riscv-toolchain && \
    printf '#!/bin/bash\necho 4\n' > /usr/local/bin/nproc && \
    chmod +x /usr/local/bin/nproc

RUN curl -Ls https://micro.mamba.pm/api/micromamba/linux-64/latest | \
      tar -xvj -C /usr/local/bin --strip-components=1 bin/micromamba && \
    /usr/local/bin/micromamba create -y -n caliptra -c conda-forge python=3.10 pip pyyaml && \
    /usr/local/bin/micromamba clean --all --yes

RUN /usr/local/bin/install-verilator-version v5.044
RUN /usr/local/bin/install-caliptra-riscv-toolchain v12.1.0

RUN printf '%s\n' \
  'export MAMBA_ROOT_PREFIX=/opt/micromamba' \
  'export CALIPTRA_ROOT=/home/caliptra-rtl' \
  'export CALIPTRA_HOME=/home/caliptra-rtl' \
  'export CALIPTRA_WORKSPACE=/home' \
  'export ADAMSBRIDGE_ROOT=/home/caliptra-rtl/submodules/adams-bridge' \
  'export CALIPTRA_AXI4PC_DIR=/home/caliptra-rtl/src/integration/tb' \
  'export CALIPTRA_PRIM_ROOT=/home/caliptra-rtl/src/caliptra_prim_generic' \
  'export CALIPTRA_PRIM_MODULE_PREFIX=caliptra_prim_generic' \
  'export PKG_CONFIG_PATH=/opt/verilator/share/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}' \
  'export PATH=/opt/verilator/bin:/opt/riscv/bin:$PATH' \
  'eval "$(/usr/local/bin/micromamba shell hook --shell=bash)"' \
  'if [[ "${CONDA_DEFAULT_ENV:-}" != "caliptra" ]]; then' \
  '  micromamba activate caliptra' \
  'fi' \
  > /etc/caliptra_bash_env
ENV BASH_ENV=/etc/caliptra_bash_env
RUN echo 'source /etc/caliptra_bash_env' >> /root/.bashrc

RUN git clone https://github.com/chipsalliance/caliptra-rtl.git /home/caliptra-rtl
WORKDIR /home/caliptra-rtl
RUN git submodule update --init --recursive

RUN ln -sf /bin/bash /bin/sh



CMD ["/bin/bash"]
