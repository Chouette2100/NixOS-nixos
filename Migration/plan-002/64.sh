#!/bin/sh
DST=/dev/nvme1n1p2

R=/mnt/new/home/chouette/NixOS-nixos

OLD=d325e226-2824-4d85-a4f9-5e6af3697699
NEW=$(sudo blkid -s UUID -o value "$DST")
[ -n "$NEW" ] || { echo "NEW is empty"; exit 1; }

sudo sed -i "s|$OLD|$NEW|g" \
  "$R/hardware-configuration.nix" \
  "$R/modules/filesystems.nix"

sudo chown 1001:985 "$R/hardware-configuration.nix" "$R/modules/filesystems.nix"
