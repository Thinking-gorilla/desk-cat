#!/bin/zsh
# usage: gen.sh <name> <prompt-file> [ref.png ...]   → raw/<name>.png
set -e
here=${0:A:h}; name=$1; pf=$2; shift 2
w=$(mktemp -d); refs=()
i=0; for r in "$@"; do cp "$r" "$w/ref$i.png"; refs+=(-i "$w/ref$i.png"); i=$((i+1)); done
p="Use your built-in image generation tool exactly once to make one image, then copy the original generated PNG, unmodified, to ./out.png in the current directory. Do not draw it with code and do not post-process it. $(cat $pf)"
codex exec --skip-git-repo-check -s workspace-write -C "$w" "$p" $refs < /dev/null > "$here/raw/$name.log" 2>&1
cp "$w/out.png" "$here/raw/$name.png"
sips -g pixelWidth -g pixelHeight "$here/raw/$name.png" | tail -2
