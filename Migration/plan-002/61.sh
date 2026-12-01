#!/bin/sh
DST=/dev/nvme1n1p2
NEW=$(sudo blkid -s UUID -o value "$DST")
OLD=d325e226-2824-4d85-a4f9-5e6af3697699
echo "NEW=$NEW"
[ -n "$NEW" ] || { echo "NEW is empty!"; exit 1; }
[ "$NEW" != "$OLD" ] || { echo "UUID not changed"; exit 1; }
