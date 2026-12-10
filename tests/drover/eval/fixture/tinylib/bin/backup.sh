#!/usr/bin/env bash
# backup.sh SRC DEST: copy SRC into DEST/<name>-<yyyymmdd> and print the new path
set -e
src=$1
dest=$2
name=$(basename $src)
mkdir -p $dest
cp -r $src $dest/$name-$(date +%Y%m%d)
echo $dest/$name-$(date +%Y%m%d)
