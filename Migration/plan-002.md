# plan-002: NixOS ルート移行（dd 版）

- 作成日: 2026-11-30
- 対象: `/dev/sda2` の NixOS を `/dev/nvme0n1p2` へ移行
- 方式: `dd` によるパーティション単位の丸ごとコピー → UUID 変更 → btrfs 拡張 → chroot で再ビルド
- 実行主体: ホストの Live USB（NixOS, UEFI）から root で作業する
- 危険度: **高（dd は書き込み先を間違えると一発で破壊する）**
- この文書は `plan-001.md` を置き換える。plan-001 の `nvme1n1` / `btrfs send` 手順は使用しない。

> **実行状況（2026-12-01）: この手順は実行済み。再実行しないこと。**
>
> 実行後の実機では `nvme0n1` と `nvme1n1` が入れ替わり、
> ルートは `/dev/nvme1n1p2`（UUID `7c955391-a52d-497f-8535-30248abe8eff`）、
> `/boot` は `/dev/sda1`、`/mnt/m223` は `/dev/nvme0n1p2` になった。
> `DST` の by-id（Samsung 980 PRO の part2）は現在のルートを指すため、
> **この手順を再実行するとルートを dd で上書きする。**
> デバイス名は必ず `lsblk` で確認し、UUID / by-id を使うこと。

実行後の現在の対応（2026-12-01 確認）:

| デバイス | 内容 |
|---|---|
| `/dev/nvme1n1p1` | 487M vfat（未使用の ESP、UUID `97C7-BDDE`） |
| `/dev/nvme1n1p2` | **現在のルート** 429.6G btrfs（UUID `7c955391-a52d-497f-8535-30248abe8eff`） |
| `/dev/nvme1n1p3` | 980Pro3 500G ext4（UUID `0c01aa2a-...`） |
| `/dev/nvme0n1p1` | 512M vfat（Ubuntu 側の ESP、UUID `9328-782E`） |
| `/dev/nvme0n1p2` | **m223** 107.3G btrfs（UUID `2af9c009-...`） |
| `/dev/nvme0n1p3` | **4G swap**（UUID `70399830-...`） |
| `/dev/nvme0n1p4` | incus の `default` 354G btrfs（UUID `4121b09e-...`） |
| `/dev/sda1` | `/boot` 512M vfat（UUID `8280-0A6A`） |
| `/dev/sda2` | 旧 NixOS 150G（UUID `d325e226-...`、フォールバック） |
| `/dev/sda3` | `/mnt/kvm` 等 296.6G btrfs（UUID `a8b6d806-...`） |

**注意:** `/dev/nvme0n1p3` は 980Pro3 ではなく **4G swap**。980Pro3 は `/dev/nvme1n1p3`。`/dev/nvme1n1p4` は現在存在しない。

---

## 0. 結論（要約）

1. **Live USB から `/dev/sda2` → `/dev/nvme0n1p2` をパーティション単位で `dd`**する。
2. クローン（`nvme0n1p2`）の btrfs UUID を `btrfstune -u` で変更する。
3. クローンをマウントし、`btrfs filesystem resize max` で 429.6G まで拡張する。
4. **クローン側の** `~/NixOS-nixos` を新 UUID に書き換え、`/mnt/980Pro2` の残存定義がないことを確認する。
5. `nixos-enter` でクローンに入り、`nixos-rebuild boot --flake .#baremetal --install-bootloader` を実行する。
6. 再起動し、`/`・`/home`・`/nix` が `nvme0n1p2`、`/boot` が `sda1` であることを確認する。
7. `sda2` は旧 UUID のまま残す。しばらくフォールバックとして保持し、安定後に転用する。

**この手順で変えないもの:**

- ESP（`/boot`）: `/dev/sda1`（UUID `8280-0A6A`）のまま
- `nvme0n1p1`（487M の ESP）: 触らない
- `nvme0n1p3`（500G, `/mnt/980Pro3`）: 触らない
- `nvme1n1p2`（107.3G, `/mnt/m223`）: 触らない
- `sda3` / `nvme1n1p4` / その他のデータ領域: 触らない

---

## 1. 前提と現状

### 1.1 現在の構成（2026-11-30 確認）

| デバイス | サイズ | 現在の状態 | 今回の扱い |
|---|---:|---|---|
| `/dev/sda1` | 512M | vfat, `/boot`, UUID `8280-0A6A` | **そのまま使う** |
| `/dev/sda2` | 150G | btrfs, `/`・`/home`・`/nix`, UUID `d325e226-2824-4d85-a4f9-5e6af3697699`, 139G 使用 | **移行元。dd 後も消さない** |
| `/dev/sda3` | 296.6G | btrfs, `/mnt/sda3` 等 | 触らない |
| `/dev/nvme0n1p1` | 487M | vfat, UUID `97C7-BDDE` | 触らない |
| `/dev/nvme0n1p2` | 429.6G | ext4, 旧 `/mnt/980Pro2`, UUID `c0212957-ddf7-4d29-a0a6-e3be986a6b80`, ほぼ空 | **移行先。dd で上書き** |
| `/dev/nvme0n1p3` | 500G | ext4, `/mnt/980Pro3`, 約 88% 使用 | **絶対に触らない** |
| `/dev/nvme1n1p2` | 107.3G | btrfs, `/mnt/m223`, `@`/`@home`/`@timeshift` 等 | **絶対に触らない** |
| `/dev/nvme1n1p4` | 354G | btrfs, incus の `default` プール | 触らない |
| `/dev/sdc2` | 111.3G | ext4, `/mnt/intel120`（バックアップ） | 参照のみ |

> この表は 2026-11-30（実行前）のもの。実行後は `nvme0n1` / `nvme1n1` が入れ替わった。現在の名前は `lsblk -o NAME,SIZE,MODEL,SERIAL,FSTYPE,UUID,MOUNTPOINT` で確認すること。

- `/dev/sda2` の使用量: **139G / 150G**（残り約 10G）。
- `/dev/nvme0n1p2` は **429.6G で、ほぼ空**。dd の受け先として十分。
- `/boot` の空き: **305M**（207M 使用 / 512M）。新しい initrd（約 42M）は入る。
- スワップ: 設定なし（`swapDevices = [];`）。`nvme1n1p3` の 4G swap は未使用。

### 1.2 現在の UUID

| 用途 | UUID |
|---|---|
| 旧 NixOS btrfs（`sda2`） | `d325e226-2824-4d85-a4f9-5e6af3697699` |
| 旧 ext4（`nvme0n1p2`） | `c0212957-ddf7-4d29-a0a6-e3be986a6b80` |
| ESP（`sda1`） | `8280-0A6A` |
| `/mnt/m223`（`nvme1n1p2`） | `2af9c009-cd0e-4d9f-9319-e33e20ba2962` |
| `sda3` | `a8b6d806-1997-4e79-a615-fd87db5de7f6` |
| `nvme1n1p4`（incus） | `4121b09e-5d5d-40ce-8e94-1cba91340963` |
| `nvme0n1p3` | `0c01aa2a-dd01-4e67-b063-15600ab81c4d` |

### 1.3 起動の仕組み（重要）

このシステムは systemd-boot で、`boot.json` の kernelParams は次のようになっている。

```json
"kernelParams": [ "root=fstab", "loglevel=4", "lsm=landlock,yama,bpf" ]
```

したがって、**systemd-boot のエントリには新 UUID は書かれない**。エントリは `root=fstab` のままで、実際のルートは **initrd に埋め込まれた fstab**（新しい generation の `fileSystems` 設定から生成）で決まる。

- 確認は「起動後の `findmnt`」または「新しい profile の `/etc/fstab`」で行う。
- `nixos-rebuild boot` は initrd を作り直し、`loader.conf` の `default` を新しい generation に更新する。
- 古い generation のエントリは ESP に残る（`configurationLimit` は未設定 = 無制限）。これをフォールバックに使う。

### 1.4 前提条件

- Live USB は **NixOS 26.05 以降**（`btrfs-progs` 6.x、`btrfstune`、`nixos-enter` が使えること）。
- Live USB は **UEFI モード**で起動する（`/sys/firmware/efi/efivars` が必要）。
- ホストの ESP は `sda1`。Live USB の ESP と混同しない。
- 作業中は `sda2` と `nvme0n1p2` をマウントしない（dd の前後とも）。
- ネットワークは必須ではないが、flake の入力取得で使う可能性がある。

### 1.5 禁止事項（作業前に必ず読む）

- **`dd if=/dev/sda of=/dev/nvme0n1` は禁止。** GPT と `nvme0n1p3` の 500G データを破壊する。
- **`nvme0n1p1` / `nvme0n1p3` / `nvme1n1p2` へ dd しない。**
- **クローンを再ビルドする前に起動しない。** 旧 initrd が旧 UUID（`sda2`）を探す。
- **`sda2` と `nvme0n1p2` を同じ UUID のまま両方接続しない。** 必ず `btrfstune -u` でクローン側を変更する。
- **マウント中のファイルシステムに `btrfstune` を実行しない。**
- **chroot 内で `nixos-rebuild switch` を実行しない。** 必ず `boot`。
- **確認が終わるまで `sda2` を削除・初期化しない。**

---

## 2. 作業全体の流れ

```text
[現行 sda2: 150G, 139G used, UUID d325]
        |
        |  Live USB で dd（パーティション単位）
        v
[nvme0n1p2: 429G に 150G 分をコピー, まず UUID d325 のまま]
        |
        |  btrfstune -u  → 新 UUID
        |  btrfs filesystem resize max → 429.6G
        v
[クローン: 429.6G, 新 UUID, データ 139G]
        |
        |  クローン側の repo を新 UUID に編集
        |  nixos-enter → nixos-rebuild boot --install-bootloader
        v
[ESP sda1 に新 generation（root=fstab, initrd fstab = 新 UUID）]
        |
        |  再起動
        v
[/ = nvme0n1p2, /home = nvme0n1p2, /nix = nvme0n1p2, /boot = sda1]
   sda2 は旧 UUID のままフォールバックとして残る
```

所要時間の目安: **1〜2 時間**（dd 10〜20 分、btrfs check 5〜20 分、ビルド 10〜30 分）。

---

## 3. Phase 0: 事前確認とバックアップ

### 3.1 バックアップの確認

plan-001 の Phase 0 で取得済みのバックアップを確認する。

```bash
ls -lh /mnt/intel120/migrate-backup/
df -h /mnt/intel120
```

期待する内容（2026-11-29 取得済み）:

- `etc.tar.gz`（約 20K）
- `home-dotfiles.tar.gz`（約 8.2G）
- `var-lib-incus-db.tar.gz`（約 1.1M）
- `var-lib-libvirt.tar.gz`（約 66K）

余力があれば、このディレクトリを別の USB にもコピーする。`sda2` 自体もフォールバックとして残すが、**バックアップは別媒体に置くのが原則**。

### 3.2 リポジトリの状態確認

```bash
cd ~/NixOS-nixos
git status --short
grep -rn "d325e226-2824-4d85-a4f9-5e6af3697699" --include=*.nix .
grep -rn "c0212957\|980Pro2" --include=*.nix .
```

2026-11-30 時点の確認結果:

- `modules/filesystems.nix` から `/mnt/980Pro2` の定義は**削除済み**（`git diff` で確認）。
- 旧 OS UUID `d325...` は **4 箇所**（`hardware-configuration.nix` の `/`, `/home`, `/nix` と `modules/filesystems.nix` の `/home`）。
- `c0212957` / `980Pro2` はリポジトリ内に**残っていない**。

### 3.3 現在の起動世代の fstab に関する注意

`modules/filesystems.nix` から定義を削除しても、**現在の起動世代の fstab にはまだ `/mnt/980Pro2` が残っている**（`/run/current-system/etc/fstab:24`）。これは再ビルドしていないため。

- このまま dd すると、旧 `sda2` のフォールバック世代が `/mnt/980Pro2` をマウントしようとして失敗する可能性がある。
- これを避けるため、**Phase 0.5（推奨）**で旧システムの世代を更新しておく。

---

## 4. Phase 0.5: 旧システムの世代更新（推奨・任意）

**目的:** 旧 `sda2` の最新 generation から `/mnt/980Pro2` の fstab エントリを消し、フォールバック起動をきれいにする。現在のシステムは再起動しない（`boot` のみ）。

```bash
cd ~/NixOS-nixos
git diff -- modules/filesystems.nix

# 現在の世代にはまだ残っている
grep -n "980Pro2" /run/current-system/etc/fstab

# 新しい世代をビルド（旧 UUID のまま、/mnt/980Pro2 なし）
sudo nixos-rebuild boot --flake .#baremetal

# 新しい profile の fstab を確認（何も出なければOK）
grep -n "980Pro2" /nix/var/nix/profiles/system/etc/fstab
grep -n "d325e226" /nix/var/nix/profiles/system/etc/fstab
```

期待:

- `grep "980Pro2"` は**何も出ない**。
- `grep "d325e226"` は `/`, `/home`, `/nix` の **3 行**。
- `/run/current-system/etc/fstab` はまだ旧世代なので、`980Pro2` が残っていてよい（再起動していないため）。

補足:

- この時点で `loader.conf` の default は「旧 UUID の新 generation」になる。再起動すれば `sda2` のまま、きれいに起動する。
- もし `980Pro2` が新しい profile に残る場合は、flake が変更を拾えていない。`git add modules/filesystems.nix` してから再実行する。
- `/mnt/980Pro2` が未マウントのために `nixos-rebuild boot` が失敗する場合は、Phase 0.5 を省略してよい。その場合フォールバックは degraded になり得るが、dd と新 generation のビルドは続行できる。
- この Phase を省略しても dd は可能だが、フォールバック時に `mnt-980Pro2.mount` が失敗する可能性がある。

---

## 5. Phase 1: Live USB で dd する

### 5.1 Live USB の起動

1. NixOS 26.05 以降の Live USB を作成する。
2. **UEFI モード**で起動する（Secure Boot の扱いは現状に合わせる）。
3. ターミナルを開き、root になる。

```bash
sudo -i
[ -d /sys/firmware/efi ] && echo "UEFI OK" || echo "UEFI ではない"
btrfs --version
command -v btrfstune nixos-enter nixos-rebuild
```

`UEFI ではない` と出た場合は、Live USB を UEFI で起動し直す。`bootctl install` が NVRAM を更新できないため。

### 5.2 デバイスの確認（最初の関門）

```bash
lsblk -o NAME,SIZE,MODEL,SERIAL,FSTYPE,UUID,MOUNTPOINT
ls -l /dev/disk/by-id/ | grep -E -- '-part[123]'
```

現在の構成での by-id は次のとおり（Live USB でも同じ名前になるはず。必ず実物を確認する）。

```bash
SRC=/dev/disk/by-id/ata-KIOXIA-EXCERIA_SATA_SSD_324B81E1KFY2-part2
DST=/dev/disk/by-id/nvme-Samsung_SSD_980_PRO_1TB_S5GXNF0W519945R-part2
ESP=/dev/disk/by-uuid/8280-0A6A
```

確認:

```bash
ls -l "$SRC" "$DST" "$ESP"
sudo blockdev --getsize64 "$SRC"
sudo blockdev --getsize64 "$DST"
sudo blkid "$SRC" "$DST"
findmnt "$SRC"; findmnt "$DST"
```

期待:

| 項目 | 期待値 |
|---|---|
| `SRC` のサイズ | 約 150G（161,061,273,600 バイト前後） |
| `DST` のサイズ | 約 429.6G（SRC より大きい） |
| `SRC` の `blkid` | `TYPE="btrfs"`, `UUID="d325e226-..."` |
| `DST` の `blkid` | dd 前は `TYPE="ext4"`, `UUID="c0212957-..."` |
| `findmnt` | どちらも**何も出ない**（未マウント） |

**ここで `DST` が 487M や 500G になっていたら、絶対に dd しない。** `lsblk` のサイズで `nvme0n1p2` であることを確認する。

Live USB が自動マウントした場合:

```bash
sudo umount "$SRC" "$DST" 2>/dev/null
findmnt "$SRC"; findmnt "$DST"   # 何も出ないこと
```

### 5.3 dd（パーティション単位）

```bash
# 任意: 旧 ext4 のシグネチャを消す（ターゲットのみ）
# sudo wipefs -a "$DST"

sudo dd if="$SRC" of="$DST" bs=64M status=progress conv=fsync
sync
```

注意:

- `dd if=/dev/sda of=/dev/nvme0n1` は**絶対にしない**。GPT と `nvme0n1p3` が消える。
- `count=` は付けない。EOF（150G）まで読ませる。
- `conv=noerror,sync` は使わない。エラーを隠す。
- `dd` の終了コードと `dmesg` を確認する。
- この時点では `DST` の UUID は `SRC` と同じ `d325...`。**両方を同時にマウントしない。**

```bash
sudo blkid "$DST"
sudo btrfs filesystem show "$DST"
```

### 5.4 クローンの UUID を変更する

```bash
sudo umount "$DST" 2>/dev/null
sudo btrfstune -u "$DST"
sudo blkid "$DST"
sudo btrfs filesystem show "$DST"
```

期待:

- `DST` の UUID が `d325...` ではなく、**新しいランダム UUID**になっている。
- `SRC` は `d325...` のまま。

```bash
SRC_UUID=$(sudo blkid -s UUID -o value "$SRC")
DST_UUID=$(sudo blkid -s UUID -o value "$DST")
echo "SRC=$SRC_UUID"
echo "DST=$DST_UUID"
[ "$SRC_UUID" != "$DST_UUID" ] && echo "UUID OK" || echo "UUID が同じ。中止"
```

### 5.5 任意の検査

時間に余裕があれば、マウント前にクローンの一貫性を検査する。

```bash
sudo btrfs check --readonly "$DST"
```

- エラーが出たら**中止**し、dd をやり直す。
- 所要時間は数分〜20 分程度。必須ではないが、dd の信頼性確認として有用。

### 5.6 マウントして 429.6G まで拡張する

```bash
sudo mkdir -p /mnt/new
sudo mount -o subvol=@     "$DST" /mnt/new
sudo mount -o subvol=@home "$DST" /mnt/new/home
sudo mount -o subvol=@nix  "$DST" /mnt/new/nix
sudo mount "$ESP" /mnt/new/boot

sudo btrfs filesystem resize max /mnt/new
df -h /mnt/new
df -h /mnt/new/boot
sudo btrfs filesystem show /mnt/new
```

期待:

- `df -h /mnt/new` の Size が **約 429G**、Avail が **約 290G**。
- `df -h /mnt/new/boot` の Avail が **約 260〜300M**。
- `findmnt /mnt/new/boot` が `vfat`、UUID `8280-0A6A`。
- `btrfs filesystem show /mnt/new` の UUID が新しいもの、サイズが 429.6G。

サブボリュームの確認:

```bash
sudo btrfs subvolume list /mnt/new
```

期待する 7 つ:

```text
@
@home
@nix
@/srv
@/var/lib/portables
@/var/lib/machines
@/var/tmp
```

dd なので、ネストサブボリュームも中身ごとコピーされている。`/srv` や `var/lib/machines` を空で作り直す必要はない。

7 つ以外のサブボリュームが出た場合は、ソースに存在したものを dd がそのままコピーしたもの。欠落ではないので、パスを記録して内容を確認する。

リポジトリと ESP の確認:

```bash
ls -ld /mnt/new/home/chouette/NixOS-nixos
ls -l /mnt/new/boot/loader/entries | tail
findmnt /mnt/new/boot
```

---

## 6. Phase 2: クローン側の設定を編集する

**重要:** dd はコピー時点のファイルを固定する。**旧 `sda2` 側のリポジトリを編集しても、クローンには反映されない。** 必ずクローン側（`/mnt/new/home/chouette/NixOS-nixos`）を編集する。

### 6.1 新 UUID の取得

```bash
DST=/dev/disk/by-id/nvme-Samsung_SSD_980_PRO_1TB_S5GXNF0W519945R-part2
NEW=$(sudo blkid -s UUID -o value "$DST")
OLD=d325e226-2824-4d85-a4f9-5e6af3697699
echo "NEW=$NEW"
[ -n "$NEW" ] || { echo "NEW が空。中止"; exit 1; }
[ "$NEW" != "$OLD" ] || { echo "UUID が変わっていない。中止"; exit 1; }
```

### 6.2 現状確認

```bash
R=/mnt/new/home/chouette/NixOS-nixos
ls -l "$R/hardware-configuration.nix" "$R/modules/filesystems.nix"
grep -rn "$OLD" "$R" --include='*.nix'
grep -rn "c0212957\|980Pro2" "$R" --include='*.nix'
grep -n "8280-0A6A" "$R/hardware-configuration.nix"
grep -n "2af9c009" "$R/modules/filesystems.nix"
```

期待:

- `$OLD` は **4 箇所**（`hardware-configuration.nix` の `/`, `/home`, `/nix` と `modules/filesystems.nix` の `/home`）。
- `c0212957` / `980Pro2` は **0 箇所**。もし残っていたら、`$R/modules/filesystems.nix` から `/mnt/980Pro2` ブロックを削除する。
- `8280-0A6A` は `hardware-configuration.nix` に **1 箇所**（`/boot`）。
- `2af9c009` は `modules/filesystems.nix` に **1 箇所**（`/mnt/m223`）。

### 6.3 バックアップ

```bash
SUFFIX=$(date +%Y%m%d-%H%M%S)
sudo cp -a "$R/hardware-configuration.nix" "$R/hardware-configuration.nix.bak-$SUFFIX"
sudo cp -a "$R/modules/filesystems.nix"   "$R/modules/filesystems.nix.bak-$SUFFIX"
```

### 6.4 置換

```bash
OLD=d325e226-2824-4d85-a4f9-5e6af3697699
NEW=$(sudo blkid -s UUID -o value "$DST")
[ -n "$NEW" ] || { echo "NEW が空。中止"; exit 1; }

sudo sed -i "s|$OLD|$NEW|g" \
  "$R/hardware-configuration.nix" \
  "$R/modules/filesystems.nix"

# sed -i は root 所有のファイルを作るので、元の所有者に戻す
sudo chown 1001:985 "$R/hardware-configuration.nix" "$R/modules/filesystems.nix"
```

### 6.5 検証

```bash
grep -n "$OLD" "$R/hardware-configuration.nix" "$R/modules/filesystems.nix"   # 何も出ない
grep -n "$NEW" "$R/hardware-configuration.nix" "$R/modules/filesystems.nix"   # 4 行
grep -n "8280-0A6A" "$R/hardware-configuration.nix"                           # 1 行
grep -n "2af9c009" "$R/modules/filesystems.nix"                               # 1 行
grep -rn "c0212957\|980Pro2" "$R" --include='*.nix'                           # 何も出ない
```

補足:

- `grep -rn "$OLD" "$R"` は `.bak-*` を拾う場合がある。対象は上記 2 ファイルに限定して確認する。
- `hardware-configuration.nix` の `/`, `/home`, `/nix` と `modules/filesystems.nix` の `/home` の合計 4 箇所が新 UUID になる。
- `/boot` の `8280-0A6A` は**変更しない**。
- `/mnt/m223` の `2af9c009` は**変更しない**。
- `/mnt/980Pro2` は**復活させない**。

---

## 7. Phase 3: chroot して再ビルドする

### 7.1 chroot に入る

```bash
sudo nixos-enter --root /mnt/new
```

`nixos-enter` は `/dev`・`/sys`・`/proc` を `--rbind` し、`/etc/resolv.conf` も設定する。`/sys/firmware/efi/efivars` が見えるので、`canTouchEfiVariables = true` の NVRAM 更新もできる。

`nixos-enter` が使えない場合の代替:

```bash
sudo mount --rbind /dev  /mnt/new/dev
sudo mount --rbind /sys  /mnt/new/sys
sudo mount --rbind /proc /mnt/new/proc
sudo chroot /mnt/new /nix/var/nix/profiles/system/sw/bin/bash
```

### 7.2 ビルド

chroot 内で:

```bash
export HOME=/root
cd /home/chouette/NixOS-nixos

# 任意: root で git status する場合
git config --global --add safe.directory /home/chouette/NixOS-nixos
git status --short

nixos-rebuild boot --flake .#baremetal --install-bootloader
```

- **`switch` は使わない。** `boot` のみ。
- `--install-bootloader` を付けて、ESP（`sda1`）と NVRAM を確実に更新する。
- flake の git 所有権エラーが出る場合:

```bash
nixos-rebuild boot --flake 'path:/home/chouette/NixOS-nixos#baremetal' --install-bootloader
```

- ネットワークが必要な場合は、Live USB 側の接続を確認する。`nixos-enter` が `resolv.conf` を設定している。

### 7.3 ビルド後の検証（再起動前）

chroot を抜ける。

```bash
exit
```

**注意:** クローンの `/mnt/new/etc/fstab` は、まだ旧 generation の activation で生成された古い内容のまま（`nixos-rebuild boot` は activate しない）。確認するのは **profile 側の `/mnt/new/nix/var/nix/profiles/system/etc/fstab`**。起動時に新しい generation の activation が `/etc/fstab` を書き換える。

新しい generation の fstab を確認する。

```bash
# chroot から戻った直後でも確実に使えるよう、変数を再設定
DST=/dev/disk/by-id/nvme-Samsung_SSD_980_PRO_1TB_S5GXNF0W519945R-part2
NEW=$(sudo blkid -s UUID -o value "$DST")

sudo grep -n "by-uuid" /mnt/new/nix/var/nix/profiles/system/etc/fstab
sudo grep -n "$NEW" /mnt/new/nix/var/nix/profiles/system/etc/fstab
sudo grep -n "980Pro2\|c0212957" /mnt/new/nix/var/nix/profiles/system/etc/fstab
sudo grep -n "8280-0A6A" /mnt/new/nix/var/nix/profiles/system/etc/fstab
```

期待:

- `/`, `/home`, `/nix` が**新 UUID**（3 行）。
- `/boot` が `8280-0A6A`（1 行）。
- `980Pro2` / `c0212957` は**何も出ない**。
- `/mnt/m223`, `/mnt/sda3`, `/mnt/nfsh`, `/mnt/980Pro3`, `/mnt/lxddefault` などは従来どおり。

ESP のエントリと default を確認する。

```bash
sudo cat /mnt/new/boot/loader/loader.conf
ls -t /mnt/new/boot/loader/entries | head -5
sudo grep -n "root=" /mnt/new/boot/loader/entries/*.conf | tail -5
```

期待:

- `loader.conf` の `default` が**新しい generation**を指している。
- エントリの `options` は `root=fstab ...`。**UUID はエントリに書かれない**（initrd の fstab が持つ）。
- 新しい generation のエントリが最新。

サブボリュームと空き容量:

```bash
sudo btrfs subvolume list /mnt/new
df -h /mnt/new
df -h /mnt/new/boot
sudo blkid "$DST"
```

期待:

- 7 つのサブボリューム（`@`, `@home`, `@nix`, `@/srv`, `@/var/lib/portables`, `@/var/lib/machines`, `@/var/tmp`）。
- `df` の Avail が約 290G。
- ESP の空きが 250M 以上。
- `blkid` の UUID が新 UUID。

**ここで fstab が旧 UUID のまま、または `980Pro2` が残っている場合は、再起動しない。** クローン側の repo 編集とビルドをやり直す。

---

## 8. Phase 4: アンマウントして再起動する

```bash
sudo umount -R /mnt/new
findmnt /mnt/new    # 何も出ないこと

sudo reboot
```

再起動時:

- Live USB を抜く、またはファームウェアの起動順で NVMe/`sda1` の systemd-boot を選ぶ。
- systemd-boot のメニューで**新しい generation**（default）を選ぶ。
- 古い `sda2` の generation はフォールバック用に残す。

---

## 9. Phase 5: 起動後の検証

### 9.1 マウント元

```bash
for m in / /home /nix /nix/store /boot; do
  findmnt -no SOURCE,TARGET,FSTYPE "$m"
done
```

期待:

```text
/dev/nvme1n1p2[/@]        /          btrfs
/dev/nvme1n1p2[/@home]    /home      btrfs
/dev/nvme1n1p2[/@nix]     /nix       btrfs
/dev/nvme1n1p2[/@nix/store] /nix/store btrfs (ro)
/dev/sda1                 /boot      vfat
```

> `findmnt` は複数のマウントポイントを一度に引数で受け付けない（複数指定すると何も出力せず exit 1 になる）。必ず 1 つずつ指定する。
> 上のデバイス名は実行後の実機のもの。実行前の計画では `nvme0n1p2` と書いていたが、再起動後に入れ替わった。名前ではなく UUID `7c955391-a52d-497f-8535-30248abe8eff` で確認すること。

### 9.2 ファイルシステム

```bash
sudo btrfs filesystem show /
df -h / /home /nix
sudo btrfs subvolume list /
sudo btrfs filesystem usage /
```

期待:

- UUID が新 UUID。
- サイズが 429.6G、Avail が約 290G。
- サブボリュームが 7 つ。

### 9.3 起動・サービス

```bash
systemctl --failed
journalctl -p err -b --no-pager | tail -50
sudo bootctl status
sudo bootctl list
```

期待:

- `mnt-980Pro2.mount` の失敗がない（新 generation では定義を削除済み）。
- `bootctl list` の default が新しい generation。
- 古い `sda2` のエントリも残っている（フォールバック）。

### 9.4 コンテナ / VM

```bash
incus list
incus storage list
incus profile list
virsh -c qemu:///system list --all
# または
sudo virsh list --all
```

> `virsh list --all` はデフォルト URI（多くの場合 `qemu:///session`）を見るため、system 側の VM は表示されない。`-c qemu:///system` か `sudo virsh` を使う。

- incus の `default` プールの source は `/mnt/lxddefault`（UUID `4121b09e-...`、実行後の実機では `/dev/nvme0n1p4`）。`/var/lib/incus/storage-pools/default` のマウントを確認。
- incus の `tmp` プールの source は `/mnt/sda3/@incus_tmp`。
- libvirt の VM 定義は `/var/lib/libvirt/qemu/*.xml`。VM のディスク実体は `/mnt/kvm/*.qcow2`（`sda3` の `@kvm`）。

### 9.5 アプリ・データ

- Steam: `/home/chouette/storage/Steam`（`sda3`）がマウントされているか。
- Joplin / Obsidian: `~/.config` の DB。
- SSH: `~/.ssh` の鍵と接続。
- go: `/home/chouette/go`（`nvme0n1p4` の bind。実行後の実機）。
- Dropbox: fuse マウント（`rclone`）が復帰しているか。
- スワップ: `swapon --show` が空、`grep -i swap /etc/fstab` が空。

### 9.6 任意のスクラブ

```bash
sudo btrfs scrub start -B /
sudo btrfs scrub status /
sudo btrfs device stats /
```

時間があるときに実行する。dd のコピー内容を btrfs のチェックサムで検証できる。

---

## 10. Phase 6: 後片付け

### 10.1 しばらく `sda2` を残す

- **1〜2 週間は `sda2` を消さない。** 旧 UUID のフォールバックとして残す。
- `sda2` はマウントしない（新 fstab にエントリなし）。
- 旧 generation を選べば `sda2` で起動できる。Phase 0.5 を実施していれば `/mnt/980Pro2` の失敗もない。

### 10.2 リポジトリのコミット

```bash
cd ~/NixOS-nixos
git status --short
git diff --stat
git add hardware-configuration.nix modules/filesystems.nix
git commit -m "Move NixOS root to nvme0n1p2 and update btrfs UUID"
```

`Migration/` は必要に応じてコミットする。

### 10.3 ESP と世代の整理（安定後）

- `boot.loader.systemd-boot.configurationLimit` を設定する（例: 5）。

```nix
boot.loader.systemd-boot.configurationLimit = 5;
```

- 設定後、`sudo nixos-rebuild boot --flake .#baremetal` で古いエントリを整理。
- `sudo nix-collect-garbage -d` で古い store を削除。
- `df -h /boot` と `sudo bootctl list` を確認。

**注意:** 古い `sda2` のエントリを消すとフォールバックが使えなくなる。安定を確認してから整理する。

### 10.4 `sda2` の転用（安定後）

- `sda2` をバックアップ用・データ用に転用する。
- 初期化する場合は、新システムが完全に安定してから。
- 初期化後は旧 generation のエントリを消す。
- `sda2` を初期化しても、`/boot` は `sda1` のままなので起動には影響しない（ESP が生きている限り）。

### 10.5 将来 ESP を `nvme0n1p1` に移す場合

今回は触らない。将来は別手順で:

- `nvme0n1p1`（487M）を `mkfs.vfat -F32`。
- `fileSystems."/boot"` の UUID を更新。
- `nixos-rebuild boot --install-bootloader`。

**`dd` で `sda1`（512M）→ `nvme0n1p1`（487M）はしない。** サイズ不足で、FAT UUID も重複する。

---

## 11. ロールバック

### 11.1 クローンが起動しない場合

1. systemd-boot のメニューで**古い `sda2` の generation**を選ぶ。
2. メニューが出ない場合は、Live USB から `bootctl set-default` で old を指定するか、ESP の `loader.conf` を確認する。
3. `sda2` は dd で変更していないので、そのまま起動できる。
4. Phase 0.5 を実施していない場合、旧 generation は `/mnt/980Pro2` をマウントしようとして失敗する可能性がある。その場合は `systemd.mask=mnt-980Pro2.mount` をカーネルパラメータに追加するか、Live USB で fstab を修正する。

### 11.2 クローンを起動したが `/` が `sda2` のまま

- 新 generation の initrd fstab が旧 UUID のまま。Phase 7.3 の確認に戻り、クローン側 repo の UUID 置換と再ビルドを行う。
- `findmnt /` で `sda2` が見えたら、**書き込みを続けない**。すぐに再起動して old generation を選ぶ。

### 11.3 UUID が重複している

```bash
# 実行後の実機: root は nvme1n1p2、nvme0n1p2 は m223（107.3G）
sudo blkid /dev/sda2 /dev/nvme1n1p2
# 名前ではなく UUID で確認する場合
lsblk -o NAME,SIZE,FSTYPE,UUID,MOUNTPOINT
```

- 同じ UUID なら、どちらかを `btrfstune` で変更する。**両方マウントしない。**
- クローンをまだ起動していないなら、Live USB でクローン側を `btrfstune -u` して再ビルド。
- 誤って `sda2` 側の UUID を変えてしまった場合は、`btrfstune -U <元のUUID>` で戻せる可能性がある。ただし subvolume UUID 等の整合性を確認する。

### 11.4 dd の書き込み先を間違えた

- **直ちに作業を止める。** それ以上書き込まない。
- 誤って `nvme1n1p3`（980Pro3, 500G）を上書きした場合、500G のデータはバックアップから復元する。
- 誤って `nvme0n1p3`（4G swap）を上書きした場合、swap が壊れる（データ領域ではないが、設定を確認する）。
- 誤って `sda1`（ESP）を上書きした場合、Live USB から ESP を再作成し、`bootctl install` で復旧する。
- 誤って `sda2` を上書きした場合、バックアップ（`/mnt/intel120/migrate-backup`）からの復元になる。dd の前に by-id で二重確認する。

### 11.5 `/mnt/980Pro2` のマウント失敗

- 新 generation の fstab に `980Pro2` が残っている場合は、クローン側 repo から削除して再ビルド。
- 旧 generation の場合は Phase 0.5 を実施していれば発生しない。
- 応急処置: `systemd.mask=mnt-980Pro2.mount` をカーネルパラメータに追加。

---

## 12. トラブルシューティング

| 症状 | 原因 | 対処 |
|---|---|---|
| `dd: failed to open ...` | by-id パスが違う / Live USB で名前が違う | `lsblk` と `ls -l /dev/disk/by-id/` で再確認 |
| `dd: No space left on device` | 書き込み先が小さい（p1 など） | **中止**。`DST` のサイズを確認。p1 を壊した場合は ESP を復旧 |
| `btrfstune: device is mounted` | クローンがマウントされている | `umount` してから再実行 |
| `btrfstune: not a btrfs filesystem` | 書き込み先が違う | `blkid` で確認 |
| `btrfs check` でエラー | dd が不完全 / 読み取りエラー | クローンを捨てて dd をやり直す |
| `resize max` が失敗 | パーティションサイズ / btrfs 破損 | `lsblk`、`btrfs filesystem show`、`btrfs check` |
| 起動時に `dependency failed for /` | initrd fstab が旧 UUID | クローン repo の UUID 置換を確認し再ビルド |
| 起動時に `unknown filesystem type 'btrfs'` | initrd に btrfs がない | NixOS なら通常自動。`hardware-configuration.nix` の `boot.initrd.availableKernelModules` に `nvme` があるか確認 |
| 起動時に `mnt-980Pro2.mount` が failed | 旧 generation の fstab に残存 | 新 generation なら repo から削除して再ビルド。旧 generation は Phase 0.5 |
| `/home` が `sda2` のまま | `modules/filesystems.nix` の `/home` 置換漏れ | `grep` で確認し再ビルド |
| `/nix` が `sda2` のまま | `hardware-configuration.nix` の `/nix` 置換漏れ | 同上 |
| UUID が重複 | `btrfstune` 未実行 / 失敗 | `blkid` で確認し、未マウントで変更 |
| `bootctl install` が EFI variables で失敗 | Live USB が UEFI でない | UEFI で Live USB を再起動。`nixos-enter` を使う |
| ESP が一杯 | 古い generation が多い | `df /boot`、`configurationLimit`、`nix-collect-garbage` |
| `nixos-rebuild` が dubious ownership | root で git repo を読んでいる | `git config --global --add safe.directory ...` または `path:` flake |
| `nixos-rebuild` がネットワークエラー | flake 入力の取得失敗 | Live USB のネットワーク確認 |
| incus の storage がない | プールの元デバイスのマウント失敗 | `incus storage list`、`incus storage show default`、`/mnt/lxddefault`（UUID `4121...`、実行後は `nvme0n1p4`） |
| libvirt の VM がない | デフォルト URI が session / コピー漏れ | `virsh -c qemu:///system list --all`、`/var/lib/libvirt` |
| Steam がない | `sda3` のマウント失敗 | `findmnt /home/chouette/storage/Steam` |
| SSH が通らない | `~/.ssh` の権限 / コピー | `ls -la ~/.ssh` |

---

## 13. チェックリスト

### 13.1 作業前

- [ ] `/mnt/intel120/migrate-backup` のバックアップを確認した
- [ ] 必要なら別 USB にもコピーした
- [ ] `modules/filesystems.nix` から `/mnt/980Pro2` が削除されている
- [ ] `grep -rn c0212957 --include=*.nix .` が 0 件
- [ ] 旧 UUID `d325...` が 4 箇所
- [ ] Phase 0.5（旧世代の更新）を実施した、または省略を理解した
- [ ] Live USB を UEFI で起動した
- [ ] `btrfstune`, `nixos-enter`, `nixos-rebuild` がある
- [ ] `SRC` / `DST` の by-id とサイズを確認した（150G / 429.6G）
- [ ] `DST` が 429.6G の Samsung 980 PRO part2（実行前は `nvme0n1p2`、実行後は `nvme1n1p2`）
- [ ] `SRC` / `DST` が未マウント
- [ ] ESP `sda1` の UUID が `8280-0A6A`
- [ ] `/boot` の空きが 300M 程度ある

### 13.2 dd 後

- [ ] `dd` が終了コード 0、`dmesg` に I/O エラーなし
- [ ] `sync` 実行
- [ ] `btrfstune -u` 実行
- [ ] `blkid` で `SRC` と `DST` の UUID が異なる
- [ ] 任意: `btrfs check --readonly` がエラーなし
- [ ] `mount`（`@`, `@home`, `@nix`, `/boot`）成功
- [ ] `btrfs filesystem resize max` 成功
- [ ] `df -h /mnt/new` が約 429G / Avail 約 290G
- [ ] `btrfs subvolume list` が 7 つ
- [ ] `findmnt /mnt/new/boot` が vfat / `8280-0A6A`

### 13.3 設定・ビルド後

- [ ] クローン側 repo の旧 UUID が 0 件
- [ ] 新 UUID が 4 件
- [ ] `/mnt/980Pro2` / `c0212957` が 0 件
- [ ] `/boot` の `8280-0A6A` が 1 件
- [ ] `/mnt/m223` の `2af9c009` が 1 件
- [ ] `nixos-rebuild boot --install-bootloader` 成功
- [ ] 新しい profile の fstab が新 UUID（3 行）
- [ ] 新しい profile の fstab に `980Pro2` がない
- [ ] `loader.conf` の default が新しい generation
- [ ] `root=fstab` を確認（UUID はエントリにない）
- [ ] `btrfs subvolume list` が 7 つ
- [ ] `df -h /mnt/new` が約 290G Avail

### 13.4 起動後

- [ ] `findmnt /` が `nvme1n1p2`（実行後。UUID `7c955391...`）
- [ ] `findmnt /home` が `nvme1n1p2`
- [ ] `findmnt /nix` が `nvme1n1p2`
- [ ] `findmnt /boot` が `sda1`
- [ ] `btrfs filesystem show /` が新 UUID / 429.6G
- [ ] `df -h /` が約 290G Avail
- [ ] `btrfs subvolume list /` が 7 つ
- [ ] `systemctl --failed` に `mnt-980Pro2.mount` がない
- [ ] `bootctl list` の default が新 generation
- [ ] incus / libvirt が読める（`virsh -c qemu:///system list --all`）
- [ ] Steam / Joplin / SSH など主要アプリが動く
- [ ] `swapon --show` が空
- [ ] `sda2` が未マウントのまま残っている

### 13.5 安定後

- [ ] 1〜2 週間は `sda2` を残した
- [ ] リポジトリをコミットした
- [ ] `configurationLimit` を設定した
- [ ] `nix-collect-garbage -d` を実行した
- [ ] `sda2` を転用した
- [ ] 旧 generation のエントリを整理した

---

## 14. 付録

### A. 現在のデバイス by-id

```text
/dev/disk/by-id/ata-KIOXIA-EXCERIA_SATA_SSD_324B81E1KFY2-part1  -> sda1
/dev/disk/by-id/ata-KIOXIA-EXCERIA_SATA_SSD_324B81E1KFY2-part2  -> sda2
/dev/disk/by-id/ata-KIOXIA-EXCERIA_SATA_SSD_324B81E1KFY2-part3  -> sda3

/dev/disk/by-id/nvme-Samsung_SSD_980_PRO_1TB_S5GXNF0W519945R-part1  -> nvme1n1p1（実行後）
/dev/disk/by-id/nvme-Samsung_SSD_980_PRO_1TB_S5GXNF0W519945R-part2  -> nvme1n1p2（実行後のルート）
/dev/disk/by-id/nvme-Samsung_SSD_980_PRO_1TB_S5GXNF0W519945R-part3  -> nvme1n1p3（実行後の 980Pro3）
```

Live USB では `sda` / `nvme0n1` の番号が変わることがある。**必ず by-id を使う。**

### B. dd と send/receive の比較（なぜ dd を選ぶか）

| 観点 | dd | btrfs send/receive |
|---|---|---|
| ネストサブボリューム | **そのままコピー** | 別途作成が必要 |
| `/var/lib/machines` 等 | **そのまま** | 送られない |
| ソースのマウント | 不要（Live USB で未マウント） | live でも可 |
| UUID | 重複するので変更必須 | mkfs で新 UUID |
| 拡張 | `resize max` が必要 | mkfs 時点で 429G |
| コマンド数 | 少ない | 多い |
| 主なリスク | デバイス取り違え・全ディスク dd | ネスト・stale repo・send 失敗 |

今回の目的（一度きりの丸ごと移行、サブボリュームをそのまま残す）では dd が適している。

### C. なぜ `nvme0n1p1` を触らないか

- `nvme0n1p1` は 487M の ESP。NixOS の ESP としては十分（現在の `/boot` は 207M 使用 / 512M）。
- `sda1`（512M）を `nvme0n1p1`（487M）へ dd すると**サイズ不足**で、FAT UUID も重複する。
- 将来 ESP を移す場合は `mkfs.vfat` + `bootctl install` で行う。今回の dd 作業には含めない。
- `nvme0n1p2` は既に 429.6G（実行後は `nvme1n1p2`）。パーティションを広げる必要はなく、btrfs の `resize max` だけでよい。

### D. 用語

- **SRC**: 移行元 `/dev/sda2`（旧 NixOS btrfs）
- **DST**: 移行先 `/dev/nvme0n1p2`（dd 後のクローン。実行後は `/dev/nvme1n1p2`）
- **ESP**: EFI System Partition。今回は `/dev/sda1`（UUID `8280-0A6A`）
- **クローン**: dd で作った `nvme0n1p2`（実行後は `nvme1n1p2`）の btrfs
- **旧 generation**: `sda2` の既存 NixOS。フォールバック用
- **新 generation**: クローン上でビルドした NixOS。新 UUID を指す

### E. 作業ログ（記入用）

```text
作業日時:
作業者:
Live USB:
SRC: /dev/disk/by-id/...
DST: /dev/disk/by-id/...
dd 開始/終了:
btrfstune -u 新 UUID:
resize 後 Avail:
ビルド結果:
再起動結果:
findmnt /:
findmnt /home:
findmnt /nix:
findmnt /boot:
systemctl --failed:
incus:
libvirt:
所感:
```

---

## 15. 承認

- [ ] この手順を最後まで読み、`SRC` / `DST` の取り違えリスクを理解した
- [ ] `sda2` を消さずにフォールバックとして残すことに同意した
- [ ] 実行は自分の責任で行う

署名: ____________________  日付: ____________________
