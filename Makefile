# Basalt build helper — a thin wrapper around the CMake build in build/.
# The executables ship to bin/ (basalt_ship_to_bin); the server's Python env is
# the python_env target part of every build.
#
#   make            configure build/ if needed, then build (16 jobs)
#   make configure  configure build/ (Release) only
#   make build      incremental build
#   make rebuild    clean-first full rebuild (cache kept)
#   make clean      remove build/ and bin/

BUILD  := build
CONFIG := Release
JOBS   := $(shell nproc)
CACHE  := $(BUILD)/CMakeCache.txt

.PHONY: all configure build rebuild clean

all: build

configure:
	cmake -S . -B $(BUILD) -DCMAKE_BUILD_TYPE=$(CONFIG)

$(CACHE):
	cmake -S . -B $(BUILD) -DCMAKE_BUILD_TYPE=$(CONFIG)

build: $(CACHE)
	cmake --build $(BUILD) -j$(JOBS)

rebuild: $(CACHE)
	cmake --build $(BUILD) --clean-first -j$(JOBS)

clean:
	rm -rf $(BUILD) bin