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

.PHONY: all app toolchain clean
all:
	$(DOCKER_RUN) make app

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

toolchain:
	toolchain/fetch.sh
	docker build -t $(IMAGE) toolchain

clean:
	rm -rf $(APP) build/PowerHonk.tar.gz
