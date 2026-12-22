SHELL := /bin/zsh
.PHONY: build test check format

build:
	@/bin/zsh scripts/build.sh

test:
	@/bin/zsh scripts/test.sh

check: test build
	@/usr/bin/codesign --verify --deep --strict --verbose=2 .build/LinkFlow.app
	@.build/LinkFlow.app/Contents/MacOS/LinkFlow --check

format:
	@/usr/bin/xcrun swift-format format --in-place --recursive Sources Tests scripts/Icon.swift
