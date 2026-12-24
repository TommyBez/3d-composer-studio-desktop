SHELL := /bin/bash
.DEFAULT_GOAL := app
.NOTPARALLEL:
.PHONY: app test engine lab checks verify showcase lint bank icon

app:
	Scripts/build-app

engine:
	Scripts/engine

test: engine
	cargo test --locked --release --manifest-path Engine/Cargo.toml
	Scripts/swift-local test -c release

lint:
	cargo fmt --manifest-path Engine/Cargo.toml --check
	cargo clippy --locked --manifest-path Engine/Cargo.toml --all-targets -- -D warnings
	xcrun swift-format lint --strict --recursive Sources/Music Sources/Orbita Sources/StageKit Sources/LabSupport Sources/StudioLab Sources/StageLab Tests Package.swift Benchmarks/Parakeet Scripts/Icon.swift
	xcrun clang-format --dry-run --Werror Sources/CStudio/{Voice,Tune}.cpp Sources/CStudio/include/*.h
	shellcheck Scripts/{engine,build-app,build-checks,build-lab,bundling,check-windows,prepare-models,showcase,swift-local} Benchmarks/whisper-resident

lab:
	Scripts/build-lab

checks: app lab
	Scripts/build-checks

verify: test app checks
	Scripts/check-windows
	.build/release/StudioLab replay
	.build/release/StudioLab session-cached-replay
	.build/release/StudioLab quality-replay
	.build/release/StageLab editing

showcase: lab
	Scripts/showcase

# These replace committed assets. bank downloads the pinned source samples.
bank:
	python3 Scripts/select_samples.py --fetch
	python3 Scripts/make_bank.py --analyze
	python3 Scripts/make_bank.py --pack

icon:
	xcrun swift Scripts/Icon.swift
	iconutil --convert icns --output Bundle/Orbita.icns .build/Orbita.iconset
