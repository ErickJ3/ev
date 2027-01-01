default:
    @just --list

build:
    zig build

run *ARGS:
    zig build run -- {{ARGS}}

test:
    zig build test

scan *ARGS:
    zig build run -- scan {{ARGS}}

clean *ARGS:
    zig build run -- clean {{ARGS}}

status:
    zig build run -- status

release:
    zig build release

release-linux:
    zig build -Dtarget=x86_64-linux-gnu -Doptimize=safe

release-arm:
    zig build -Dtarget=aarch64-linux-gnu -Doptimize=safe

release-freebsd:
    zig build -Dtarget=x86_64-freebsd -Doptimize=safe

release-macos:
    zig build -Dtarget=aarch64-macos -Doptimize=safe --prefix-exe-dir release/aarch64-macos
    zig build -Dtarget=x86_64-macos -Doptimize=safe --prefix-exe-dir release/x86_64-macos

ci:
    act push -W .github/workflows/ci.yml

ci-release:
    act workflow_dispatch -W .github/workflows/release.yml
