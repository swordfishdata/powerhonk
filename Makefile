# Run on Linux:  make toolchain   (once)
#                make             (build/PowerHonk.app, a .tar.gz and a .dmg of it)
IMAGE := powerhonk-toolchain
DOCKER_RUN = docker run --rm -u $(shell id -u):$(shell id -g) -v "$(CURDIR)":/work $(IMAGE)

CC      := powerpc-apple-darwin8-gcc
CFLAGS  := -std=gnu99 -O2 -g0 -Wall -Wextra -Wno-unused-parameter \
           -mcpu=7450 -mmacosx-version-min=10.4 -mdynamic-no-pic
# Leave out load commands that postdate 10.4.
LDFLAGS := -Wl,-no_version_load_command -Wl,-no_function_starts -Wl,-no_data_in_code_info
APP     := build/PowerHonk.app
BIN     := $(APP)/Contents/MacOS/PowerHonk

VERSION := $(shell sed -n '/CFBundleShortVersionString/{n;s/.*<string>\(.*\)<.*/\1/p;}' app/Info.plist)
DMG     := build/PowerHonk-$(VERSION).dmg

.PHONY: all app dmg tone tools test toolchain clean
all:
	$(DOCKER_RUN) make app dmg tone tools

# Runs inside the container.
app: $(BIN) $(APP)/Contents/Info.plist $(APP)/Contents/Resources/PowerHonk.icns \
     $(APP)/Contents/Resources/Credits.rtf
	toolchain/check-tiger.sh $(BIN)
	tar -C build --owner=0 --group=0 --format=ustar -czf build/PowerHonk.tar.gz PowerHonk.app

CORE    := core/ph_http.c core/ph_json.c core/ph_md5.c core/ph_subsonic.c
PLAYER  := $(CORE) core/ph_decoder.c core/ph_player.c
THIRD   := $(wildcard third_party/*.h)
CORE_H  := $(wildcard core/*.h)

APPSRC  := $(wildcard app/*.m) app/ph_audio.c $(PLAYER) core/ph_queue.c
$(BIN): $(APPSRC) $(wildcard app/*.h) $(CORE_H) $(THIRD) Makefile
	mkdir -p $(@D)
	$(CC) $(CFLAGS) -O3 $(LDFLAGS) -o $@ $(APPSRC) -framework Cocoa -framework Carbon \
	  -framework AudioUnit -framework CoreAudio -framework CoreServices -framework Security

$(APP)/Contents/Info.plist: app/Info.plist
	mkdir -p $(@D)
	cp $< $@

$(APP)/Contents/Resources/PowerHonk.icns: app/icon/PowerHonk.icns
	mkdir -p $(@D)
	cp $< $@

$(APP)/Contents/Resources/Credits.rtf: app/Credits.rtf
	mkdir -p $(@D)
	cp $< $@

dmg: app
	toolchain/make-dmg.sh $(APP) LICENSE $(DMG)

# Audio check to run by hand on the iMac.
tone: build/ph-tone
build/ph-tone: tests/tone.c Makefile
	mkdir -p $(@D)
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ tests/tone.c -framework AudioUnit -framework CoreServices
	toolchain/check-tiger.sh $@

# Core programs for the iMac: the test suite and a library lister.
tools: build/ph-test build/ph-ls build/ph-bench build/ph-bench-exact build/ph-play
build/ph-test: tests/test_core.c core/ph_queue.c $(CORE) $(CORE_H) Makefile
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ tests/test_core.c $(CORE) core/ph_queue.c
	toolchain/check-tiger.sh $@
build/ph-ls: tools/ph-ls.c $(CORE) $(CORE_H) Makefile
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ tools/ph-ls.c $(CORE)
	toolchain/check-tiger.sh $@
build/ph-bench: tools/ph-bench.c $(THIRD) $(CORE) $(CORE_H) Makefile
	$(CC) $(CFLAGS) -O3 $(LDFLAGS) -o $@ tools/ph-bench.c $(CORE)
	toolchain/check-tiger.sh $@
# Rounds like a plain C build, so MP3 checksums can be compared with Linux.
build/ph-bench-exact: tools/ph-bench.c $(THIRD) $(CORE) $(CORE_H) Makefile
	$(CC) $(CFLAGS) -O3 -mno-fused-madd $(LDFLAGS) -o $@ tools/ph-bench.c $(CORE)
	toolchain/check-tiger.sh $@
build/ph-play: tools/ph-play.c app/ph_audio.c app/ph_audio.h $(THIRD) $(PLAYER) $(CORE_H) Makefile
	$(CC) $(CFLAGS) -O3 $(LDFLAGS) -o $@ tools/ph-play.c app/ph_audio.c $(PLAYER) \
	  -framework AudioUnit -framework CoreAudio -framework CoreServices
	toolchain/check-tiger.sh $@

# The same, native on Linux with sanitizers.
HOST_CC := cc -std=gnu99 -g -O1 -Wall -Wextra -Werror -Wno-format-truncation -fsanitize=address,undefined \
           -fno-sanitize-recover=all
test: build/host/ph-test build/host/ph-test-player build/host/ph-ls
	build/host/ph-test
	build/host/ph-test-player
build/host/ph-test-player: tests/test_player.c $(THIRD) $(PLAYER) $(CORE_H) Makefile
	mkdir -p $(@D)
	$(HOST_CC) -Wno-unused-function -o $@ tests/test_player.c $(PLAYER) -lpthread -lm
build/host/ph-test: tests/test_core.c core/ph_queue.c $(CORE) $(CORE_H) Makefile
	mkdir -p $(@D)
	$(HOST_CC) -o $@ tests/test_core.c $(CORE) core/ph_queue.c
build/host/ph-ls: tools/ph-ls.c $(CORE) $(CORE_H) Makefile
	mkdir -p $(@D)
	$(HOST_CC) -o $@ tools/ph-ls.c $(CORE)
build/host/ph-bench: tools/ph-bench.c $(THIRD) $(CORE) $(CORE_H) Makefile
	mkdir -p $(@D)
	cc -std=gnu99 -O2 -Wall -Wno-format-truncation -o $@ tools/ph-bench.c $(CORE)

toolchain:
	toolchain/fetch.sh
	docker build -t $(IMAGE) toolchain

clean:
	rm -rf $(APP) build/PowerHonk.tar.gz build/PowerHonk-*.dmg build/ph-* build/host
