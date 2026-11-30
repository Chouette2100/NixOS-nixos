id=5770   modelname=deepseek-v4-flash   maxtokens=20000   [26-11-13 23:11 ( 18.9s)]


## 出力の解釈

`nixosConfigurations` に **`baremetal`** と **`qemu`** の2つが定義されています。したがって、chroot内でビルドする際のフレーク参照は：

```
nixos-rebuild boot --flake .#baremetal
```

で確定です。以下、あなたの環境（baremetal / systemd-boot / swapなし）に合わせた**具体化済みコマンド列**を提示します。

---

## 移行手順（send/receive・確定版）

### Phase 0: 事前バックアップ

```bash
mkdir -p ~/migrate-backup
sudo tar -C / -czf ~/migrate-backup/etc.tar.gz etc
sudo tar -C / -czf ~/migrate-backup/var-lib-incus-db.tar.gz var/lib/incus
sudo tar -C / -czf ~/migrate-backup/var-lib-libvirt.tar.gz var/lib/libvirt
tar -C /home/chouette -czf ~/migrate-backup/home-dotfiles.tar.gz \
  .ssh .gnupg .config .local/share/Joplin* .config/joplin* 2>/dev/null
ls -lh ~/migrate-backup/
```

> `~/migrate-backup` はホーム内なのでsend/receiveに含まれますが、念のためUSB等にも1つコピーしておくと安心です。

### Phase 1: 新FS作成＋サブボリューム＋ネストサブボリューム

```bash
# 旧Mint領域 /mnt/980Pro2 を外す
sudo umount /mnt/980Pro2 2>/dev/null

# 新ファイルシステム作成
sudo mkfs.btrfs -L nixos /dev/nvme1n1p2

# トップレベル（subvolid=5）をマウント
sudo mkdir -p /mnt/dst
sudo mount -o subvolid=5 /dev/nvme1n1p2 /mnt/dst

# トップサブボリューム3つ
sudo btrfs subvolume create /mnt/dst/@
sudo btrfs subvolume create /mnt/dst/@home
sudo btrfs subvolume create /mnt/dst/@nix

# @ 内のネストサブボリューム（中身は空再作成）
sudo mkdir -p /mnt/dst/@/srv
sudo mkdir -p /mnt/dst/@/var/lib/portables
sudo mkdir -p /mnt/dst/@/var/lib/machines
sudo mkdir -p /mnt/dst/@/var/tmp
sudo btrfs subvolume create /mnt/dst/@/srv
sudo btrfs subvolume create /mnt/dst/@/var/lib/portables
sudo btrfs subvolume create /mnt/dst/@/var/lib/machines
sudo btrfs subvolume create /mnt/dst/@/var/tmp
```

> `/srv` は空、`var/lib/portables`, `var/lib/machines`, `var/tmp` は一時データなので中身は不要。sendする際にこれらのディレクトリを**除外**するため、先に空サブボリュームとして作っておきます（sendの受信先と衝突しないように）。

### Phase 2: ROスナップショット → send/receive

```bash
# ソース側をトップレベルでマウント（subvolid=5）
sudo mkdir -p /mnt/src
sudo mount -o subvolid=5 /dev/sda2 /mnt/src

# ROスナップショット取得
sudo btrfs subvolume snapshot -r /mnt/src/@     /mnt/src/snap-@
sudo btrfs subvolume snapshot -r /mnt/src/@home /mnt/src/snap-@home
sudo btrfs subvolume snapshot -r /mnt/src/@nix  /mnt/src/snap-@nix

# send/receive（-p で親参照、--exclude-pathはsendでは不可なので、下記参照）
sudo btrfs send /mnt/src/snap-@     | sudo btrfs receive /mnt/dst/
sudo btrfs send /mnt/src/snap-@home | sudo btrfs receive /mnt/dst/
sudo btrfs send /mnt/src/snap-@nix  | sudo btrfs receive /mnt/dst/
```

**注意：`@` を send すると、その中のネストサブボリューム（`srv`, `var/tmp` 等）は自動的に「空ディレクトリ」として受信されます。既に空サブボリュームを作成済みなので、`/mnt/dst/snap-@/srv` 等は「通常ディレクトリ」として送られてきて、既存のサブボリュームと衝突の可能性があります**。

これを避けるため、**Phase 1でネストサブボリュームを作る前に、先にPhase 2の`@` send/receiveを済ませてからネストサブボリュームを作る**か、あるいは**`@` の send 後に受信先の空ディレクトリ（`srv`, `var/tmp`等）を削除してからサブボリューム化**する順序に組み替えてください。

**順序を組み替えた版:**

```bash
# 1) トップ3つだけ作成
sudo mkdir -p /mnt/dst
sudo mount -o subvolid=5 /dev/nvme1n1p2 /mnt/dst
sudo btrfs subvolume create /mnt/dst/@
sudo btrfs subvolume create /mnt/dst/@home
sudo btrfs subvolume create /mnt/dst/@nix

# 2) ソース側マウント＋ROスナップショット
sudo mkdir -p /mnt/src
sudo mount -o subvolid=5 /dev/sda2 /mnt/src
sudo btrfs subvolume snapshot -r /mnt/src/@     /mnt/src/snap-@
sudo btrfs subvolume snapshot -r /mnt/src/@home /mnt/src/snap-@home
sudo btrfs subvolume snapshot -r /mnt/src/@nix  /mnt/src/snap-@nix

# 3) send/receive（受信先の空@, @home, @nixと衝突するので一旦受信してから削除→rename）
sudo btrfs send /mnt/src/snap-@     | sudo btrfs receive /mnt/dst/
sudo btrfs send /mnt/src/snap-@home | sudo btrfs receive /mnt/dst/
sudo btrfs send /mnt/src/snap-@nix  | sudo btrfs receive /mnt/dst/

# 4) 受信結果を書き込み可能化＋リネーム（snap-@ → @）
sudo btrfs property set -ts /mnt/dst/snap-@     ro false
sudo btrfs property set -ts /mnt/dst/snap-@home ro false
sudo btrfs property set -ts /mnt/dst/snap-@nix  ro false
sudo btrfs subvolume delete /mnt/dst/@     # 空の@を削除
sudo btrfs subvolume delete /mnt/dst/@home
sudo btrfs subvolume delete /mnt/dst/@nix
sudo mv /mnt/dst/snap-@     /mnt/dst/@
sudo mv /mnt/dst/snap-@home /mnt/dst/@home
sudo mv /mnt/dst/snap-@nix  /mnt/dst/@nix

# 5) @ 内のネストサブボリュームを空で作り直す
sudo mkdir -p /mnt/dst/@/srv
sudo mkdir -p /mnt/dst/@/var/lib/portables
sudo mkdir -p /mnt/dst/@/var/lib/machines
sudo mkdir -p /mnt/dst/@/var/tmp
sudo btrfs subvolume create /mnt/dst/@/srv
sudo btrfs subvolume create /mnt/dst/@/var/lib/portables
sudo btrfs subvolume create /mnt/dst/@/var/lib/machines
sudo btrfs subvolume create /mnt/dst/@/var/tmp
```

これでソース側と同じ構造になります。`srv` が空であることは確認済みなので中身は失われません。

### Phase 3: UUID取得＋設定ファイル更新

```bash
sudo blkid /dev/nvme1n1p2
# 例: /dev/nvme1n1p2: UUID="1a2b3c4d-... " ...
```

**まず旧UUIDの出現箇所を洗い出す：**

```bash
grep -rn "d325e226-2824-4d85-a4f9-5e6af3697699" ~/NixOS-nixos/
```

4箇所ヒットするはず（`modules/filesystems.nix` の `/home`、`hardware-configuration.nix` の `/`, `/home`, `/nix`）。**全部新UUIDに置換**：

```bash
cd ~/NixOS-nixos
cp modules/filesystems.nix modules/filesystems.nix.bak
cp hardware-configuration.nix hardware-configuration.nix.bak

OLD="d325e226-2824-4d85-a4f9-5e6af3697699"
NEW="<上で取得したUUID>"
sed -i "s|$OLD|$NEW|g" modules/filesystems.nix hardware-configuration.nix

# 検証
grep -n "$OLD" modules/filesystems.nix hardware-configuration.nix  # 何も出ない
grep -n "$NEW" modules/filesystems.nix hardware-configuration.nix  # 4件出る
grep -n "6b6700e6" modules/*.nix *.nix   # qemu側は無傷で残る
```

**`/boot` は sda1 のまま使うので、`fileSystems."/boot"` のUUID（`8280-0A6A`）は変更しない。**

### Phase 4: chrootでビルド

```bash
# chroot の土台
sudo mkdir -p /mnt/target
sudo mount -o subvol=@     /dev/nvme1n1p2 /mnt/target
sudo mount -o subvol=@home /dev/nvme1n1p2 /mnt/target/home
sudo mount -o subvol=@nix  /dev/nvme1n1p2 /mnt/target/nix
sudo mount /dev/sda1 /mnt/target/boot

# 仮想ファイルシステムのバインド
sudo mount --bind /dev  /mnt/target/dev
sudo mount --bind /proc /mnt/target/proc
sudo mount --bind /sys  /mnt/target/sys
sudo mount --bind /run  /mnt/target/run

# chroot に入る
sudo chroot /mnt/target /run/current-system/sw/bin/bash
```

**chroot内での作業：**

```bash
export HOME=/root
cd /home/chouette/NixOS-nixos
git status    # 編集差分が見える（先のsed変更）

# ビルド
nixos-rebuild boot --flake .#baremetal

exit
```

> `--install-bootloader` はsystemd-bootの場合は省略可能（bootエントリは `nixos-rebuild boot` で自動更新されます）。ESPを`/boot`にマウント済みなので、`root=UUID=<新UUID>` のエントリが生成されます。`boot.loader.efi.canTouchEfiVariables = true` も設定済みなのでNVRAMも自動更新されます。

### Phase 5: マウント解除＋再起動

```bash
sudo umount -R /mnt/target
sudo umount /mnt/src /mnt/dst
sudo reboot
```

**`/dev/sda2` は絶対消さない**。新環境で起動できたら、確認後にバックアップ用途へ転用。

---

## 起動後の検証チェックリスト

```bash
# 1) マウント元の確認
findmnt -no SOURCE,TARGET / /home /nix /nix/store /boot
# /,/home,/nix,/nix/store → /dev/nvme1n1p2[...]
# /boot → /dev/sda1

# 2) サブボリューム構造が旧と同等か
sudo btrfs subvolume list /
# @, @nix, @home, srv, var/lib/portables, var/lib/machines, var/tmp

# 3) コンテナ/VM
incus list
incus storage list                  # tmp/default プールが生きているか
incus profile list
virsh list --all                    # VM定義が読めているか

# 4) アプリ
# Steam起動 → ライブラリ認識 → ゲーム起動まで
# Joplin / Obsidian のDB
# ~/.ssh のSSH接続、go のソース（← sda3/nvme0n1p4で別物なので無関係だが念のため）

# 5) スワップ（swap無し設定だったので何も出なくて正常）
swapon --show
grep -i swap /etc/fstab
```

---

## トラブル時

| 症状 | 対処 |
|---|---|
| 起動時に `mount: /new_root: unknown filesystem type 'btrfs'` | initrdに`nvme`モジュールが入っていない。`boot.initrd.availableKernelModules`に`"nvme"`追加して再ビルド |
| 起動はするが `/home` 等が旧UUIDを掴む | `sed` の置換漏れ。`grep -rn "d325e226"` で残存確認 |
| systemd-bootエントリに新UUIDが出ない | chroot内で `nixos-rebuild boot` が失敗したか。`/boot/loader/entries/*.conf` の `root=UUID=` を確認 |
| NVRAMエントリが壊れた | 最悪 live USB から `bootctl install` |

---

## ESP（`/boot`）を将来 nvme1n1p1 に移したい場合

今回の移行成功後、別ステップとして：

```bash
# 新ESPを /dev/nvme1n1p1 にフォーマット（中身消去注意）
sudo mkfs.vfat -F32 /dev/nvme1n1p1

# hardware-configuration.nix の
#   fileSystems."/boot".device を /dev/nvme1n1p1 の新UUIDに変更
#   boot.loader.efi.efiSysMountPoint = "/boot"; （既存のまま）

sudo mount /dev/nvme1n1p1 /mnt/target/boot
sudo nixos-rebuild boot --flake .#baremetal --install-bootloader
```

ただし `/dev/sda3`（incus/Steam）に依存しているので、sdaを物理的に外すのは時期尚早です。**当面は sda1 のESPで問題ありません**。

---

## まとめ（あなたの環境での確定事項）

| 項目 | 確定内容 |
|---|---|
| ブートローダ | systemd-boot / `canTouchEfiVariables = true` → **ESPはそのまま、NVRAM自動更新** |
| ビルドのフレーク | `nixos-rebuild boot --flake .#baremetal --install-bootloader`（chroot内） |
| 編集対象 | `modules/filesystems.nix`（1箇所） + `hardware-configuration.nix`（3箇所）の計4箇所 |
| `/boot` | **変更しない**（sda1の `8280-0A6A` のまま） |
| スワップ | 無し → 作業不要 |
| ネストサブボリューム | `@` 内の `srv`, `var/lib/portables`, `var/lib/machines`, `var/tmp` は**空で再作成**（順序に注意） |

これで作業可能な状態です。まずは Phase 0（バックアップ）から進めてください。途中で `btrfs subvolume list /dev/nvme1n1p2` を確認してネストサブボリュームが揃っているか確かめると安心です。
