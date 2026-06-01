FROM ubuntu:22.04



USER root

ENV DEBIAN_FRONTEND=noninteractive
ENV MAMBA_ROOT_PREFIX=/opt/micromamba
ENV NUM_JOBS=4
ENV MAKEFLAGS=-j4
ENV JAVA11_HOME=/usr/lib/jvm/java-11-openjdk-amd64
ENV JAVA17_HOME=/usr/lib/jvm/java-17-openjdk-amd64

COPY install-mill-version /usr/local/bin/install-mill-version
COPY mill /usr/local/bin/mill
COPY install-verilator-version /usr/local/bin/install-verilator-version
COPY install-riscv-toolchain /usr/local/bin/install-riscv-toolchain

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
      autoconf \
      automake \
      bison \
      build-essential \
      ca-certificates \
      clang \
      curl \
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
      libgoogle-perftools-dev \
      libreadline-dev \
      libsdl2-dev \
      libsqlite3-dev \
      libtool \
      make \
      ninja-build \
      openjdk-11-jdk \
      openjdk-17-jdk \
      patch \
      pkg-config \
      procps \
      python3 \
      python3-dev \
      python3-pip \
      python3-setuptools \
      python3-wheel \
      ripgrep \
      rsync \
      tmux \
      unzip \
      wget \
      xz-utils \
      zip \
      zlib1g-dev && \
    rm -rf /var/lib/apt/lists/*

RUN chmod +x /usr/local/bin/install-mill-version \
             /usr/local/bin/mill \
             /usr/local/bin/install-verilator-version \
             /usr/local/bin/install-riscv-toolchain && \
    printf '#!/bin/bash\necho 4\n' > /usr/local/bin/nproc && \
    chmod +x /usr/local/bin/nproc

RUN curl -Ls https://micro.mamba.pm/api/micromamba/linux-64/latest | \
      tar -xvj -C /usr/local/bin --strip-components=1 bin/micromamba && \
    /usr/local/bin/micromamba create -y -n xiangshan -c conda-forge python=3.10 pip pyyaml && \
    /usr/local/bin/micromamba clean --all --yes

RUN printf '%s\n' \
  'export MAMBA_ROOT_PREFIX=/opt/micromamba' \
  'export JAVA11_HOME=/usr/lib/jvm/java-11-openjdk-amd64' \
  'export JAVA17_HOME=/usr/lib/jvm/java-17-openjdk-amd64' \
  'eval "$(/usr/local/bin/micromamba shell hook --shell=bash)"' \
  'if [[ "${CONDA_DEFAULT_ENV:-}" != "xiangshan" ]]; then' \
  '  micromamba activate xiangshan' \
  'fi' \
  'export PATH=/tools/bin:/tools/mill/bin:$PATH' \
  'if [[ -f /etc/xiangshan_tools_path.sh ]]; then' \
  '  source /etc/xiangshan_tools_path.sh' \
  'fi' \
  > /etc/xiangshan_bash_env
ENV BASH_ENV=/etc/xiangshan_bash_env
RUN echo 'source /etc/xiangshan_bash_env' >> /root/.bashrc

RUN mkdir -p /tools/bin /tools/mill/bin /tools/nemu-shim/build && \
    /usr/local/bin/install-mill-version 0.7.4 && \
    /usr/local/bin/install-mill-version 0.9.6 && \
    /usr/local/bin/install-mill-version 0.9.8 && \
    /usr/local/bin/install-mill-version 0.11.1 && \
    /usr/local/bin/install-mill-version 0.11.7 && \
    /usr/local/bin/install-mill-version 0.11.8 && \
    /usr/local/bin/install-mill-version 0.12.3 && \
    /usr/local/bin/install-mill-version 0.12.15 && \
    /usr/local/bin/install-mill-version 1.0.4 && \
    /usr/local/bin/install-riscv-toolchain /tools/riscv && \
    curl -fLs -o /tmp/verilator-v4.210.tar.gz https://storage.googleapis.com/verilator-builds/verilator-v4.210.tar.gz && \
    tar -C /tools -xzf /tmp/verilator-v4.210.tar.gz && \
    ln -sfn /tools/v4.210 /tools/verilator-v4.210 && \
    ln -sfn /tools/verilator-v4.210 /tools/verilator && \
    if [ -d /tools/verilator-v4.210/share/verilator/bin ]; then \
      mkdir -p /tools/verilator-v4.210/bin; \
      for helper in /tools/verilator-v4.210/share/verilator/bin/*; do \
        [ -e "$helper" ] || continue; \
        helper_name="$(basename "$helper")"; \
        if [ ! -e "/tools/verilator-v4.210/bin/$helper_name" ]; then \
          ln -sfn "$helper" "/tools/verilator-v4.210/bin/$helper_name"; \
        fi; \
      done; \
    fi && \
    if [ -d /tools/verilator/share/verilator/include ]; then \
      ln -sfn /tools/verilator/share/verilator/include /tools/verilator/include; \
    fi && \
    if [ -f /tools/verilator/share/verilator/include/verilated.cpp ] && ! grep -q '^#include <limits>$' /tools/verilator/share/verilator/include/verilated.cpp; then \
      sed -i '/^#include <sstream>$/a #include <limits>' /tools/verilator/share/verilator/include/verilated.cpp || true; \
    fi && \
    rm -f /tmp/verilator-v4.210.tar.gz

RUN /usr/local/bin/install-verilator-version 5.008 /tools/verilator-v5.008

RUN printf '%s\n' \
  'export NUM_JOBS="${NUM_JOBS:-4}"' \
  'export MAKEFLAGS="-j${NUM_JOBS}"' \
  'export NOOP_HOME=/home/xiangshan' \
  'export XIANGSHAN_HOME=/home/xiangshan' \
  'export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"' \
  'export MILL_VERSION="${MILL_VERSION:-0.12.15}"' \
  'export RISCV_HOME="${RISCV_HOME:-/tools/riscv}"' \
  'export NEMU_HOME="${NEMU_HOME:-/tools/nemu-shim}"' \
  'export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"' \
  'export VERILATOR_BIN="${VERILATOR_BIN:-verilator_bin}"' \
  'for d in /tools/bin /tools/mill/bin "${VERILATOR_ROOT}/bin" "${RISCV_HOME}/bin"; do' \
  '  if [[ -d "$d" ]]; then' \
  '    export PATH="$d:$PATH"' \
  '  fi' \
  'done' \
  'if [[ -d "${RISCV_HOME}/lib" ]]; then' \
  '  export LIBRARY_PATH="${RISCV_HOME}/lib${LIBRARY_PATH:+:$LIBRARY_PATH}"' \
  '  export LD_LIBRARY_PATH="${RISCV_HOME}/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"' \
  'fi' \
  'if [[ -d "${VERILATOR_ROOT}/include" ]]; then' \
  '  export C_INCLUDE_PATH="${VERILATOR_ROOT}/include:${VERILATOR_ROOT}/include/vltstd${C_INCLUDE_PATH:+:$C_INCLUDE_PATH}"' \
  '  export CPLUS_INCLUDE_PATH="${VERILATOR_ROOT}/include:${VERILATOR_ROOT}/include/vltstd${CPLUS_INCLUDE_PATH:+:$CPLUS_INCLUDE_PATH}"' \
  'fi' \
  > /etc/xiangshan_tools_path.sh
RUN grep -q "/etc/xiangshan_tools_path.sh" /etc/xiangshan_bash_env || \
    echo 'source /etc/xiangshan_tools_path.sh' >> /etc/xiangshan_bash_env

RUN git clone https://github.com/OpenXiangShan/XiangShan.git /home/xiangshan
WORKDIR /home/xiangshan
RUN git config --global --add safe.directory /home/xiangshan

RUN ln -sf /bin/bash /bin/sh



CMD ["/bin/bash"]
