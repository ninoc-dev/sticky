#!/bin/zsh
# Regenerates the crumple animations in Resources/. Only needed if crumple.cpp changes.
cd "${0:A:h}"
seeds=(${@:-1 2 3}); [[ $# == 0 ]] && seeds=(1 2 3)
B=$(mktemp -d); clang++ -O3 -ffast-math -march=native -std=c++17 -o $B/crumple crumple.cpp || exit 1
for s in $seeds; do $B/crumple $s ../Resources/crumple$s.bin & done; wait
