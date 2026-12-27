# PowerPC Mac OS X 10.4 cross toolchain:
#   osxcross ppc-test (cctools as/ar/lipo + ld64) and Apple GCC 4.2.1 (C, ObjC).
# Ubuntu 16.04 is the host the ppc-test branch was documented on.
FROM ubuntu:16.04 AS build
RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential clang llvm-dev perl python wget ca-certificates xz-utils \
      bzip2 patch file git autoconf automake libtool bison flex gperf m4 texinfo \
      libxml2-dev uuid-dev libssl-dev zlib1g-dev && rm -rf /var/lib/apt/lists/*

COPY tarballs/osxcross-ppc-test.tar.gz tarballs/MacOSX10.4u.sdk.tar.xz /src/
RUN mkdir -p /opt/osxcross && \
    tar xzf /src/osxcross-ppc-test.tar.gz --strip-components=1 -C /opt/osxcross && \
    mv /src/MacOSX10.4u.sdk.tar.xz /opt/osxcross/tarballs/ && \
    cd /opt/osxcross && \
    UNATTENDED=1 SDK_VERSION=10.4u OSX_VERSION_MIN=10.4 ./build.sh

COPY tarballs/gcc-5575.11.tar.gz build-gcc.sh /src/
RUN /src/build-gcc.sh
COPY install-gcc.sh /src/
RUN /src/install-gcc.sh

COPY patch-ld64.sh /src/
RUN /src/patch-ld64.sh

# Disk images: libdmg-hfsplus fills an HFS+ volume and packs it, without mounting.
FROM ubuntu:16.04 AS dmg
RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential cmake zlib1g-dev libbz2-dev && rm -rf /var/lib/apt/lists/*
COPY tarballs/libdmg-hfsplus.tar.gz /src/
RUN mkdir /src/dmg /build && tar xzf /src/libdmg-hfsplus.tar.gz --strip-components=1 -C /src/dmg && \
    cd /build && cmake /src/dmg && make

FROM ubuntu:16.04
RUN apt-get update && apt-get install -y --no-install-recommends \
      make file libstdc++6 libllvm3.8 libuuid1 libssl1.0.0 zlib1g hfsprogs && \
    rm -rf /var/lib/apt/lists/*
COPY --from=build /opt/osxcross/target /opt/osxcross/target
# ld64 is linked against libLTO; copying it avoids installing all of llvm-dev.
COPY --from=build /usr/lib/llvm-3.8/lib/libLTO.so /usr/lib/x86_64-linux-gnu/libLTO.so
COPY --from=dmg /build/hfs/hfsplus /build/dmg/dmg /usr/local/bin/
ENV PATH=/opt/osxcross/target/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
WORKDIR /work
