FROM ubuntu:22.04



USER root

ENV DEBIAN_FRONTEND=noninteractive
ENV MAMBA_ROOT_PREFIX=/opt/micromamba
ENV NUM_JOBS=4
ENV MAKEFLAGS=-j4
ENV JAVA8_HOME=/opt/jdk8
ENV JAVA11_HOME=/usr/lib/jvm/java-11-openjdk-amd64
ENV JAVA17_HOME=/usr/lib/jvm/java-17-openjdk-amd64
ENV COURSIER_CACHE=/tools/coursier
ENV SBT_BOOT_DIR=/tools/sbt/boot
ENV SBT_GLOBAL_BASE=/tools/sbt/global
ENV SBT_IVY_HOME=/tools/sbt/ivy

COPY sbt /usr/local/bin/sbt
COPY install-verilator-version /usr/local/bin/install-verilator-version
COPY install-riscv-toolchain /usr/local/bin/install-riscv-toolchain

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
      autoconf \
      automake \
      autotools-dev \
      bison \
      build-essential \
      ca-certificates \
      curl \
      device-tree-compiler \
      file \
      flex \
      g++ \
      gawk \
      git \
      gnupg \
      gperf \
      help2man \
      jq \
      less \
      libelf-dev \
      libfl-dev \
      libfl2 \
      libgmp-dev \
      libgoogle-perftools-dev \
      libmpc-dev \
      libmpfr-dev \
      libreadline-dev \
      libtool \
      libusb-1.0-0-dev \
      make \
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
      rsync \
      software-properties-common \
      texinfo \
      tmux \
      unzip \
      wget \
      xz-utils \
      zip \
      zlib1g-dev && \
    rm -rf /var/lib/apt/lists/*

RUN chmod +x /usr/local/bin/sbt \
             /usr/local/bin/install-verilator-version \
             /usr/local/bin/install-riscv-toolchain && \
    printf '#!/bin/bash\necho 4\n' > /usr/local/bin/nproc && \
    chmod +x /usr/local/bin/nproc

RUN curl -fLs -o /tmp/jdk8.tar.gz \
      https://github.com/adoptium/temurin8-binaries/releases/download/jdk8u462-b08/OpenJDK8U-jdk_x64_linux_hotspot_8u462b08.tar.gz && \
    mkdir -p /opt/jdk8 && \
    tar -C /opt/jdk8 --strip-components=1 -xzf /tmp/jdk8.tar.gz && \
    rm -f /tmp/jdk8.tar.gz

RUN curl -fLs -o /tmp/sbt.tgz \
      https://github.com/sbt/sbt/releases/download/v1.10.7/sbt-1.10.7.tgz && \
    mkdir -p /opt && \
    tar -C /opt -xzf /tmp/sbt.tgz && \
    mv /opt/sbt /opt/sbt-1.10.7 && \
    ln -sfn /opt/sbt-1.10.7 /opt/sbt-current && \
    ln -sfn /opt/sbt-current/bin/sbt /usr/local/bin/sbt-system && \
    rm -f /tmp/sbt.tgz

RUN curl -Ls https://micro.mamba.pm/api/micromamba/linux-64/latest | \
      tar -xvj -C /usr/local/bin --strip-components=1 bin/micromamba && \
    /usr/local/bin/micromamba create -y -n rocketchip -c conda-forge python=3.10 pip pyyaml && \
    /usr/local/bin/micromamba clean --all --yes

RUN printf '%s\n' \
  'export MAMBA_ROOT_PREFIX=/opt/micromamba' \
  'export JAVA8_HOME=/opt/jdk8' \
  'export JAVA11_HOME=/usr/lib/jvm/java-11-openjdk-amd64' \
  'export JAVA17_HOME=/usr/lib/jvm/java-17-openjdk-amd64' \
  'eval "$(/usr/local/bin/micromamba shell hook --shell=bash)"' \
  'if [[ "${CONDA_DEFAULT_ENV:-}" != "rocketchip" ]]; then' \
  '  micromamba activate rocketchip' \
  'fi' \
  'if [[ -f /etc/rocket_chip_tools_path.sh ]]; then' \
  '  source /etc/rocket_chip_tools_path.sh' \
  'fi' \
  > /etc/rocket_chip_bash_env
ENV BASH_ENV=/etc/rocket_chip_bash_env
RUN echo 'source /etc/rocket_chip_bash_env' >> /root/.bashrc

RUN mkdir -p /tools/bin /tools/coursier /tools/sbt/boot /tools/sbt/global /tools/sbt/ivy && \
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

RUN printf '%s\n' \
  'export NUM_JOBS="${NUM_JOBS:-4}"' \
  'export MAKEFLAGS="-j${NUM_JOBS}"' \
  'export ROCKETCHIP_HOME=/home/rocket-chip' \
  'export JAVA8_HOME=/opt/jdk8' \
  'export JAVA11_HOME=/usr/lib/jvm/java-11-openjdk-amd64' \
  'export JAVA17_HOME=/usr/lib/jvm/java-17-openjdk-amd64' \
  'export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"' \
  'export RISCV="${RISCV:-/tools/riscv}"' \
  'export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"' \
  'export VERILATOR_BIN="${VERILATOR_BIN:-verilator_bin}"' \
  'export COURSIER_CACHE="${COURSIER_CACHE:-/tools/coursier}"' \
  'export SBT_BOOT_DIR="${SBT_BOOT_DIR:-/tools/sbt/boot}"' \
  'export SBT_GLOBAL_BASE="${SBT_GLOBAL_BASE:-/tools/sbt/global}"' \
  'export SBT_IVY_HOME="${SBT_IVY_HOME:-/tools/sbt/ivy}"' \
  'for d in /tools/bin /tools/verilator/bin /tools/riscv/bin /opt/sbt-current/bin; do' \
  '  if [[ -d "$d" ]]; then' \
  '    export PATH="$d:$PATH"' \
  '  fi' \
  'done' \
  'if [[ -d "${RISCV}/lib" ]]; then' \
  '  export LIBRARY_PATH="${RISCV}/lib${LIBRARY_PATH:+:$LIBRARY_PATH}"' \
  '  export LD_LIBRARY_PATH="${RISCV}/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"' \
  'fi' \
  'if [[ -d "${VERILATOR_ROOT}/include" ]]; then' \
  '  export C_INCLUDE_PATH="${VERILATOR_ROOT}/include:${VERILATOR_ROOT}/include/vltstd${C_INCLUDE_PATH:+:$C_INCLUDE_PATH}"' \
  '  export CPLUS_INCLUDE_PATH="${VERILATOR_ROOT}/include:${VERILATOR_ROOT}/include/vltstd${CPLUS_INCLUDE_PATH:+:$CPLUS_INCLUDE_PATH}"' \
  'fi' \
  > /etc/rocket_chip_tools_path.sh
RUN grep -q "/etc/rocket_chip_tools_path.sh" /etc/rocket_chip_bash_env || \
    echo 'source /etc/rocket_chip_tools_path.sh' >> /etc/rocket_chip_bash_env

RUN git clone https://github.com/chipsalliance/rocket-chip.git /home/rocket-chip
WORKDIR /home/rocket-chip
RUN git config --global --add safe.directory /home/rocket-chip

RUN ln -sf /bin/bash /bin/sh



CMD ["/bin/bash"]
