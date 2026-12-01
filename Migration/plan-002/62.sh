#!/bin/sh
DST=/dev/nvme1n1p2
NEW=$(sudo blkid -s UUID -o value "$DST")
OLD=d325e226-2824-4d85-a4f9-5e6af3697699

R=/mnt/new/home/chouette/NixOS-nixos
sudo ls -l "$R/hardware-configuration.nix" "$R/modules/filesystems.nix"
sudo grep -rn "$OLD" "$R" --include='*.nix'
sudo grep -rn "c0212957\|980Pro2" "$R" --include='*.nix'
sudo grep -n "8280-0A6A" "$R/hardware-configuration.nix"
sudo grep -n "2af9c009" "$R/modules/filesystems.nix"
