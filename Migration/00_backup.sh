#!/bin/sh
mkdir -p /mnt/intel120/migrate-backup
sudo tar --one-file-system -C / -czf /mnt/intel120/migrate-backup/etc.tar.gz etc
sudo tar --one-file-system -C / -czf /mnt/intel120/migrate-backup/var-lib-incus-db.tar.gz var/lib/incus
sudo tar --one-file-system -C / -czf /mnt/intel120/migrate-backup/var-lib-libvirt.tar.gz var/lib/libvirt
tar --one-file-system -C /home/chouette -czf /mnt/intel120/migrate-backup/home-dotfiles.tar.gz \
  .ssh .gnupg .config .local/share/Joplin* .config/joplin* 2>/dev/null
ls -lh /mnt/intel120/migrate-backup/
