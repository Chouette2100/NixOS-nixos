#!/bin/sh
DST=/dev/nvme1n1p2
ESP=/dev/sda1
sudo mkdir -p /mnt/new
sudo mount -o subvol=@     "$DST" /mnt/new
sudo mount -o subvol=@home "$DST" /mnt/new/home
sudo mount -o subvol=@nix  "$DST" /mnt/new/nix
sudo mount "$ESP" /mnt/new/boot

sudo btrfs filesystem resize max /mnt/new
df -h /mnt/new
df -h /mnt/new/boot
sudo btrfs filesystem show /mnt/new
