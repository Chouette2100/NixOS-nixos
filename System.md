2026-12-10
Operating System: NixOS 26.11
KDE Plasma Version: 6.8.4
KDE Frameworks Version: 6.32.0
Qt Version: 6.12.1
Kernel Version: 6.18.67 (64-bit)
Graphics Platform: Wayland
Processors: 6 × Intel® Core™ i5-8500 CPU @ 3.00GHz
Memory: 64 GiB of RAM (62.2 GiB usable)
Graphics Processor 1: AMD Radeon RX 6400
Graphics Processor 2: Intel® UHD Graphics 630
Manufacturer: HP
Product Name: HP ProDesk 600 G4 SFF
System Version: SBKPF

メモ (2026-12-10 26.05 → 26.11 アップグレード)

- Plasma 6.8 で X11 セッション (plasmax11) が廃止されたため、既定を Wayland に変更した。
  services.displayManager.defaultSession = "plasma"
- X11 では videoDrivers=["amdgpu"] のため RX 6400 側しか使えなかったが、
  Wayland では KWin が両方の GPU の出力を使うので Intel (UHD 630) 側の画面も表示できる。
  現在は 1920x1080 × 2 画面。
- KWIN_DRM_DEVICES / WLR_DRM_DEVICES は「:」区切りのリストなので、
  by-path の名前 (pci-0000:03:00.0-card) をそのまま書くと KWin が分割して
  デバイスを開けず、ログイン後に真っ黒になる。コロンを含まない
  /dev/dri/card0:/dev/dri/card1 を使うこと。
  card0 = RX 6400 (amdgpu, 03:00.0) / card1 = UHD 630 (i915, 00:02.0)
- 注意: cardN の番号は絶対ではない。将来入れ替わったら by-path を
  "\:" でエスケープして指定する。
- ログイン時に古いセッション復元で 6.6.6 のバイナリを起動しようとして
  Dolphin/Kate などが失敗する場合は、セッション復元をオフにする。
