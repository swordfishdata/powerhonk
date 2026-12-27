#!/bin/sh
# Download the pinned toolchain inputs. They are not committed: the SDK is
# Apple's, and the rest is large.
set -e
cd "$(dirname "$0")"
mkdir -p tarballs
get() { [ -f "tarballs/$1" ] || { curl -fL -o "tarballs/$1.part" "$2" && mv "tarballs/$1.part" "tarballs/$1"; }; }
get MacOSX10.4u.sdk.tar.xz https://github.com/phracker/MacOSX-SDKs/releases/download/11.3/MacOSX10.4u.sdk.tar.xz
get gcc-5575.11.tar.gz https://github.com/apple-oss-distributions/gcc/archive/refs/tags/gcc-5575.11.tar.gz
get osxcross-ppc-test.tar.gz https://github.com/tpoechtrager/osxcross/archive/af8300c6b3e099c91970a8d2d0f3bffe703f2421.tar.gz
get libdmg-hfsplus.tar.gz https://github.com/planetbeing/libdmg-hfsplus/archive/7ac55ec64c96f7800d9818ce64c79670e7f02b67.tar.gz
cd tarballs && sha256sum -c ../SHA256SUMS
