#!/bin/sh
set -eu
cd "$(dirname "$0")"
docker build -t basalt-installer-build .
docker run --rm -v "$PWD/..:/src" -w /src/basalt-installer basalt-installer-build sh build.sh
