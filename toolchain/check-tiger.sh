#!/bin/sh
# Fail if a Mach-O file contains anything Mac OS X 10.4's loader or a G4
# cannot handle. usage: check-tiger.sh BINARY
set -e
OTOOL=powerpc-apple-darwin8-otool
file "$1" | grep -q 'Mach-O.*ppc' || { echo "$1: not a PowerPC Mach-O"; exit 1; }
cmds=$($OTOOL -l "$1" | awk '$1 == "cmd" { print $2 }' | sort -u)
[ -n "$cmds" ] || { echo "$1: no load commands read"; exit 1; }
bad=0
for c in $cmds; do
  case $c in
    LC_SEGMENT|LC_SYMTAB|LC_DYSYMTAB|LC_LOAD_DYLINKER|LC_UNIXTHREAD|LC_LOAD_DYLIB|LC_LOAD_WEAK_DYLIB|LC_TWOLEVEL_HINTS|LC_PREBOUND_DYLIB|LC_UUID) ;;
    *) echo "$1: load command $c is newer than 10.4"; bad=1 ;;
  esac
done
[ $bad = 0 ] && echo "$1: load commands OK for 10.4"
exit $bad
