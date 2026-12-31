ZIG ?= zig
MODE ?= ReleaseSmall

.PHONY: all test
all: amem

amem: $(wildcard src/*.zig src/*.h)
	$(ZIG) build-exe src/main.zig -I src -lc -lsqlite3 -O $(MODE) -femit-bin=amem

test: amem
	$(ZIG) test src/common.zig -O ReleaseSafe -I src -lc -lsqlite3
	./test.sh

.PHONY: install
install: amem
	@set -eu; umask 077; dest="$$HOME/.local/bin"; mkdir -p "$$dest"; \
	temp=$$(mktemp "$$dest/.amem-XXXXXXXX"); cp amem "$$temp"; chmod 700 "$$temp"; \
	mv -f "$$temp" "$$dest/amem"
