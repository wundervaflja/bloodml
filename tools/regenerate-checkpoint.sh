#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
    printf 'Usage: sh %s /absolute/path/to/blood /path/to/microgpt-blood\n' "$0" >&2
    exit 2
fi

blood=$1
upstream=$2
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
pin=4047c5838a7f32e91960b852d9f0c366e0990090
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

export BLOOD_TOOLCHAIN=local BLOOD_TOOLCHAIN_AUTO=0
git -C "$upstream" archive --output="$work/source.tar" "$pin" package.blood src/microgpt.blood data/names.txt LICENSE
tar -xf "$work/source.tar" -C "$work"
cp "$root/tools/export_checkpoint.blood.in" "$work/src/export_checkpoint.blood"
cd "$work"
awk '/^pub fn main\(/ { exit } { print }' src/microgpt.blood > upstream-model.blood
mv upstream-model.blood src/microgpt.blood
"$blood" build --release --lto full -o export-checkpoint
./export-checkpoint > microgpt_reference_tests.blood

mkdir -p "$root/models"
cp microgpt-fp32.bin "$root/models/"
cp microgpt_reference_tests.blood "$root/src/"
cp LICENSE "$root/models/LICENSE.microgpt-blood"
