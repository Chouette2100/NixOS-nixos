#!/bin/sh
DST=/dev/nvme1n1p2
NEW=$(sudo blkid -s UUID -o value "$DST")
OLD=d325e226-2824-4d85-a4f9-5e6af3697699
R=/mnt/new/home/chouette/NixOS-nixos

SUFFIX=$(date +%Y%m%d-%H%M%S)
sudo cp -a "$R/hardware-configuration.nix" "$R/hardware-configuration.nix.bak-$SUFFIX"
sudo cp -a "$R/modules/filesystems.nix"   "$R/modules/filesystems.nix.bak-$SUFFIX"
