.PHONY: build test test-rust test-nvim bench helptags clean

build:
	cargo build --release

test: test-rust test-nvim

test-rust:
	cargo test

test-nvim: build
	XDG_STATE_HOME=/tmp nvim --headless --clean -i NONE -u tests/nvim/run.lua

bench: build
	XDG_STATE_HOME=/tmp nvim --headless --clean -i NONE -u tests/nvim/benchmark.lua

helptags:
	XDG_STATE_HOME=/tmp nvim --headless --clean -i NONE -c "helptags doc" -c "qa!"

clean:
	cargo clean
	rm -f lua/chword/libchword.dylib lua/chword/libchword.so lua/chword/chword.dll
