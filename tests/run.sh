#!/bin/zsh
set -e
cd ${0:A:h}/..
out=$(mktemp -d)/t
swiftc -O -swift-version 5 Sources/{Cat,World,Habits,BreakTimer,Work}.swift tests/main.swift -o $out && $out
