#!/bin/sh
# Build ds/TamaPokeLink.nds with BlocksDS in Docker (nothing to install but Docker).
#   ds/build.sh          build
#   ds/build.sh clean    remove build files
# The first run also builds the toolchain image from ds/Dockerfile (a few minutes).
set -e
cd "$(dirname "$0")"
docker build -q -t tamapoke-blocksds . > /dev/null
exec docker run --rm -v "$PWD":/work -w /work tamapoke-blocksds make "$@"
