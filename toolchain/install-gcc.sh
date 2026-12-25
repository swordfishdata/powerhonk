#!/bin/bash
# Install the GCC built by build-gcc.sh, plus Apple's libgcc from the SDK.
# Done by hand: "make install" would insist on building libgcc and on running
# fixincludes over the SDK.
set -ex
T=powerpc-apple-darwin8
P=/opt/osxcross/target
SDK=$P/SDK/MacOSX10.4u.sdk
cd /src/gcc-build
L=$P/lib/gcc/$T/4.2.1
X=$P/libexec/gcc/$T/4.2.1
G=/src/gcc/gcc
mkdir -p "$L/include" "$X"
install -s gcc/cc1 gcc/cc1obj gcc/collect2 "$X/"
install -s gcc/xgcc "$P/bin/$T-gcc"
cp $G/ginclude/{stddef,stdarg,stdbool,float,iso646,varargs}.h "$L/include/"
cp $G/config/rs6000/altivec.h "$L/include/"
cat $G/limitx.h $G/glimits.h $G/limity.h > "$L/include/limits.h"
cp $G/gsyslimits.h "$L/include/syslimits.h"
cp "$SDK"/usr/lib/gcc/powerpc-apple-darwin10/4.0.1/*.[ao] "$L/"
# This GCC looks for its private headers under the sysroot, and ld64 prefers
# <syslibroot>/<-L path> whenever that exists, so expose the whole directory
# there (headers and libgcc.a), not just include/.
mkdir -p "$(dirname "$SDK$L")"
ln -s "$L" "$SDK$L"
