#!/bin/bash
# Two ld64 fixes needed to link against the 10.4u SDK's ppc crt1.o, which has
# several stub sections and is compiled with -mlong-branch. A separate step
# from the osxcross build so that changing it does not rebuild GCC.
set -ex
export PATH=/opt/osxcross/target/bin:$PATH
cd /opt/osxcross/build/cctools*/cctools
P=ld64/src/ld/parsers/macho_relocatable_file.cpp
S=ld64/src/ld/passes/stubs/stubs.cpp

# 1. ld64 tracks only the first S_SYMBOL_STUBS section of an object. crt1.o has
#    two empty ones before the real one ("sectionForNum(4) section number not
#    for any section"). Skip empty ones.
perl -0pi -e 's/(case S_SYMBOL_STUBS:\n)(\s*if \( _stubsSectionNum == 0 \))/$1\t\t\t\tif ( sect->size() == 0 )\n\t\t\t\t\tbreak;\n$2/ or die "patch 1 did not apply"' $P

# 2. Long-branch code loads a stub's absolute address with lis/ori instead of
#    branching to it ("half word text relocs not supported in __start"). Point
#    those halves at the linker's stub, as is already done for bl. Compiled
#    code reaches dylib data through non-lazy pointers, never this way.
perl -0pi -e 's/(\n\t\t\tdefault:\n)(\t\t\t\tif \( target->contentType\(\) == ld::Atom::typeResolver \))/$1 . q{				if ( (fixup->kind == ld::Fixup::kindSetTargetAddress) && (target != NULL)
					&& (target->definition() == ld::Atom::definitionProxy) ) {
					const ld::Fixup* store = fixup;
					while ( !store->lastInCluster() )
						++store;
					switch ( store->kind ) {
						case ld::Fixup::kindStorePPCAbsLow14:
						case ld::Fixup::kindStorePPCAbsLow16:
						case ld::Fixup::kindStorePPCAbsHigh16:
						case ld::Fixup::kindStorePPCAbsHigh16AddLow:
							return target;
						default:
							break;
					}
				}
} . $2/e or die "patch 2 did not apply"' $S

make -C ld64 -j"$(nproc)"
make -C ld64 install
