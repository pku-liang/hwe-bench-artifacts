FROM ubuntu:22.04



USER root

# Avoid any interactive prompts during apt installs
ENV DEBIAN_FRONTEND=noninteractive

# Install base OS packages (toolchains installed later in prepare.sh)
# Includes packages needed by CLI agents (Claude Code, Codex CLI) when
# dynamically installed via Harbor — see terminal-bench-2-verified fixes.
RUN apt-get update &&     apt-get install -y --no-install-recommends       autoconf       bison       build-essential       ca-certificates       clang-format       curl       device-tree-compiler       flex       git       libcairo2-dev       libelf-dev       python3       python3-dev       python3-pip       python3-setuptools       python3-wheel       python3-yaml       srecord       tar       wget       xz-utils       bzip2       procps       file       jq       less       lsof       tmux &&     rm -rf /var/lib/apt/lists/*

# Prevent nproc from returning host CPU count inside containers.
# Without this, make -j$(nproc) on a 256-core host causes OOM.
# See: terminal-bench-2-verified (zai-org) caffe-cifar-10 fix.
RUN printf '#!/bin/bash\necho 4\n' > /usr/local/bin/nproc &&     chmod +x /usr/local/bin/nproc

# Install micromamba (pinned-ish: latest) and create an env for ibex workflows
ENV MAMBA_ROOT_PREFIX=/opt/micromamba
RUN curl -Ls https://micro.mamba.pm/api/micromamba/linux-64/latest |       tar -xvj -C /usr/local/bin --strip-components=1 bin/micromamba &&     /usr/local/bin/micromamba create -y -n ibex python=3.10 pip &&     /usr/local/bin/micromamba clean --all --yes

# Auto-activate micromamba env for both interactive and non-interactive bash.
# NOTE: Avoid multi-line heredocs here to keep compatibility with legacy docker builders.
RUN printf '%s\n' \
  'export MAMBA_ROOT_PREFIX=/opt/micromamba' \
  'eval "$(/usr/local/bin/micromamba shell hook --shell=bash)"' \
  'if [[ "${CONDA_DEFAULT_ENV:-}" != "ibex" ]]; then' \
  '  micromamba activate ibex' \
  'fi' \
  > /etc/ibex_bash_env
ENV BASH_ENV=/etc/ibex_bash_env
RUN echo 'source /etc/ibex_bash_env' >> /root/.bashrc

# Clone ibex repository (full history; checked out/truncated in prepare.sh)
RUN git clone https://github.com/lowRISC/ibex.git /home/ibex
WORKDIR /home/ibex

# Set bash as default shell
RUN ln -sf /bin/bash /bin/sh



CMD ["/bin/bash"]
