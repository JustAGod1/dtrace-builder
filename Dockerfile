# syntax=docker/dockerfile:1

FROM debian:11 AS builder

ARG DEBIAN_FRONTEND=noninteractive

ARG BINUTILS_SOURCE_DEB_URL=https://deb.debian.org/debian/pool/main/b/binutils/binutils-source_2.44-3_all.deb
ARG BINUTILS_BPF_WRAPPER_URL=https://deb.debian.org/debian/pool/main/b/binutils-bpf/binutils-bpf_20.tar.xz
ARG GCC_SOURCE_DEB_URL=https://deb.debian.org/debian/pool/main/g/gcc-14/gcc-14-source_14.2.0-19_all.deb
ARG GCC_BPF_WRAPPER_URL=https://deb.debian.org/debian/pool/main/g/gcc-bpf/gcc-bpf_17.tar.xz
ARG BINUTILS_NATIVE_PREFIX=/opt/binutils-native

ARG DTRACE_REPO=https://github.com/oracle/dtrace.git
ARG DTRACE_REF=2.0.6
ARG LIBBPF_REF=v1.4.0
ARG DTRACE_PREFIX=/opt/dtrace

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
    autoconf \
    autoconf2.69 \
    bison \
    binutils-dev \
    build-essential \
    ca-certificates \
    curl \
    debhelper \
    dejagnu \
    dpkg-dev \
    file \
    flex \
    gawk \
    gettext \
    git \
    libarchive-dev \
    libc6-dev \
    libc6-dev-i386 \
    libdw-dev \
    libelf-dev \
    libfuse3-dev \
    libjansson-dev \
    libisl-dev \
    libgmp-dev \
    libmpc-dev \
    libmpfr-dev \
    libpcap-dev \
    libpfm4-dev \
    libssl-dev \
    libtool \
    libzstd-dev \
    locales \
    lsb-release \
    m4 \
    patchelf \
    patchutils \
    pkgconf \
    quilt \
    python3 \
    sharutils \
    systemtap-sdt-dev \
    texinfo \
    time \
    xz-utils \
    zlib1g-dev \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /tmp/toolchain

RUN curl -fsSLO "${BINUTILS_SOURCE_DEB_URL}" \
 && curl -fsSLO "${BINUTILS_BPF_WRAPPER_URL}" \
 && curl -fsSLO "${GCC_SOURCE_DEB_URL}" \
 && curl -fsSLO "${GCC_BPF_WRAPPER_URL}" \
 && dpkg -i "$(basename "${BINUTILS_SOURCE_DEB_URL}")" \
 && dpkg -i "$(basename "${GCC_SOURCE_DEB_URL}")" \
 && tar -xf "$(basename "${BINUTILS_BPF_WRAPPER_URL}")" \
 && cd binutils-bpf \
 && DEB_BUILD_OPTIONS="parallel=$(nproc)" debian/rules binary \
 && dpkg -i ../binutils-bpf_*.deb \
 && cd /tmp/toolchain \
 && tar -xf "$(basename "${GCC_BPF_WRAPPER_URL}")" \
 && cd gcc-bpf \
 && DEB_BUILD_OPTIONS="parallel=$(nproc)" debian/rules binary \
 && dpkg -i ../gcc-bpf_*.deb

RUN mkdir -p /usr/include/bpf \
 && for hdr in bpf_helper_defs.h bpf_helpers.h bpf_endian.h bpf_tracing.h; do \
      curl -fsSL "https://raw.githubusercontent.com/libbpf/libbpf/${LIBBPF_REF}/src/${hdr}" \
        -o "/usr/include/bpf/${hdr}"; \
    done

RUN mkdir -p /tmp/native-binutils \
 && cd /tmp/native-binutils \
 && tar -xf /usr/src/binutils/binutils-2.44.tar.xz \
 && mkdir build \
 && cd build \
 && ../binutils-2.44/configure \
      --prefix="${BINUTILS_NATIVE_PREFIX}" \
      --disable-binutils \
      --disable-gas \
      --disable-gdb \
      --disable-gdbserver \
      --disable-gold \
      --disable-gprof \
      --disable-gprofng \
      --disable-ld \
      --disable-nls \
      --disable-sim \
      --disable-werror \
      --enable-install-libbfd \
      --enable-shared \
      --with-system-zlib \
 && make -j"$(nproc)" \
 && make install \
 && make install-opcodes \
 && install -Dm644 ../binutils-2.44/include/ctf-api.h \
      "${BINUTILS_NATIVE_PREFIX}/include/ctf-api.h"

WORKDIR /src

RUN git clone "${DTRACE_REPO}" dtrace \
 && git -C dtrace checkout "${DTRACE_REF}"

WORKDIR /src/dtrace

RUN export CPATH="${BINUTILS_NATIVE_PREFIX}/include" \
 && export LIBRARY_PATH="${BINUTILS_NATIVE_PREFIX}/lib" \
 && export LD_LIBRARY_PATH="${BINUTILS_NATIVE_PREFIX}/lib" \
 && ./configure \
      --prefix="${DTRACE_PREFIX}" \
      --bindir="${DTRACE_PREFIX}/bin" \
      --sbindir="${DTRACE_PREFIX}/bin" \
      --libdir="${DTRACE_PREFIX}/lib" \
      --with-systemd=no \
 && mkdir -p build \
 && for pattern in libctf*.so* libbfd*.so* libopcodes*.so* libsframe*.so*; do \
      for lib in "${BINUTILS_NATIVE_PREFIX}/lib"/${pattern}; do \
        [ -e "${lib}" ] || continue; \
        ln -sf "${lib}" "build/$(basename "${lib}")"; \
      done; \
    done \
 && make -j"$(nproc)" \
      BPFC="bpf-gcc" \
      BPFLD="bpf-ld" \
 && make install \
      DESTDIR=/opt/stage \
      BPFC="bpf-gcc" \
      BPFLD="bpf-ld"

RUN mkdir -p /opt/artifacts/bin /opt/artifacts/lib /opt/artifacts/lib/dtrace \
 && cp -a "/opt/stage/${DTRACE_PREFIX}/bin/dtrace" /opt/artifacts/bin/dtrace \
 && cp -a /opt/stage/${DTRACE_PREFIX}/lib/libdtrace*.so* /opt/artifacts/lib/ \
 && cp -a /opt/stage/${DTRACE_PREFIX}/lib/dtrace/. /opt/artifacts/lib/dtrace/ \
 && for pattern in libctf*.so* libbfd*.so* libopcodes*.so* libsframe*.so*; do \
      for lib in "${BINUTILS_NATIVE_PREFIX}/lib"/${pattern}; do \
        [ -e "${lib}" ] || continue; \
        cp -a "${lib}" /opt/artifacts/lib/; \
      done; \
    done \
 && for pattern in libpcap.so* libpfm.so*; do \
      for lib in /usr/lib/x86_64-linux-gnu/${pattern}; do \
        [ -e "${lib}" ] || continue; \
        cp -a "${lib}" /opt/artifacts/lib/; \
      done; \
    done \
 && printf '%s\n' \
      '#!/usr/bin/env bash' \
      'set -euo pipefail' \
      '' \
      'source_path="${BASH_SOURCE[0]}"' \
      'while [[ -L "${source_path}" ]]; do' \
      '    source_dir="$(cd -P "$(dirname "${source_path}")" && pwd)"' \
      '    target_path="$(readlink "${source_path}")"' \
      '    if [[ "${target_path}" != /* ]]; then' \
      '        source_path="${source_dir}/${target_path}"' \
      '    else' \
      '        source_path="${target_path}"' \
      '    fi' \
      'done' \
      '' \
      'bundle_dir="$(cd -P "$(dirname "${source_path}")" && pwd)"' \
      '' \
      'export LD_LIBRARY_PATH="${bundle_dir}/lib${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"' \
      'export DTRACE_OPT_SYSLIBDIR="${bundle_dir}/lib/dtrace"' \
      '' \
      'exec "${bundle_dir}/bin/dtrace" "$@"' \
      > /opt/artifacts/dtrace \
 && chmod 755 /opt/artifacts/dtrace \
 && patchelf --set-rpath '$ORIGIN/../lib' /opt/artifacts/bin/dtrace \
 && find /opt/artifacts/lib -maxdepth 1 -type f -name '*.so*' -exec patchelf --set-rpath '$ORIGIN' {} + \
 && ldd /opt/artifacts/bin/dtrace > /opt/artifacts/ldd.txt \
 && objdump -p /opt/artifacts/bin/dtrace | awk '/NEEDED/ {print $2}' | sort -u > /opt/artifacts/runtime-deps.txt \
 && printf 'dtrace_repo=%s\n' "${DTRACE_REPO}" > /opt/artifacts/build-meta.txt \
 && printf 'dtrace_ref=%s\n' "${DTRACE_REF}" >> /opt/artifacts/build-meta.txt \
 && printf 'dtrace_commit=%s\n' "$(git rev-parse HEAD)" >> /opt/artifacts/build-meta.txt \
 && printf 'base_image=%s\n' 'debian:11' >> /opt/artifacts/build-meta.txt \
 && printf 'binutils_source_deb=%s\n' "${BINUTILS_SOURCE_DEB_URL}" >> /opt/artifacts/build-meta.txt \
 && printf 'binutils_bpf_wrapper=%s\n' "${BINUTILS_BPF_WRAPPER_URL}" >> /opt/artifacts/build-meta.txt \
 && printf 'binutils_native_prefix=%s\n' "${BINUTILS_NATIVE_PREFIX}" >> /opt/artifacts/build-meta.txt \
 && printf 'gcc_source_deb=%s\n' "${GCC_SOURCE_DEB_URL}" >> /opt/artifacts/build-meta.txt \
 && printf 'gcc_bpf_wrapper=%s\n' "${GCC_BPF_WRAPPER_URL}" >> /opt/artifacts/build-meta.txt \
 && printf 'libbpf_ref=%s\n' "${LIBBPF_REF}" >> /opt/artifacts/build-meta.txt \
 && printf 'bpfc=%s\n' 'bpf-gcc' >> /opt/artifacts/build-meta.txt \
 && printf 'bpfld=%s\n' 'bpf-ld' >> /opt/artifacts/build-meta.txt \
 && printf 'artifact_layout=%s\n' 'bin+lib+dlibs' >> /opt/artifacts/build-meta.txt

FROM scratch AS artifacts

COPY --from=builder /opt/artifacts/ /
