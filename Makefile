# Run on Linux:  make toolchain   (once)
#                make             (build/PowerHonk.app and a .tar.gz of it)
IMAGE := powerhonk-toolchain
DOCKER_RUN = docker run --rm -u $(shell id -u):$(shell id -g) -v "$(CURDIR)":/work $(IMAGE)

CC      := powerpc-apple-darwin8-gcc
CFLAGS  := -std=gnu99 -O2 -g0 -Wall -Wextra -Wno-unused-parameter \
           -mcpu=7450 -mmacosx-version-min=10.4 -mdynamic-no-pic
# Leave out load commands that postdate 10.4.
LDFLAGS := -Wl,-no_version_load_command -Wl,-no_function_starts -Wl,-no_data_in_code_info
APP     := build/PowerHonk.app
BIN     := $(APP)/Contents/MacOS/PowerHonk

.PHONY: all app tone tools test toolchain clean
all:
	$(DOCKER_RUN) make app tone tools

# Runs inside the container.
app: $(BIN) $(APP)/Contents/Info.plist
	toolchain/check-tiger.sh $(BIN)
	tar -C build --owner=0 --group=0 --format=ustar -czf build/PowerHonk.tar.gz PowerHonk.app

$(BIN): app/main.m Makefile
	mkdir -p $(@D)
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ app/main.m -framework Cocoa

$(APP)/Contents/Info.plist: app/Info.plist
	mkdir -p $(@D)
	cp $< $@

# Audio check to run by hand on the iMac.
tone: build/ph-tone
build/ph-tone: tests/tone.c Makefile
	mkdir -p $(@D)
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ tests/tone.c -framework AudioUnit -framework CoreServices
	toolchain/check-tiger.sh $@

CORE    := $(wildcard core/*.c)
CORE_H  := $(wildcard core/*.h)

# Core programs for the iMac: the test suite and a library lister.
tools: build/ph-test build/ph-ls
build/ph-test: tests/test_core.c $(CORE) $(CORE_H) Makefile
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ tests/test_core.c $(CORE)
	toolchain/check-tiger.sh $@
build/ph-ls: tools/ph-ls.c $(CORE) $(CORE_H) Makefile
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ tools/ph-ls.c $(CORE)
	toolchain/check-tiger.sh $@

# The same, native on Linux with sanitizers.
HOST_CC := cc -std=gnu99 -g -O1 -Wall -Wextra -Werror -Wno-format-truncation -fsanitize=address,undefined \
           -fno-sanitize-recover=all
test: build/host/ph-test build/host/ph-ls
	build/host/ph-test
build/host/ph-test: tests/test_core.c $(CORE) $(CORE_H) Makefile
	mkdir -p $(@D)
	$(HOST_CC) -o $@ tests/test_core.c $(CORE)
build/host/ph-ls: tools/ph-ls.c $(CORE) $(CORE_H) Makefile
	mkdir -p $(@D)
	$(HOST_CC) -o $@ tools/ph-ls.c $(CORE)

toolchain:
	toolchain/fetch.sh
	docker build -t $(IMAGE) toolchain

clean:
	rm -rf $(APP) build/PowerHonk.tar.gz build/ph-* build/host
