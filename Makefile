ZIG ?= zig
MODE ?= ReleaseSmall

.PHONY: all test
all: amem

amem: $(wildcard src/*.zig)
	$(ZIG) build-exe src/main.zig -lc -lsqlite3 -O $(MODE) -femit-bin=amem

test:
	$(ZIG) test src/common.zig -lc -lsqlite3
