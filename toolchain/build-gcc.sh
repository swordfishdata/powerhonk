#!/bin/bash
# Build Apple GCC 4.2.1 (5575.11) as a Linux -> powerpc-apple-darwin8 cross
# compiler. Only the compiler proper is built; libgcc and crt3.o are Apple's
# own binaries, taken from the 10.4u SDK.
set -ex
T=powerpc-apple-darwin8
P=/opt/osxcross/target
SDK=$P/SDK/MacOSX10.4u.sdk
export PATH=$P/bin:$PATH

mkdir -p /src/gcc /src/gcc-build
tar xzf /src/gcc-5575.11.tar.gz --strip-components=1 -C /src/gcc
cd /src/gcc-build
CC="gcc -std=gnu89" CFLAGS="-O2 -w" MAKEINFO=missing /src/gcc/configure \
  --target=$T --prefix=$P --with-sysroot=$SDK \
  --with-as=$P/bin/$T-as --with-ld=$P/bin/$T-ld \
  --enable-languages=c,objc --enable-checking=release \
  --disable-nls --disable-multilib --disable-shared --disable-bootstrap
make -j"$(nproc)" configure-gcc all-libiberty all-build-libiberty all-libcpp all-libdecnumber all-intl
make -C gcc -j"$(nproc)" xgcc cpp cc1 cc1obj collect2
